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
      it 'should default to ml-dsa-87 for new accounts', :only_ml_dsa do
        account = create(:account, :cnsa)

        expect(account.signature_algorithm).to eq 'ml-dsa-87'
        expect(account.reload.signature_algorithm).to eq 'ml-dsa-87'
      end

      it 'should default to ecdsa-p384 for new accounts without ml-dsa support' do
        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        account = create(:account, :cnsa)

        expect(account.signature_algorithm).to eq 'ecdsa-p384'
        expect(account.reload.signature_algorithm).to eq 'ecdsa-p384'
      end

      it 'should not default when provided' do
        account = create(:account, signature_algorithm: 'ecdsa-p256')

        expect(account.signature_algorithm).to eq 'ecdsa-p256'
        expect(account.reload.signature_algorithm).to eq 'ecdsa-p256'
      end

      it 'should not default when legacy' do
        account = create(:account)

        expect(account.signature_algorithm).to eq 'ed25519'
        expect(account.reload.signature_algorithm).to eq 'ed25519'
      end

      %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384].each do |algorithm|
        it "should be valid when #{algorithm}" do
          account = build(:account, signature_algorithm: algorithm)
          account.valid?

          expect(account.errors[:signature_algorithm]).to be_empty
        end
      end

      it 'should be valid when ml-dsa-87', :only_ml_dsa do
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

      it 'should not be valid when ml-dsa-87 without ml-dsa support' do
        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        account = build(:account, signature_algorithm: 'ml-dsa-87')

        expect(account).to_not be_valid
        expect(account.errors[:signature_algorithm]).to include 'unsupported signature algorithm (ml-dsa requires openssl >= 3.5)'
      end
    end

    context 'on update' do
      it 'should not default for legacy accounts' do
        account = create(:account)
        account.update_column(:signature_algorithm, nil) # i.e. an account created before the column existed

        expect { account.update!(name: 'Legacy') }.to_not change { account.reload.signature_algorithm }
        expect(account.signature_algorithm).to be_nil
      end

      it 'should update when supported' do
        account = create(:account)

        expect { account.update!(signature_algorithm: 'ecdsa-p384') }.to(
          change { account.reload.signature_algorithm }.from('ed25519').to('ecdsa-p384'),
        )
      end

      it 'should update when ml-dsa-87', :only_ml_dsa do
        account = create(:account)

        expect { account.update!(signature_algorithm: 'ml-dsa-87') }.to(
          change { account.reload.signature_algorithm }.from('ed25519').to('ml-dsa-87'),
        )
      end

      it 'should not update when unsupported' do
        account = create(:account)

        expect(account.update(signature_algorithm: 'ecdsa-p521')).to be false
        expect(account.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        expect(account.reload.signature_algorithm).to eq 'ed25519'
      end

      it 'should not update when ml-dsa-87 without ml-dsa support' do
        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        account = create(:account)

        expect(account.update(signature_algorithm: 'ml-dsa-87')).to be false
        expect(account.errors[:signature_algorithm]).to include 'unsupported signature algorithm (ml-dsa requires openssl >= 3.5)'
        expect(account.reload.signature_algorithm).to eq 'ed25519'
      end

      it 'should remain valid when ml-dsa-87 is unchanged without ml-dsa support' do
        account = create(:account)
        account.update_column(:signature_algorithm, 'ml-dsa-87')

        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        expect(account.update(name: 'Unsupported')).to be true
        expect(account.reload.signature_algorithm).to eq 'ml-dsa-87'
      end
    end
  end

  describe '#default_signature_algorithm' do
    it 'should default to ed25519 for factory accounts' do
      account = create(:account)

      expect(account.default_signature_algorithm).to eq 'ed25519'
    end

    it 'should default to ed25519 for legacy accounts' do
      account = create(:account)
      account.update_column(:signature_algorithm, nil)

      expect(account.signature_algorithm).to be_nil
      expect(account.default_signature_algorithm).to eq 'ed25519'
    end

    it 'should default to ml-dsa-87 for new accounts', :only_ml_dsa do
      account = create(:account, :cnsa)

      expect(account.default_signature_algorithm).to eq 'ml-dsa-87'
    end

    it 'should default to ecdsa-p384 for new accounts without ml-dsa support' do
      allow(Keygen).to receive(:ml_dsa?).and_return(false)

      account = create(:account, :cnsa)

      expect(account.default_signature_algorithm).to eq 'ecdsa-p384'
    end

    it 'should use the signature algorithm when provided' do
      account = create(:account, signature_algorithm: 'ecdsa-p256')

      expect(account.default_signature_algorithm).to eq 'ecdsa-p256'
    end

    it 'should fall back to ecdsa-p384 when ml-dsa is no longer supported' do
      account = create(:account)
      account.update_column(:signature_algorithm, 'ml-dsa-87')

      allow(Keygen).to receive(:ml_dsa?).and_return(false)

      expect(account.signature_algorithm).to eq 'ml-dsa-87'
      expect(account.default_signature_algorithm).to eq 'ecdsa-p384'
    end

    it 'should fall back to ecdsa-p384 when ml-dsa key is missing', :only_ml_dsa do
      account = create(:account, signature_algorithm: 'ml-dsa-87')

      allow(account).to receive(:ml_dsa_private_key).and_return(nil)

      expect(account.signature_algorithm).to eq 'ml-dsa-87'
      expect(account.default_signature_algorithm).to eq 'ecdsa-p384'
    end

    it 'should fall back to ed25519 when ml-dsa and ecdsa-p384 are not supported' do
      account = create(:account)
      account.update_column(:signature_algorithm, 'ml-dsa-87')

      allow(Keygen).to receive(:ml_dsa?).and_return(false)
      allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

      expect(account.default_signature_algorithm).to eq 'ed25519'
    end

    it 'should fall back to ed25519 when ecdsa-p384 key is missing' do
      account = create(:account, signature_algorithm: 'ecdsa-p384')

      allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

      expect(account.signature_algorithm).to eq 'ecdsa-p384'
      expect(account.default_signature_algorithm).to eq 'ed25519'
    end

    it 'should fall back to ed25519 when attribute is missing' do
      account = create(:account, signature_algorithm: 'ecdsa-p384')

      # e.g. a cached account that predates the column during a deploy
      allow(account).to receive(:has_attribute?).and_call_original
      allow(account).to receive(:has_attribute?).with(:signature_algorithm).and_return(false)

      expect(account.default_signature_algorithm).to eq 'ed25519'
    end
  end

  describe '#supports_signature_algorithm?' do
    let(:account) { create(:account) }

    %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384].each do |algorithm|
      it "should support #{algorithm}" do
        expect(account.supports_signature_algorithm?(algorithm)).to be true
      end
    end

    it 'should support ml-dsa-87', :only_ml_dsa do
      expect(account.supports_signature_algorithm?('ml-dsa-87')).to be true
    end

    it 'should support symbols and mixed case' do
      expect(account.supports_signature_algorithm?(:ed25519)).to be true
      expect(account.supports_signature_algorithm?('ECDSA-P384')).to be true
    end

    it 'should not support ml-dsa-87 without ml-dsa support' do
      allow(Keygen).to receive(:ml_dsa?).and_return(false)

      expect(account.supports_signature_algorithm?('ml-dsa-87')).to be false
    end

    it 'should not support ml-dsa-87 when key is missing' do
      allow(account).to receive(:ml_dsa_private_key).and_return(nil)

      expect(account.supports_signature_algorithm?('ml-dsa-87')).to be_falsey
    end

    it 'should not support ml-dsa-87 when attribute is missing' do
      allow(account).to receive(:has_attribute?).and_call_original
      allow(account).to receive(:has_attribute?).with(:ml_dsa_private_key).and_return(false)

      expect(account.supports_signature_algorithm?('ml-dsa-87')).to be_falsey
    end

    it 'should not support ecdsa-p384 when key is missing' do
      allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

      expect(account.supports_signature_algorithm?('ecdsa-p384')).to be_falsey
    end

    it 'should not support ecdsa-p384 when attribute is missing' do
      allow(account).to receive(:has_attribute?).and_call_original
      allow(account).to receive(:has_attribute?).with(:ecdsa_p384_private_key).and_return(false)

      expect(account.supports_signature_algorithm?('ecdsa-p384')).to be_falsey
    end

    it 'should not support unknown algorithms' do
      expect(account.supports_signature_algorithm?('ecdsa-p521')).to be false
      expect(account.supports_signature_algorithm?('')).to be false
      expect(account.supports_signature_algorithm?(nil)).to be false
    end
  end
end
