# frozen_string_literal: true

##
# MeterCounter is the authoritative running total of what a license has consumed
# for an enforced meter, i.e. it's what a meter's limit is checked against.
#
# consumptions are written to clickhouse asynchronously, so its totals always lag
# behind. a counter is allowed to be ahead of clickhouse, e.g. when consumptions
# are still queued, but it should never be behind, since that allows overage.
#
# to keep the two reconcilable, a counter tracks where its total came from:
#
#   consumed = seeded + reserved - released
#
# seeded is usage that wasn't reserved with this counter, e.g. from before the
# meter was enforced. reserved is usage that was, and those consumptions are
# tagged with the counter's ID, so that clickhouse can tell us exactly how much
# of it was recorded. released is reserved usage that never was.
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

  # NB(ezekg) consumptions aren't exported, so an imported counter can't be reconciled
  #           with what was reserved with it, and that usage would be released. we
  #           export everything as seeded instead, and import it with a new ID, so
  #           that any consumptions that are still around aren't counted twice.
  exports -> attrs { attrs.merge(seeded: attrs[:consumed], released: 0, day: nil, day_reserved: 0) }
  imports -> attrs { attrs.merge(id: SecureRandom.uuid) }

  ##
  # reserve! atomically adds the given amounts, keyed by meter ID, to a license's
  # counters. it's all or nothing: when any limit would be exceeded, or when a
  # lock can't be acquired in time, nothing is reserved.
  #
  # returns the IDs of the counters that usage was reserved with, keyed by meter
  # ID, which the reserved consumptions must be tagged with.
  #
  # raises LimitExceededError for the first of the given meters over its limit,
  # and ActiveRecord::LockWaitTimeout on contention.
  def self.reserve!(meters, amounts:, license:, at: Time.current)
    return {} if
      meters.empty?

    counters = try_reserve!(meters, amounts:, license:, at:)
    return counters unless
      counters.nil?

    # NB(ezekg) counters are created on first use, so we only need to seed when
    #           we come up short, which keeps clickhouse out of the hot path.
    seed!(meters, license:)

    # fail closed if a counter was deleted from under us
    counters = try_reserve!(meters, amounts:, license:, at:)
    raise ActiveRecord::LockWaitTimeout, 'meter counter is missing' if
      counters.nil?

    counters
  end

  # seed any missing counters from what has already been recorded
  def self.seed!(meters, license:)
    missing = meters.map(&:id) - where(license_id: license.id, meter_id: meters.map(&:id)).pluck(:meter_id)
    return if
      missing.empty?

    totals = ConsumptionRollup.totals(account_id: license.account_id, license_id: license.id, meter_ids: missing)

    # NB(ezekg) skips counters that a concurrent request has already created
    insert_all(
      missing.map {{ account_id: license.account_id, license_id: license.id, meter_id: it, consumed: totals.fetch(it, 0), seeded: totals.fetch(it, 0) }},
      unique_by: %i[license_id meter_id],
    )
  end

  # returns counter IDs keyed by meter ID, or nil if any counters are missing
  def self.try_reserve!(meters, amounts:, license:, at:)
    date = at.to_date

    transaction do
      with_connection { |conn| conn.execute("SET LOCAL lock_timeout = #{conn.quote(LOCK_TIMEOUT)}") }

      # NB(ezekg) locking in a consistent order prevents deadlocks between batches
      counters = where(license_id: license.id, meter_id: meters.map(&:id)).reorder(:meter_id)
                                                                          .lock
                                                                          .index_by(&:meter_id)
      next unless
        counters.size == meters.size

      meters.each do |meter|
        usage = Meter::Usage.new(meter:, consumed: counters[meter.id].consumed)

        raise LimitExceededError.new(meter) if
          usage.exceeds?(amounts[meter.id])
      end

      counters.each_value do |counter|
        amount = amounts[counter.meter_id]

        # NB(ezekg) what's reserved on a counter's last day is tracked separately, so
        #           that everything before it can be reconciled once it has settled,
        #           even while the counter is still in use.
        day, day_reserved = case
                            when counter.day.nil? || date > counter.day
                              [date, amount]
                            when date == counter.day
                              [date, counter.day_reserved + amount]
                            else
                              [counter.day, counter.day_reserved]
                            end

        counter.update_columns(
          consumed: counter.consumed + amount,
          day:,
          day_reserved:,
          updated_at: at,
        )
      end

      counters.transform_values(&:id)
    end
  end
  private_class_method :try_reserve!

  # everything that has been reserved with this counter
  def reserved = consumed - seeded + released

  # what was reserved before the given date, or nil if that isn't known, i.e. when
  # usage has since been reserved on a later date
  def reserved_before(date)
    case
    when day.nil? || day < date
      reserved
    when day == date
      reserved - day_reserved
    end
  end
end
