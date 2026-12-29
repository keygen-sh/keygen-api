# frozen_string_literal: true

##
# MeterCounter is the authoritative running total of what a license has consumed
# for an enforced meter, i.e. it's what a meter's limit is checked against.
#
# consumptions are written to clickhouse asynchronously, so its totals always lag
# behind. a counter is allowed to be ahead of clickhouse, e.g. when consumptions
# are still queued, but it should never be behind, since that allows overage.
class MeterCounter < ApplicationRecord
  # max time to wait on another request that is consuming the same meter for the
  # same license. it's intentionally short so that contention is surfaced to the
  # client, which should consume in bulk, rather than tying up our connections.
  LOCK_TIMEOUT = ENV.fetch('KEYGEN_METER_LOCK_TIMEOUT') { '50ms' }

  class LimitExceededError < StandardError
    attr_reader :meter

    def initialize(meter)
      @meter = meter

      super("meter '#{meter.id}' limit has been exceeded")
    end
  end

  include Keygen::EE::ProtectedClass[entitlements: %i[meters]]
  include Keygen::PortableClass
  include Accountable

  belongs_to :license
  belongs_to :meter

  has_account default: -> { license&.account_id }

  ##
  # reserve! atomically adds the given amounts, keyed by meter ID, to a license's
  # counters. it's all or nothing: when any limit would be exceeded, or when a
  # lock can't be acquired in time, nothing is reserved.
  #
  # raises LimitExceededError for the first of the given meters over its limit,
  # and ActiveRecord::LockWaitTimeout on contention.
  def self.reserve!(meters, amounts:, license:)
    return if
      meters.empty?

    return if
      try_reserve!(meters, amounts:, license:)

    # NB(ezekg) counters are created on first use, so we only need to seed when
    #           we come up short, which keeps clickhouse out of the hot path.
    seed!(meters, license:)

    # fail closed if a counter was deleted from under us
    raise ActiveRecord::LockWaitTimeout, 'meter counter is missing' unless
      try_reserve!(meters, amounts:, license:)
  end

  # seed any missing counters from what has already been recorded
  def self.seed!(meters, license:)
    missing = meters.map(&:id) - where(license_id: license.id, meter_id: meters.map(&:id)).pluck(:meter_id)
    return if
      missing.empty?

    totals = ConsumptionRollup.totals(account_id: license.account_id, license_id: license.id, meter_ids: missing)

    # NB(ezekg) skips counters that a concurrent request has already created
    insert_all(
      missing.map {{ account_id: license.account_id, license_id: license.id, meter_id: it, consumed: totals.fetch(it, 0) }},
      unique_by: %i[license_id meter_id],
    )
  end

  # returns false if any counters are missing
  def self.try_reserve!(meters, amounts:, license:)
    transaction do
      with_connection { |conn| conn.execute("SET LOCAL lock_timeout = #{conn.quote(LOCK_TIMEOUT)}") }

      # NB(ezekg) locking in a consistent order prevents deadlocks between batches
      counters = where(license_id: license.id, meter_id: meters.map(&:id)).reorder(:meter_id)
                                                                          .lock
                                                                          .index_by(&:meter_id)
      next false unless
        counters.size == meters.size

      meters.each do |meter|
        usage = Meter::Usage.new(meter:, consumed: counters[meter.id].consumed)

        raise LimitExceededError.new(meter) if
          usage.exceeds?(amounts[meter.id])
      end

      counters.each_value do |counter|
        counter.update_columns(
          consumed: counter.consumed + amounts[counter.meter_id],
          updated_at: Time.current,
        )
      end

      true
    end
  end
  private_class_method :try_reserve!
end
