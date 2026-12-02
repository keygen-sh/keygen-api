# frozen_string_literal: true

FactoryBot.define do
  factory :account do
    initialize_with { new(skip_slack_invite: true, skip_welcome_email: true, **attributes) }

    slug { "#{Faker::Internet.domain_name.parameterize}-#{SecureRandom.hex(4)}" }
    name { Faker::Company.name }

    # NOTE(ezekg) accounts default to the legacy signature algorithm in tests: use
    #             the :cnsa trait, or a nil algorithm, for the new account default
    signature_algorithm { 'ed25519' }

    billing { nil }
    plan

    after :build do |account|
      account.billing = build(:billing, account:)
      account.users << build(:admin, account:, environment: nil)
    end

    trait :std do
      plan { build(:plan, :std) }
    end

    trait :ent do
      plan { build(:plan, :ent) }
    end

    trait :cnsa do
      signature_algorithm { nil }
    end

    trait :unprotected do
      protected { false }
    end

    trait :protected do
      protected { true }
    end
  end
end
