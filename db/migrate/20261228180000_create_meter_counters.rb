class CreateMeterCounters < ActiveRecord::Migration[8.1]
  verbose!

  def change
    # NB(ezekg) none of the totals are indexed, so that postgres can use cheaper
    #           HOT updates for what are very write-heavy columns.
    create_table :meter_counters, id: :uuid, default: -> { 'uuid_generate_v4()' } do |t|
      t.uuid :account_id, null: false
      t.uuid :license_id, null: false
      t.uuid :meter_id, null: false

      # consumed = seeded + reserved - released
      t.bigint :consumed, null: false, default: 0
      t.bigint :seeded, null: false, default: 0
      t.bigint :released, null: false, default: 0

      # the last day usage was reserved on, and how much was reserved on it
      t.date :day
      t.bigint :day_reserved, null: false, default: 0
      t.timestamps

      t.index :account_id
      t.index %i[license_id meter_id], unique: true
      t.index :meter_id
    end
  end
end
