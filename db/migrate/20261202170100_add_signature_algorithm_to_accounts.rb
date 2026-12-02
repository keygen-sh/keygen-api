class AddSignatureAlgorithmToAccounts < ActiveRecord::Migration[8.1]
  verbose!

  # NB(ezekg) intentionally nullable and without a default: existing accounts
  #           keep a nil signature algorithm i.e. the legacy defaults
  def change
    add_column :accounts, :signature_algorithm, :string, null: true, if_not_exists: true
  end
end
