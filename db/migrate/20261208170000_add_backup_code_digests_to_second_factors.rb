class AddBackupCodeDigestsToSecondFactors < ActiveRecord::Migration[8.1]
  verbose!

  def change
    add_column :second_factors, :backup_code_digests, :string, array: true, null: false, default: [], if_not_exists: true
  end
end
