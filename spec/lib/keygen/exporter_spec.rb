# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

require_dependency Rails.root / 'lib' / 'keygen'

describe Keygen::Exporter do
  let(:account)    { create(:account) }
  let(:account_id) { account.id }

  # run association async destroys inline
  before { Sidekiq::Testing.inline! }
  after  { Sidekiq::Testing.fake! }

  around do |example|
    perform_enqueued_jobs { example.run }
  end

  it 'should not raise for valid io', :ignore_potential_false_positives do
    expect { Keygen::Exporter.export(account, to: StringIO.new) }
      .to_not raise_error ArgumentError
  end

  it 'should raise for invalid io' do
    expect { Keygen::Exporter.export(account, to: '') }
      .to raise_error ArgumentError
  end

  it 'should not raise for valid version 1' do
    expect { Keygen::Exporter.export(account, to: StringIO.new, version: 1) }
      .to_not raise_error
  end

  it 'should raise for invalid version' do
    expect { Keygen::Exporter.export(account, to: StringIO.new, version: 42) }
      .to raise_error Keygen::Exporter::UnsupportedVersionError
  end

  it 'should not raise for valid digest' do
    expect { Keygen::Exporter.export(account, to: StringIO.new, digest: Digest::SHA256.new) }
      .to_not raise_error
  end

  it 'should raise for invalid digest' do
    expect { Keygen::Exporter.export(account, to: StringIO.new, digest: nil) }
      .to raise_error ArgumentError
  end

  context 'with encryption' do
    let(:secret_key) { SecureRandom.hex }

    before do
      create_list(:user, 5, account:)
      create_list(:license, 5, account:)
      create_list(:machine, 5, account:)
    end

    it 'should export' do
      export = Keygen::Exporter.export(account, to: StringIO.new, secret_key:)

      expect(export.size).to be > 1.byte
    end

    it 'should be versioned' do
      export  = Keygen::Exporter.export(account, to: StringIO.new, secret_key:)
      version = export.read(1).unpack1('C')

      expect(version).to eq Keygen::Exporter::VERSION
    end

    it 'should be importable' do
      export = Keygen::Exporter.export(account, to: StringIO.new, secret_key:)
      account.destroy!

      expect { Keygen::Importer.import(from: export, account_id:, secret_key:) }.to_not raise_error
    end

    %w[sha512 sha256 md5].each do |digest|
      digest_class = "Digest::#{digest.upcase}".constantize

      it "should calculate a valid #{digest} digest" do
        export = Keygen::Exporter.export(account, to: StringIO.new, digest: digest_class.new, secret_key:)

        expect(export.hexdigest).to eq digest_class.hexdigest(export.read)
      end
    end
  end

  context 'without encryption' do
    before do
      create_list(:user, 5, account:)
      create_list(:license, 5, account:)
      create_list(:machine, 5, account:)
    end

    it 'should export' do
      export = Keygen::Exporter.export(account, to: StringIO.new)

      expect(export.size).to be > 1.byte
    end

    it 'should be versioned' do
      export  = Keygen::Exporter.export(account, to: StringIO.new)
      version = export.read(1).unpack1('C')

      expect(version).to eq Keygen::Exporter::VERSION
    end

    it 'should be importable' do
      export = Keygen::Exporter.export(account, to: StringIO.new)
      account.destroy!

      expect { Keygen::Importer.import(from: export, account_id:) }.to_not raise_error
    end

    %w[sha512 sha256 md5].each do |digest|
      digest_class = "Digest::#{digest.upcase}".constantize

      it "should calculate a valid #{digest} digest" do
        export = Keygen::Exporter.export(account, to: StringIO.new, digest: digest_class.new)

        expect(export.hexdigest).to eq digest_class.hexdigest(export.read)
      end
    end
  end

  context 'with keys' do
    let(:account) { create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair) }

    # FIXME(ezekg) unstub key generation and readers (see support/helpers/stub_helper.rb)
    before do
      Account::PUBLIC_KEY_COLUMNS.each { allow_any_instance_of(Account).to receive(it).and_call_original }
      Account::PRIVATE_KEY_COLUMNS.each { allow_any_instance_of(Account).to receive(it).and_call_original }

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

    it 'should export and import lazy keys' do
      keys   = Account.unscoped.where(id: account_id).pick(*Account::PUBLIC_KEY_COLUMNS, *Account::PRIVATE_KEY_COLUMNS)
      export = Keygen::Exporter.export(Account.find(account_id), to: StringIO.new)

      account.destroy!

      Keygen::Importer.import(from: export, account_id:)

      expect(keys).to all be_present
      expect(Account.unscoped.where(id: account_id).pick(*Account::PUBLIC_KEY_COLUMNS, *Account::PRIVATE_KEY_COLUMNS)).to eq keys
    end
  end

  context 'with stdout' do
    it 'should export' do
      expect { Keygen::Exporter.export(account, to: $stdout) }.to(
        output.to_stdout,
      )
    end
  end
end
