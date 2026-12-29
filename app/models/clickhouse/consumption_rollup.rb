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
  # totals_by_license returns the total amount consumed for multiple licenses,
  # keyed by license ID and meter ID.
  def self.totals_by_license(account_id:, license_ids:, meter_ids:)
    return {} if
      license_ids.empty? || meter_ids.empty?

    totals = unscoped.where(account_id:, license_id: license_ids, meter_id: meter_ids)
                     .group(:license_id, :meter_id)
                     .sum(:amount)

    totals.transform_values(&:to_i)
  end
end
