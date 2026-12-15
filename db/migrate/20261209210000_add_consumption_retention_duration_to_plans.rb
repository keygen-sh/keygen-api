class AddConsumptionRetentionDurationToPlans < ActiveRecord::Migration[8.1]
  verbose!

  def change
    add_column :plans, :consumption_retention_duration, :integer, null: true, if_not_exists: true
  end
end
