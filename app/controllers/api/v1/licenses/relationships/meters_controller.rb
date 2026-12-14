# frozen_string_literal: true

module Api::V1::Licenses::Relationships
  class MetersController < Api::V1::BaseController
    use_clickhouse

    before_action :require_ee!
    before_action :scope_to_current_account!
    before_action :require_active_subscription!
    before_action :authenticate_with_token!
    before_action :set_license

    authorize :license

    def index
      meters = apply_pagination(authorized_scope(apply_scopes(license.meters)))
      authorize! meters,
        with: Licenses::MeterPolicy

      render jsonapi: Meter::Usage.attach(meters, license:, account: current_account)
    end

    def show
      meter = license.meters.find(params[:id])
      authorize! meter,
        with: Licenses::MeterPolicy

      render jsonapi: Meter::Usage.attach(meter, license:, account: current_account)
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
