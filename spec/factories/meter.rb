# frozen_string_literal: true

FactoryBot.define do
  factory :meter do
    initialize_with { new(**attributes.reject { _2 in NIL_ACCOUNT | NIL_ENVIRONMENT }) }

    account     { NIL_ACCOUNT }
    environment { NIL_ENVIRONMENT }
    entitlement { build(:entitlement, account:, environment:) }

    consumption_strategy { 'INCREMENT' }
    overage_strategy     { 'NO_OVERAGE' }
    limit                { nil }

    trait :incrementing do
      consumption_strategy { 'INCREMENT' }
    end

    trait :decrementing do
      consumption_strategy { 'DECREMENT' }
      limit                { 100 }
    end

    trait :limited do
      limit { 100 }
    end

    trait :allow_overage do
      overage_strategy { 'ALWAYS_ALLOW_OVERAGE' }
    end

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
