# frozen_string_literal: true

module Accounts
  class PublicKeyPolicy < ApplicationPolicy
    def index?
      verify_permissions!('account.read')
      verify_environment!(
        strict: false,
      )

      case bearer
      in role: Role(:admin | :developer | :read_only)
        allow!
      else
        deny!
      end
    end

    def show?
      verify_permissions!('account.read')
      verify_environment!(
        strict: false,
      )

      case bearer
      in role: Role(:admin | :developer | :read_only)
        allow!
      else
        deny!
      end
    end

    def create?
      verify_permissions!('account.update')
      verify_environment!

      case bearer
      in role: Role(:admin | :developer)
        allow!
      else
        deny!
      end
    end
  end
end
