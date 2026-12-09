# frozen_string_literal: true

FactoryBot.define do
  factory :consumption do
    initialize_with { new(**attributes.reject { _2 in NIL_ACCOUNT | NIL_ENVIRONMENT }) }

    account     { NIL_ACCOUNT }
    environment { NIL_ENVIRONMENT }
    license     { build(:license, account:, environment:) }
    meter       { build(:meter, account:, environment:) }
    entitlement { meter.entitlement }

    # NB(ezekg) clickhouse will default to a zeroed UUID if omitted
    id { SecureRandom.uuid_v7 }

    amount       { 1 }
    created_at   { Time.current }
    created_date { created_at.to_date || Date.current }

    trait :in_isolated_environment do
      environment { build(:environment, :isolated, account:) }
    end

    trait :isolated do
      in_isolated_environment
    end

    trait :in_shared_environment do
      environment { build(:environment, :shared, account:) }
    end

    trait :shared do
      in_shared_environment
    end

    trait :in_nil_environment do
      environment { nil }
    end

    trait :global do
      in_nil_environment
    end
  end
end
