# frozen_string_literal: true

# NB: sessions have no permissions of their own, since a bearer should always be
#     able to see and revoke their own sessions e.g. to log out.
class SessionPolicy < ApplicationPolicy
  scope_for :active_record_relation do |relation|
    relation.for_environment(environment).where(bearer:)
  end

  def index?
    verify_environment!(
      strict: false,
    )

    record.all? { it.bearer == bearer }
  end

  def show?
    verify_environment!(
      strict: false,
    )

    record.bearer == bearer
  end

  def destroy?
    verify_environment!

    record.bearer == bearer
  end
end
