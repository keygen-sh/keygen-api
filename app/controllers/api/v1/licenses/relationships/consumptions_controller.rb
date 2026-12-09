# frozen_string_literal: true

module Api::V1::Licenses::Relationships
  class ConsumptionsController < Api::V1::BaseController
    MAX_AMOUNT = 2_147_483_647

    use_clickhouse

    has_scope(:date, type: :hash, using: [:start, :end]) { |c, s, v| s.for_date_range(*v) }
    has_scope(:entitlement) { |c, s, v| s.for_entitlement(v) }
    has_scope(:meter) { |c, s, v| s.for_meter(v) }

    before_action :require_ee!
    before_action :scope_to_current_account!
    before_action :require_active_subscription!
    before_action :authenticate_with_token!
    before_action :set_license

    authorize :license

    def index
      # NB(ezekg) consumptions are scoped through an already authorized license, since
      #           we can't join clickhouse onto our primary database to scope them
      consumptions = apply_pagination(apply_scopes(license.consumptions.where(account_id: current_account.id).ordered))
      authorize! consumptions,
        with: Licenses::ConsumptionPolicy

      render jsonapi: consumptions
    end

    typed_params {
      format :jsonapi

      param :data, type: :array, length: { minimum: 1, maximum: 100 } do
        items type: :hash do
          param :type, type: :string, inclusion: { in: %w[consumption consumptions] }
          param :attributes, type: :hash, optional: true do
            param :amount, type: :integer, optional: true
          end
          param :relationships, type: :hash do
            param :meter, type: :hash do
              param :data, type: :hash do
                param :type, type: :string, inclusion: { in: %w[meter meters] }
                param :id, type: :uuid
              end
            end
          end
        end
      end
    }
    def create
      authorize! license,
        with: Licenses::ConsumptionPolicy

      consumptions_params = consumption_params.map { it.reverse_merge(amount: 1) }

      consumptions_params.each_with_index do |consumption, index|
        next if
          consumption[:amount].between?(1, MAX_AMOUNT)

        return render_bad_request(
          detail: "must be a number between 1 and #{MAX_AMOUNT}",
          source: {
            pointer: "/data/#{index}/attributes/amount",
          },
        )
      end

      consumptions = LicenseConsumptionService.call(
        account: current_account,
        license:,
        consumptions: consumptions_params,
      )

      # NB(ezekg) consumptions are written asynchronously, in bulk
      render jsonapi: consumptions, status: :accepted
    rescue LicenseConsumptionService::MeterNotFoundError => e
      render_unprocessable_entity(
        detail: e.message,
        code: 'METER_NOT_FOUND',
        source: {
          pointer: "/data/#{e.index}/relationships/meter",
        },
      )
    rescue LicenseConsumptionService::LimitExceededError => e
      render_unprocessable_entity(
        detail: e.message,
        code: 'METER_LIMIT_EXCEEDED',
        source: {
          pointer: "/data/#{e.index}/attributes/amount",
        },
      )
    end

    private

    attr_reader :license

    def set_license
      scoped_licenses = authorized_scope(current_account.licenses)

      @license = FindByAliasService.call(scoped_licenses, id: params[:license_id], aliases: :key)

      Current.resource = license
    end

    def require_ee!
      super(entitlements: %i[meters])
    end
  end
end
