# frozen_string_literal: true

class MeterPolicy < ApplicationPolicy
  def index?
    verify_permissions!('meter.read')
    verify_environment!(
      strict: false,
    )

    case bearer
    in role: Role(:admin | :developer | :sales_agent | :support_agent | :read_only | :product | :environment)
      allow!
    in role: Role(:user | :license) if (record.map(&:entitlement_id) - bearer.entitlement_ids).empty?
      allow!
    else
      deny!
    end
  end

  def show?
    verify_permissions!('meter.read')
    verify_environment!(
      strict: false,
    )

    case bearer
    in role: Role(:admin | :developer | :sales_agent | :support_agent | :read_only | :product | :environment)
      allow!
    in role: Role(:user | :license) if record.entitlement_id.in?(bearer.entitlement_ids)
      allow!
    else
      deny!
    end
  end

  def create?
    verify_permissions!('meter.create')
    verify_environment!

    case bearer
    in role: Role(:admin | :developer | :environment)
      allow!
    else
      deny!
    end
  end

  def update?
    verify_permissions!('meter.update')
    verify_environment!

    case bearer
    in role: Role(:admin | :developer | :environment)
      allow!
    else
      deny!
    end
  end

  def destroy?
    verify_permissions!('meter.delete')
    verify_environment!

    case bearer
    in role: Role(:admin | :developer | :environment)
      allow!
    else
      deny!
    end
  end
end
