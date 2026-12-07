# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Account, type: :model do
  it_behaves_like :encryptable do
    let(:record) { create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair) }

    # FIXME(ezekg) Unstub key generation methods (see support/helpers/stub_helper.rb)
    before do
      allow_any_instance_of(Account).to receive(:generate_ed25519_keys!).and_call_original
      allow_any_instance_of(Account).to receive(:generate_ecdsa_keys!).and_call_original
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

      %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256].each do |algorithm|
        it "should be valid when #{algorithm}" do
          account = build(:account, signature_algorithm: algorithm)
          account.valid?

          expect(account.errors[:signature_algorithm]).to be_empty
        end
      end

      %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
        it "should not be valid when #{algorithm} (no key pair)" do
          account = build(:account, signature_algorithm: algorithm)

          expect(account).to_not be_valid
          expect(account.errors[:signature_algorithm]).to include 'key pair not found'
        end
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

        expect { account.update!(signature_algorithm: 'ecdsa-p256') }.to(
          change { account.reload.signature_algorithm }.from(nil).to('ecdsa-p256'),
        )
      end

      %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
        it "should update when #{algorithm} (with key pair)" do
          account = create(:account)
          account.generate_key_pair(algorithm)

          expect { account.update!(signature_algorithm: algorithm) }.to(
            change { account.reload.signature_algorithm }.from(nil).to(algorithm),
          )
        end

        it "should update when #{algorithm} (with key pair from another process)" do
          account = create(:account)
          Account.find(account.id).generate_key_pair(algorithm)

          expect { account.update!(signature_algorithm: algorithm) }.to(
            change { account.reload.signature_algorithm }.from(nil).to(algorithm),
          )
        end

        it "should not update when #{algorithm} (no key pair)" do
          account = create(:account)

          expect(account.update(signature_algorithm: algorithm)).to be false
          expect(account.errors[:signature_algorithm]).to include 'key pair not found'
          expect(account.reload.signature_algorithm).to be_nil
        end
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

  describe 'keys' do
    let(:key_columns) { Account::PUBLIC_KEY_COLUMNS + Account::PRIVATE_KEY_COLUMNS }

    # FIXME(ezekg) unstub key generation and readers (see support/helpers/stub_helper.rb)
    before do
      key_columns.each { allow_any_instance_of(Account).to receive(it).and_call_original }

      %i[
        generate_rsa_keys!
        generate_ed25519_keys!
        generate_ecdsa_keys!
        generate_ecdsa_p384_keys!
        generate_ml_dsa_keys!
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

    def select_raw(account, column)
      Account.connection.select_value(
        Account.sanitize_sql(["SELECT #{column} FROM accounts WHERE id = ?", account.id]),
      )
    end

    it 'should not select keys by default' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      key_columns.each do |column|
        expect(record.has_attribute?(column)).to be false
      end
    end

    it 'should not generate opt-in key pairs on create' do
      account = create(:account)

      %w[ecdsa_p384_public_key ecdsa_p384_private_key ml_dsa_public_key ml_dsa_private_key].each do |column|
        expect(select_raw(account, column)).to be_nil
      end

      expect(account.key_pair?('ecdsa-p384')).to be false
      expect(account.key_pair?('ml-dsa-87')).to be false
    end

    it 'should have legacy key pairs' do
      account = create(:account)

      %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256].each do |algorithm|
        expect(account.key_pair?(algorithm)).to be true
      end
    end

    it 'should not have unsupported key pairs' do
      account = create(:account)

      expect(account.key_pair?('ecdsa-p521')).to be false
      expect(account.key_pair?(nil)).to be false
    end

    it 'should check for a key pair without loading it' do
      account = create(:account)
      record  = Account.find(account.id)

      expect(count_queries { expect(record.key_pair?('ml-dsa-87')).to be false }).to eq 1

      account.generate_key_pair('ml-dsa-87')

      expect(count_queries { expect(record.key_pair?('ML-DSA-87')).to be true }).to eq 1
      expect(record.has_attribute?(:ml_dsa_public_key)).to be false
      expect(record.has_attribute?(:ml_dsa_private_key)).to be false
    end

    it 'should check for a loaded key pair without a query' do
      account = create(:account)

      account.generate_key_pair('ml-dsa-87')

      expect(count_queries { expect(account.key_pair?('ml-dsa-87')).to be true }).to eq 0
    end

    %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
      it "should generate a #{algorithm} key pair" do
        account = create(:account)

        expect(account.generate_key_pair(algorithm)).to be true
        expect(account.key_pair?(algorithm)).to be true

        record = Account.find(account.id)

        expect(record.key_pair?(algorithm)).to be true
        expect(record.changed?).to be false

        Account::OPT_IN_SIGNATURE_ALGORITHMS.except(algorithm).each_key do |other|
          expect(record.key_pair?(other)).to be false
        end
      end

      it "should not replace an existing #{algorithm} key pair" do
        account = create(:account)
        account.generate_key_pair(algorithm)

        record = Account.find(account.id)
        column = Account::OPT_IN_SIGNATURE_ALGORITHMS[algorithm]
        key    = select_raw(account, column)

        expect(record.generate_key_pair(algorithm)).to be false
        expect(account.generate_key_pair(algorithm)).to be false
        expect(select_raw(account, column)).to eq key
        expect(record.public_send(column)).to eq key
      end
    end

    it 'should not generate a legacy key pair' do
      account = create(:account)

      expect { account.generate_key_pair('ed25519') }.to raise_error KeyError
    end

    it 'should count accounts' do
      create_list(:account, 2)

      expect(Account.count).to eq 2
      expect(Account.where.not(id: nil).count).to eq 2
    end

    it 'should lazily load a public key' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      expect(count_queries { record.ml_dsa_public_key }).to eq 1
      expect(count_queries { record.ml_dsa_public_key }).to eq 0
      expect(count_queries { record.ed25519_public_key }).to eq 1

      expect(record.ml_dsa_public_key).to eq account.ml_dsa_public_key
      expect(record.ml_dsa_public_key).to start_with '-----BEGIN PUBLIC KEY-----'
    end

    it 'should lazily load and decrypt a private key' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      expect(count_queries { record.ml_dsa_private_key }).to eq 1
      expect(count_queries { record.ml_dsa_private_key }).to eq 0

      expect(record.ml_dsa_private_key).to eq account.ml_dsa_private_key
      expect(record.ml_dsa_private_key).to start_with '-----BEGIN PRIVATE KEY-----'
      expect(record.private_key).to eq account.private_key
    end

    it 'should load keys in a single query' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      expect(count_queries { record.load_lazy_columns }).to eq 1
      expect(count_queries { key_columns.each { record.public_send(it) } }).to eq 0

      key_columns.each do |column|
        expect(record.public_send(column)).to eq account.public_send(column)
      end
    end

    it 'should not dirty the record when loading keys' do
      record = Account.find(create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair).id)

      record.load_lazy_columns

      expect(record.changed?).to be false
      expect { record.save! }.to_not change { record.reload.updated_at }
      expect(record.saved_changes).to be_empty
    end

    it 'should not load keys for new records' do
      account = build(:account)

      expect(count_queries { account.ml_dsa_public_key }).to eq 0
      expect(count_queries { account.ml_dsa_private_key }).to eq 0
    end

    it 'should encrypt private keys' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)

      Account::PRIVATE_KEY_COLUMNS.each do |column|
        raw = select_raw(account, column)

        expect(raw).to_not include account.public_send(column)
        expect(JSON.parse(raw)).to include('p', 'h')
      end
    end

    it 'should persist regenerated keys' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      record.ml_dsa_private_key = nil
      record.send(:regenerate_ml_dsa_keys!)

      expect(record.changed).to include('ml_dsa_private_key', 'ml_dsa_public_key')

      record.save!

      reloaded = Account.find(account.id)

      expect(reloaded.ml_dsa_public_key).to_not eq account.ml_dsa_public_key
      expect(reloaded.ml_dsa_public_key).to eq record.ml_dsa_public_key
      expect(reloaded.ml_dsa_private_key).to eq record.ml_dsa_private_key
      expect(select_raw(account, :ml_dsa_private_key)).to_not include record.ml_dsa_private_key
    end

    it 'should lazily load keys after a cache round-trip' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Marshal.load(Marshal.dump(Account.find(account.id)))

      expect(record.has_attribute?(:ml_dsa_private_key)).to be false
      expect(record.ml_dsa_private_key).to eq account.ml_dsa_private_key
    end

    it 'should keep loaded keys after a cache round-trip' do
      account = create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair)
      record  = Account.find(account.id)

      record.ed25519_private_key

      record = Marshal.load(Marshal.dump(record))

      expect(count_queries { record.ed25519_private_key }).to eq 0
      expect(record.ed25519_private_key).to eq account.ed25519_private_key
      expect(record.has_attribute?(:ml_dsa_private_key)).to be false
    end
  end
end
