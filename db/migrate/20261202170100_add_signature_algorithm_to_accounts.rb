class AddSignatureAlgorithmToAccounts < ActiveRecord::Migration[8.1]
  verbose!

  # NB(ezekg) intentionally nullable and without a default: accounts with a
  #           nil signature algorithm use the default i.e. ed25519
  def change
    add_column :accounts, :signature_algorithm, :string, null: true, if_not_exists: true
  end
end
