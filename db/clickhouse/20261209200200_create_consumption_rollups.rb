# frozen_string_literal: true

class CreateConsumptionRollups < ActiveRecord::Migration[8.1]
  verbose!

  def up
    # daily totals per license and meter, so that reading a meter's usage never
    # has to scan raw consumptions. rollups are kept after the consumptions they
    # were summed from have expired.
    #
    # totals are also kept per meter counter, so that a counter can be reconciled
    # with exactly what was reserved with it. it's null for unenforced usage.
    create_table :consumption_rollups, id: false,
      options: 'SummingMergeTree((amount, count)) ORDER BY (account_id, license_id, meter_id, created_date, counter_id) SETTINGS allow_nullable_key = 1, non_replicated_deduplication_window = 10000',
      force: :cascade do |t|
      t.uuid :account_id, null: false
      t.uuid :license_id, null: false
      t.uuid :meter_id, null: false
      t.uuid :counter_id, null: true
      t.date :created_date, null: false
      t.column :amount, 'Int64', null: false, default: 0
      t.column :count, 'UInt64', null: false, default: 0
    end

    execute <<~SQL.squish
      CREATE MATERIALIZED VIEW consumption_rollups_mv TO consumption_rollups AS
      SELECT
        account_id,
        license_id,
        meter_id,
        counter_id,
        created_date,
        sum(amount) AS amount,
        count() AS count
      FROM
        consumptions
      GROUP BY
        account_id,
        license_id,
        meter_id,
        counter_id,
        created_date
    SQL
  end

  def down
    execute 'DROP VIEW consumption_rollups_mv'

    drop_table :consumption_rollups
  end
end
