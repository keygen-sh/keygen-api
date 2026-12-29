# frozen_string_literal: true

FactoryBot.define do
  factory :meter_counter do
    initialize_with { new(**attributes.reject { _2 in NIL_ACCOUNT }) }

    account { NIL_ACCOUNT }
    license { build(:license, account:) }
    meter   { build(:meter, :limited, account:) }

    consumed { 0 }
  end
end
