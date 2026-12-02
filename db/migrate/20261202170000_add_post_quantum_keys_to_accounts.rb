class AddPostQuantumKeysToAccounts < ActiveRecord::Migration[8.1]
  verbose!

  def change
    add_column :accounts, :ecdsa_p384_private_key, :text, null: true, if_not_exists: true
    add_column :accounts, :ecdsa_p384_public_key, :text, null: true, if_not_exists: true
    add_column :accounts, :ml_dsa_private_key, :text, null: true, if_not_exists: true
    add_column :accounts, :ml_dsa_public_key, :text, null: true, if_not_exists: true
  end
end
