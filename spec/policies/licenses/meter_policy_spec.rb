# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Licenses::MeterPolicy, type: :policy do
  subject { described_class.new(record, account:, environment:, bearer:, token:, license:) }

  with_role_authorization :admin do
    with_scenarios %i[accessing_a_license] do
      with_token_authentication do
        with_permissions %w[meter.read] do
          without_token_permissions { denies :index }

          allows :index
        end

        with_wildcard_permissions do
          without_token_permissions do
            denies :index, :show
          end

          allows :index, :show
        end

        with_default_permissions do
          without_token_permissions do
            denies :index, :show
          end

          allows :index, :show
        end

        without_permissions do
          denies :index, :show
        end

        within_environment :isolated do
          with_bearer_and_token_trait :in_shared_environment do
            denies :index, :show
          end

          with_bearer_and_token_trait :in_nil_environment do
            denies :index, :show
          end

          allows :index, :show
        end

        within_environment :shared do
          with_bearer_and_token_trait :in_isolated_environment do
            denies :index, :show
          end

          with_bearer_and_token_trait :in_nil_environment do
            allows :index, :show
          end

          allows :index, :show
        end

        within_environment nil do
          with_bearer_and_token_trait :in_isolated_environment do
            denies :index, :show
          end

          with_bearer_and_token_trait :in_shared_environment do
            denies :index, :show
          end

          allows :index, :show
        end
      end
    end

    with_scenarios %i[accessing_another_account accessing_a_license] do
      with_token_authentication do
        with_permissions %w[meter.read] do
          denies :index
        end

        with_wildcard_permissions do
          denies :index, :show
        end

        with_default_permissions do
          denies :index, :show
        end

        without_permissions do
          denies :index, :show
        end
      end
    end
  end

  with_role_authorization :product do
    with_scenarios %i[accessing_its_license] do
      with_token_authentication do
        with_permissions %w[meter.read] do
          without_token_permissions { denies :index }

          allows :index
        end

        with_wildcard_permissions do
          allows :index, :show
        end

        with_default_permissions do
          allows :index, :show
        end

        without_permissions do
          denies :index, :show
        end
      end
    end

    with_scenarios %i[accessing_a_license] do
      with_token_authentication do
        with_wildcard_permissions do
          denies :index, :show
        end

        with_default_permissions do
          denies :index, :show
        end
      end
    end
  end

  with_role_authorization :license do
    with_scenarios %i[accessing_itself] do
      with_license_authentication do
        with_permissions %w[meter.read] do
          allows :index
        end

        with_wildcard_permissions do
          allows :index, :show
        end

        with_default_permissions do
          allows :index, :show
        end

        without_permissions do
          denies :index, :show
        end
      end

      with_token_authentication do
        with_default_permissions do
          allows :index, :show
        end

        without_permissions do
          denies :index, :show
        end
      end
    end

    with_scenarios %i[accessing_a_license] do
      with_license_authentication do
        with_wildcard_permissions do
          denies :index, :show
        end

        with_default_permissions do
          denies :index, :show
        end
      end
    end
  end

  with_role_authorization :user do
    with_bearer_trait :with_owned_licenses do
      with_scenarios %i[accessing_its_license] do
        with_token_authentication do
          with_permissions %w[meter.read] do
            without_token_permissions { denies :index }

            allows :index
          end

          with_wildcard_permissions do
            allows :index, :show
          end

          with_default_permissions do
            allows :index, :show
          end

          without_permissions do
            denies :index, :show
          end
        end
      end
    end

    with_bearer_trait :with_user_licenses do
      with_scenarios %i[accessing_its_license] do
        with_token_authentication do
          with_wildcard_permissions do
            allows :index, :show
          end

          with_default_permissions do
            allows :index, :show
          end
        end
      end
    end

    with_scenarios %i[accessing_a_license] do
      with_token_authentication do
        with_wildcard_permissions do
          denies :index, :show
        end

        with_default_permissions do
          denies :index, :show
        end
      end
    end
  end

  without_authorization do
    with_scenarios %i[accessing_a_license] do
      without_authentication do
        denies :index, :show
      end
    end
  end
end
