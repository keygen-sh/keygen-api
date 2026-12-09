# frozen_string_literal: true

class MeterSerializer < BaseSerializer
  type 'meters'

  attribute :consumption_strategy
  attribute :overage_strategy
  attribute :limit
  attribute :created do
    @object.created_at
  end
  attribute :updated do
    @object.updated_at
  end

  relationship :account do
    linkage always: true do
      { type: :accounts, id: @object.account_id }
    end
    link :related do
      @url_helpers.v1_account_path @object.account_id
    end
  end

  ee do
    relationship :environment do
      linkage always: true do
        if @object.environment_id.present?
          { type: :environments, id: @object.environment_id }
        else
          nil
        end
      end
      link :related do
        if @object.environment_id.present?
          @url_helpers.v1_account_environment_path @object.account_id, @object.environment_id
        else
          nil
        end
      end
    end
  end

  relationship :entitlement do
    linkage always: true do
      { type: :entitlements, id: @object.entitlement_id }
    end
    link :related do
      @url_helpers.v1_account_entitlement_path @object.account_id, @object.entitlement_id
    end
  end

  link :self do
    @url_helpers.v1_account_meter_path @object.account_id, @object
  end

  # usage is only present when a meter is rendered for a license
  meta do
    next if
      @object.usage.nil?

    {
      count: @object.usage.count,
      consumed: @object.usage.consumed,
      remaining: @object.usage.remaining,
    }
  end
end
