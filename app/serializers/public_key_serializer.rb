# frozen_string_literal: true

class PublicKeySerializer < BaseSerializer
  type 'public-keys'

  attribute :algorithm
  attribute :signature_algorithms
  attribute :key

  relationship :account do
    linkage always: true do
      { type: :accounts, id: @object.account_id }
    end
    link :related do
      @url_helpers.v1_account_path @object.account_id
    end
  end

  link :self do
    @url_helpers.priv_account_public_key_path @object.account_id, @object
  end
end
