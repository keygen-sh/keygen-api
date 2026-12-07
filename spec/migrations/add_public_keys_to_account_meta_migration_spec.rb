# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe AddPublicKeysToAccountMetaMigration do
  let(:account) { create(:account) }

  before do
    RequestMigrations.configure do |config|
      config.current_version = '1.9'
      config.versions        = {
        '1.8' => [AddPublicKeysToAccountMetaMigration],
      }
    end
  end

  it "should migrate an account's meta" do
    migrator = RequestMigrations::Migrator.new(from: '1.9', to: '1.8')
    data     = Keygen::JSONAPI.render(account)

    expect(data).to_not include(
      data: include(
        meta: anything,
      ),
    )

    migrator.migrate!(data:)

    expect(data).to include(
      data: include(
        meta: {
          publicKey: Base64.strict_encode64(account.public_key),
          keys: {
            ed25519: Base64.strict_encode64(account.ed25519_public_key),
            rsa2048: Base64.strict_encode64(account.public_key),
            ecdsa: Base64.strict_encode64(account.ecdsa_public_key),
          },
        },
      ),
    )
  end

  it "should preserve an account's existing meta" do
    migrator = RequestMigrations::Migrator.new(from: '1.9', to: '1.8')
    data     = Keygen::JSONAPI.render(account)

    data[:data][:meta] = { slackDeeplink: 'https://slack.com/app_redirect' }

    migrator.migrate!(data:)

    expect(data).to include(
      data: include(
        meta: include(
          slackDeeplink: 'https://slack.com/app_redirect',
          publicKey: anything,
          keys: anything,
        ),
      ),
    )
  end

  it 'should not migrate other resources' do
    migrator = RequestMigrations::Migrator.new(from: '1.9', to: '1.8')
    data     = Keygen::JSONAPI.render(create(:product, account:))

    expect { migrator.migrate!(data:) }.to_not change { data.deep_dup }
  end

  it 'should not migrate the current version' do
    migrator = RequestMigrations::Migrator.new(from: '1.9', to: '1.9')
    data     = Keygen::JSONAPI.render(account)

    migrator.migrate!(data:)

    expect(data).to_not include(
      data: include(
        meta: anything,
      ),
    )
  end
end
