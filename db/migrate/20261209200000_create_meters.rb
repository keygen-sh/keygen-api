class CreateMeters < ActiveRecord::Migration[8.1]
  verbose!

  def change
    create_table :meters, id: :uuid, default: -> { 'uuid_generate_v4()' } do |t|
      t.uuid :account_id, null: false
      t.uuid :environment_id
      t.uuid :entitlement_id, null: false
      t.string :consumption_strategy, null: false
      t.string :overage_strategy, null: false
      t.bigint :limit
      t.timestamps

      t.index %i[account_id created_at], order: { created_at: :desc }
      t.index :entitlement_id, unique: true
      t.index :environment_id
    end
  end
end
