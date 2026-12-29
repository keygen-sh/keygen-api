# frozen_string_literal: true

class ConsumptionRollup < ClickhouseRecord
  include Keygen::EE::ProtectedClass[entitlements: %i[meters]]
  include Accountable

  has_account

  ##
  # totals returns the total amount consumed for a license, keyed by meter ID.
  #
  # NB(ezekg) rows are summed at query time because a SummingMergeTree only
  #           collapses rows in the background, during merges.
  def self.totals(account_id:, license_id:, meter_ids:)
    return {} if
      meter_ids.empty?

    totals = unscoped.where(account_id:, license_id:, meter_id: meter_ids)
                     .group(:meter_id)
                     .sum(:amount)

    totals.transform_values(&:to_i)
  end

  ##
  # totals_by_counter returns the amounts consumed for multiple licenses, keyed by
  # license ID, meter ID, and the ID of the meter counter the usage was reserved
  # with, which is nil for usage that wasn't reserved.
  #
  # each value is a pair: the total amount, and the amount since the given date.
  def self.totals_by_counter(account_id:, license_ids:, meter_ids:, since:)
    return {} if
      license_ids.empty? || meter_ids.empty?

    rows = unscoped.where(account_id:, license_id: license_ids, meter_id: meter_ids)
                   .group(:license_id, :meter_id, :counter_id)
                   .pluck(
                     :license_id,
                     :meter_id,
                     :counter_id,
                     Arel.sql('sum(amount)'),
                     Arel.sql(sanitize_sql(['sumIf(amount, created_date >= ?)', since.to_date])),
                   )

    rows.to_h do |license_id, meter_id, counter_id, total, recent|
      [[license_id, meter_id, counter_id], [total.to_i, recent.to_i]]
    end
  end
end
