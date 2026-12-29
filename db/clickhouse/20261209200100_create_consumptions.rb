# frozen_string_literal: true

class CreateConsumptions < ActiveRecord::Migration[8.1]
  verbose!

  def up
    # NB(ezekg) the deduplication window lets us retry a failed insert without
    #           double counting, via an insert_deduplication_token
    create_table :consumptions, id: false,
      options: 'MergeTree PARTITION BY toYYYYMM(created_date) ORDER BY (account_id, license_id, created_date, UUIDToNum(id)) TTL created_at + INTERVAL ttl SECOND SETTINGS non_replicated_deduplication_window = 10000',
      force: :cascade do |t|
      t.uuid :id, null: false
      t.uuid :account_id, null: false
      t.uuid :environment_id, null: true
      t.uuid :license_id, null: false
      t.uuid :entitlement_id, null: false
      t.uuid :meter_id, null: false

      # the meter counter usage was reserved with, if the meter was enforced
      t.uuid :counter_id, null: true
      t.column :amount, 'Int64', null: false, default: 1
      t.date :created_date, null: false
      t.datetime :created_at, precision: 3, null: false

      # TTL in seconds (set per-account at insert time)
      t.column :ttl, 'UInt32', null: false, default: 90.days.to_i

      t.index :environment_id, name: 'idx_environment', type: 'bloom_filter', granularity: 4
      t.index :entitlement_id, name: 'idx_entitlement', type: 'bloom_filter', granularity: 4
      t.index :meter_id, name: 'idx_meter', type: 'bloom_filter', granularity: 4
      t.index :id, name: 'idx_id', type: 'bloom_filter', granularity: 4
    end
  end

  def down
    drop_table :consumptions
  end
end
