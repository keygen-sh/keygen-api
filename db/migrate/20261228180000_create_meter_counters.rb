class CreateMeterCounters < ActiveRecord::Migration[8.1]
  verbose!

  def change
    # NB(ezekg) consumed is intentionally not indexed, so that postgres can use
    #           cheaper HOT updates for what is a very write-heavy column.
    create_table :meter_counters, id: :uuid, default: -> { 'uuid_generate_v4()' } do |t|
      t.uuid :account_id, null: false
      t.uuid :license_id, null: false
      t.uuid :meter_id, null: false
      t.bigint :consumed, null: false, default: 0
      t.timestamps

      t.index :account_id
      t.index %i[license_id meter_id], unique: true
      t.index :meter_id
    end
  end
end
