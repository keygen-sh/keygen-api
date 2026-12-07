# frozen_string_literal: true

class AddPublicKeysToAccountMetaMigration < BaseMigration
  description %(adds public keys to an Account's meta)

  migrate if: -> body { body in data: { type: /\Aaccounts\z/, id: String } } do |body|
    account_id = body.dig(:data, :id)
    account    = if Current.account&.id == account_id
                   Current.account
                 else
                   Account.find_by(id: account_id)
                 end

    next if
      account.nil?

    # NB(ezekg) ecdsa-p384 and ml-dsa-87 keys are new and only available via the
    #           public keys endpoint, so we only include legacy keys here
    account.load_lazy_columns(:public_key, :ed25519_public_key, :ecdsa_public_key)

    rsa2048_key = Base64.strict_encode64(account.public_key)

    body[:data][:meta] = {
      **body[:data][:meta].to_h,
      publicKey: rsa2048_key,
      keys: {
        ed25519: Base64.strict_encode64(account.ed25519_public_key),
        rsa2048: rsa2048_key,
        ecdsa: Base64.strict_encode64(account.ecdsa_public_key),
      },
    }
  end

  response if: -> res { res.status < 400 && res.request.params in controller: 'api/v1/accounts',
                                                                  action: 'show' | 'create' | 'update' } do |res|
    body = JSON.parse(res.body, symbolize_names: true)

    migrate!(body)

    res.body = JSON.generate(body)
  end
end
