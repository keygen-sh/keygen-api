# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Account, type: :model do
  it_behaves_like :encryptable do
    let(:record) { create(:account) }

    # FIXME(ezekg) Unstub key generation methods (see support/helpers/stub_helper.rb)
    before do
      allow_any_instance_of(Account).to receive(:generate_ed25519_keys!).and_call_original
      allow_any_instance_of(Account).to receive(:generate_ecdsa_keys!).and_call_original
      allow_any_instance_of(Account).to receive(:generate_ecdsa_p384_keys!).and_call_original
      allow_any_instance_of(Account).to receive(:generate_ml_dsa_keys!).and_call_original

      # these are generated before save when nil, so the readers also need to be unstubbed
      allow_any_instance_of(Account).to receive(:ecdsa_p384_private_key).and_call_original
      allow_any_instance_of(Account).to receive(:ml_dsa_private_key).and_call_original
      allow_any_instance_of(Account).to receive(:generate_rsa_keys!).and_call_original
    end
  end

  it 'should promote nested users to admins on create' do
    users_attributes = [
      attributes_for(:user, account: nil),
      attributes_for(:user, account: nil),
      attributes_for(:user, account: nil),
    ]

    account = build(:account,
      users_attributes:,
    )

    expect { account.save }.to(
      # Since the new account will have 1 admin automatically, we're expecting >= 3.
      change { account.admins.count }.by_at_least(3),
    )
  end

  it 'should not promote users to admins on create' do
    account = build(:account)
    users   = build_list(:user, 3, account:)

    expect { account.save }.to(
      # Since the new account will have 1 admin automatically, we're expecting <= 1.
      change { account.admins.count }.by_at_most(1),
    )
  end

  it 'should not promote users to admins on update' do
    account = create(:account)
    users   = create_list(:user, 3, account:)

    expect { account.touch }.to_not change { account.admins.count }
  end

  describe '#signature_algorithm' do
    context 'on create' do
      it 'should not default for new accounts' do
        account = create(:account)

        expect(account.signature_algorithm).to be_nil
        expect(account.reload.signature_algorithm).to be_nil
      end

      it 'should not default when provided' do
        account = create(:account, signature_algorithm: 'ecdsa-p256')

        expect(account.signature_algorithm).to eq 'ecdsa-p256'
        expect(account.reload.signature_algorithm).to eq 'ecdsa-p256'
      end

      %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384].each do |algorithm|
        it "should be valid when #{algorithm}" do
          account = build(:account, signature_algorithm: algorithm)
          account.valid?

          expect(account.errors[:signature_algorithm]).to be_empty
        end
      end

      it 'should be valid when ml-dsa-87' do
        account = build(:account, signature_algorithm: 'ml-dsa-87')
        account.valid?

        expect(account.errors[:signature_algorithm]).to be_empty
      end

      it 'should be valid when nil' do
        account = build(:account, signature_algorithm: nil)
        account.valid?

        expect(account.errors[:signature_algorithm]).to be_empty
      end

      it 'should not be valid when unsupported' do
        account = build(:account, signature_algorithm: 'ecdsa-p521')

        expect(account).to_not be_valid
        expect(account.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
      end
    end

    context 'on update' do
      it 'should not default for existing accounts' do
        account = create(:account)

        expect { account.update!(name: 'Existing') }.to_not change { account.reload.signature_algorithm }
        expect(account.signature_algorithm).to be_nil
      end

      it 'should update when supported' do
        account = create(:account)

        expect { account.update!(signature_algorithm: 'ecdsa-p384') }.to(
          change { account.reload.signature_algorithm }.from(nil).to('ecdsa-p384'),
        )
      end

      it 'should update when ml-dsa-87' do
        account = create(:account)

        expect { account.update!(signature_algorithm: 'ml-dsa-87') }.to(
          change { account.reload.signature_algorithm }.from(nil).to('ml-dsa-87'),
        )
      end

      it 'should not update when unsupported' do
        account = create(:account)

        expect(account.update(signature_algorithm: 'ecdsa-p521')).to be false
        expect(account.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        expect(account.reload.signature_algorithm).to be_nil
      end
    end
  end

  describe '#default_signature_algorithm' do
    it 'should default to ed25519 for new accounts' do
      account = create(:account)

      expect(account.default_signature_algorithm).to eq 'ed25519'
    end

    it 'should use the signature algorithm when provided' do
      account = create(:account, signature_algorithm: 'ecdsa-p256')

      expect(account.default_signature_algorithm).to eq 'ecdsa-p256'
    end

    it 'should default to ed25519 when attribute is missing' do
      account = create(:account, signature_algorithm: 'ecdsa-p384')

      # e.g. a cached account that predates the column during a deploy
      allow(account).to receive(:has_attribute?).and_call_original
      allow(account).to receive(:has_attribute?).with(:signature_algorithm).and_return(false)

      expect(account.default_signature_algorithm).to eq 'ed25519'
    end
  end
end
