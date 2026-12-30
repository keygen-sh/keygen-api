# frozen_string_literal: true

module Api::V1
  class MetersController < Api::V1::BaseController
    use_clickhouse

    has_scope(:entitlement) { |c, s, v| s.for_entitlement(v) }

    before_action :require_ee!
    before_action :scope_to_current_account!
    before_action :require_active_subscription!
    before_action :authenticate_with_token!
    before_action :set_meter, only: %i[show update destroy]

    def index
      meters = apply_pagination(authorized_scope(apply_scopes(current_account.meters)))
      authorize! meters

      render jsonapi: meters
    end

    def show
      authorize! meter

      render jsonapi: meter
    end

    typed_params {
      format :jsonapi

      param :data, type: :hash do
        param :type, type: :string, inclusion: { in: %w[meter meters] }
        param :attributes, type: :hash, optional: true do
          param :consumption_strategy, type: :string, optional: true
          param :overage_strategy, type: :string, optional: true
          param :limit, type: :integer, allow_nil: true, optional: true
        end
        param :relationships, type: :hash do
          param :entitlement, type: :hash do
            param :data, type: :hash do
              param :type, type: :string, inclusion: { in: %w[entitlement entitlements] }
              param :id, type: :uuid
            end
          end
          Keygen.ee do |license|
            next unless
              license.entitled?(:environments)

            param :environment, type: :hash, optional: true do
              param :data, type: :hash, allow_nil: true do
                param :type, type: :string, inclusion: { in: %w[environment environments] }
                param :id, type: :uuid
              end
            end
          end
        end
      end
    }
    def create
      meter = current_account.meters.new(meter_params)
      authorize! meter

      if meter.save
        BroadcastEventService.call(
          event: 'meter.created',
          account: current_account,
          resource: meter,
        )

        render jsonapi: meter, status: :created, location: v1_account_meter_url(meter.account, meter)
      else
        render_unprocessable_resource meter
      end
    end

    typed_params {
      format :jsonapi

      param :data, type: :hash do
        param :type, type: :string, inclusion: { in: %w[meter meters] }
        param :id, type: :string, optional: true, noop: true
        param :attributes, type: :hash do
          param :consumption_strategy, type: :string, optional: true
          param :overage_strategy, type: :string, optional: true
          param :limit, type: :integer, allow_nil: true, optional: true
        end
      end
    }
    def update
      authorize! meter

      if meter.update(meter_params)
        BroadcastEventService.call(
          event: 'meter.updated',
          account: current_account,
          resource: meter,
        )

        render jsonapi: meter
      else
        render_unprocessable_resource meter
      end
    end

    def destroy
      authorize! meter

      BroadcastEventService.call(
        event: 'meter.deleted',
        account: current_account,
        resource: meter,
      )

      meter.destroy
    end

    private

    attr_reader :meter

    def set_meter
      scoped_meters = authorized_scope(current_account.meters)

      @meter = scoped_meters.find(params[:id])

      Current.resource = meter
    end

    def require_ee!
      super(entitlements: %i[meters])
    end
  end
end
