class SeedPostQuantumKeysForAccounts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # NB(ezekg) migration is intentionally not verbose! to avoid logging keys

  def up
    Account.where(ecdsa_p384_private_key: nil, ecdsa_p384_public_key: nil).find_each do |account|
      account.send(:generate_ecdsa_p384_keys!) # private
      account.save!(
        validate: false,
        touch: false,
      )
    end

    # NB(ezekg) ml-dsa requires openssl >= 3.5. when unsupported, accounts will need to
    #           be seeded by a later migration, once the runtime supports ml-dsa.
    return unless
      Keygen.ml_dsa?

    Account.where(ml_dsa_private_key: nil, ml_dsa_public_key: nil).find_each do |account|
      account.send(:generate_ml_dsa_keys!) # private
      account.save!(
        validate: false,
        touch: false,
      )
    end
  end

  def down
    # noop
  end
end
