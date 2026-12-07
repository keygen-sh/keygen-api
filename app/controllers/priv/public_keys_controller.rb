# frozen_string_literal: true

module Priv
  class PublicKeysController < Api::V1::BaseController
    before_action :scope_to_current_account!
    before_action :authenticate_with_token!

    def index
      public_keys = PublicKey.all(current_account)
      authorize! public_keys,
        with: Accounts::PublicKeyPolicy

      render jsonapi: public_keys
    end

    def show
      public_key = PublicKey.find(current_account, params[:id])
      authorize! public_key,
        with: Accounts::PublicKeyPolicy

      render jsonapi: public_key
    end
  end
end
