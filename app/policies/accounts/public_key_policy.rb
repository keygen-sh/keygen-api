# frozen_string_literal: true

module Accounts
  class PublicKeyPolicy < ApplicationPolicy
    def index?
      verify_permissions!('account.read')
      verify_environment!(
        strict: false,
      )

      allow!
    end

    def show?
      verify_permissions!('account.read')
      verify_environment!(
        strict: false,
      )

      allow!
    end
  end
end
