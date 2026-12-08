# frozen_string_literal: true

class SessionSerializer < BaseSerializer
  type 'sessions'

  attribute :ip
  attribute :user_agent
  attribute :expiry
  attribute :last_used do
    @object.last_used_at
  end
  attribute :current do
    @object.id == Current.session&.id
  end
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

  relationship :bearer do
    linkage always: true
    link :related do
      @url_helpers.polymorphic_path [:v1, @object.account, @object.bearer]
    end
  end

  link :self do
    @url_helpers.priv_account_session_path @object.account_id, @object
  end
end
