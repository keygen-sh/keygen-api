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

    typed_params {
      format :jsonapi

      param :data, type: :hash do
        param :type, type: :string, inclusion: { in: %w[publicKey publicKeys public-key public-keys public_key public_keys] }
        param :attributes, type: :hash do
          param :algorithm, type: :string
        end
      end
    }
    def create
      public_key = PublicKey.new(account: current_account, **public_key_params)
      authorize! public_key,
        with: Accounts::PublicKeyPolicy

      if public_key.save
        render jsonapi: public_key, status: :created, location: priv_account_public_key_url(public_key.account_id, public_key)
      else
        render_unprocessable_resource public_key
      end
    end
  end
end
