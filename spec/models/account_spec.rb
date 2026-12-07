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
  end

  describe 'public keys' do
    # FIXME(ezekg) unstub key generation and readers (see support/helpers/stub_helper.rb)
    before do
      %i[
        generate_rsa_keys! private_key public_key
        generate_ed25519_keys! ed25519_private_key ed25519_public_key
        generate_ecdsa_keys! ecdsa_private_key ecdsa_public_key
        generate_ecdsa_p384_keys! ecdsa_p384_private_key ecdsa_p384_public_key
        generate_ml_dsa_keys! ml_dsa_private_key ml_dsa_public_key
      ].each do |method|
        allow_any_instance_of(Account).to receive(method).and_call_original
      end
    end

    def count_queries(&)
      count    = 0
      callback = -> (*, payload) { count += 1 unless payload[:name] in 'SCHEMA' | 'TRANSACTION' }

      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record', &)

      count
    end

    def pick_public_keys(account)
      Account.where(id: account.id).pick(
        *Account::PUBLIC_KEY_COLUMNS.map { Account.arel_table[it] },
      )
    end

    it 'should not select public keys by default' do
      account = create(:account)
      record  = Account.find(account.id)

      expect(record.attributes.keys).to_not include(*Account::PUBLIC_KEY_COLUMNS)
      expect(Account.column_names).to_not include(*Account::PUBLIC_KEY_COLUMNS)
    end

    it 'should persist public keys on create' do
      account = create(:account)

      expect(pick_public_keys(account)).to eq [
        account.public_key,
        account.ed25519_public_key,
        account.ecdsa_public_key,
        account.ecdsa_p384_public_key,
        account.ml_dsa_public_key,
      ]

      expect(pick_public_keys(account)).to all be_present
    end

    it 'should lazily load a public key' do
      account = create(:account)
      record  = Account.find(account.id)

      expect(count_queries { record.ml_dsa_public_key }).to eq 1
      expect(count_queries { record.ml_dsa_public_key }).to eq 0
      expect(count_queries { record.ed25519_public_key }).to eq 1

      expect(record.ml_dsa_public_key).to eq account.ml_dsa_public_key
      expect(record.ml_dsa_public_key).to start_with '-----BEGIN PUBLIC KEY-----'
    end

    it 'should load public keys in a single query' do
      account = create(:account)
      record  = Account.find(account.id)

      expect(count_queries { record.load_public_keys }).to eq 1
      expect(count_queries {
        record.public_key
        record.ed25519_public_key
        record.ecdsa_public_key
        record.ecdsa_p384_public_key
        record.ml_dsa_public_key
      }).to eq 0

      expect(record.ecdsa_p384_public_key).to eq account.ecdsa_p384_public_key
    end

    it 'should not load public keys for new records' do
      account = build(:account)

      expect(count_queries { account.ml_dsa_public_key }).to eq 0
      expect(account.ml_dsa_public_key).to be_nil
    end

    it 'should persist regenerated public keys' do
      account = create(:account)
      record  = Account.find(account.id)

      expect { record.send(:regenerate_ml_dsa_keys!) }.to_not change { record.ml_dsa_public_key }

      record.update!(ml_dsa_private_key: nil)
      record.send(:regenerate_ml_dsa_keys!)
      record.save!

      expect(record.ml_dsa_public_key).to_not eq account.ml_dsa_public_key
      expect(Account.find(account.id).ml_dsa_public_key).to eq record.ml_dsa_public_key
      expect(Account.find(account.id).ml_dsa_private_key).to eq record.ml_dsa_private_key
    end

    it 'should reset public keys on reload' do
      account = create(:account)
      record  = Account.find(account.id)

      record.ml_dsa_public_key = 'foo'

      expect(record.reload.ml_dsa_public_key).to eq account.ml_dsa_public_key
    end
  end
end
