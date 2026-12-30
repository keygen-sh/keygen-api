# frozen_string_literal: true

class Consumption
  ##
  # Batch records a batch of meter consumptions for a license.
  #
  # consumptions are written to clickhouse asynchronously, in bulk, so for meters
  # with an enforced limit, usage is first reserved on a counter in our primary
  # database. this serializes consumption per-license, per-meter, so that a limit
  # can't be exceeded, even under concurrency.
  class Batch
    attr_reader :account,
                :license,
                :consumptions

    def initialize(license:, consumptions:, account: license.account)
      @account      = account
      @license      = license
      @consumptions = Array.wrap(consumptions).map do
        it.reverse_merge(amount: 1).merge(meter_id: normalize_id(it[:meter_id]))
      end
    end

    def record!
      # NB(ezekg) usage is reserved and recorded at the same time, since counters
      #           are reconciled by the date their usage was reserved on
      now      = Time.current
      meters   = resolve_meters!
      counters = reserve_usage!(meters, at: now)

      attributes = consumptions.map do |consumption|
        meter = meters[consumption[:meter_id]]

        {
          'id' => SecureRandom.uuid_v7,
          'account_id' => account.id,
          'environment_id' => license.environment_id,
          'license_id' => license.id,
          'entitlement_id' => meter.entitlement_id,
          'meter_id' => meter.id,
          'counter_id' => counters[meter.id],
          'amount' => consumption[:amount],
          'created_date' => now.to_date.iso8601,
          'created_at' => now.iso8601(3),
          'ttl' => account.consumption_retention_duration&.to_i,
        }
      end

      # NB(ezekg) we intentionally queue after usage has been reserved, and we don't
      #           release the reservation on failure, since we can't know if these
      #           were queued or not, e.g. on timeout. counters may be ahead of
      #           clickhouse, but should never be behind. usage that is never
      #           recorded is released when its counter is reconciled.
      ConsumptionWorker.perform_bulk(attributes.zip)

      attributes.map { Consumption.new(it) }
    end

    private

    # NB(ezekg) meters are matched by ID in ruby, which unlike postgres, is sensitive
    #           to the case and format of a UUID
    def normalize_id(id) = Meter.type_for_attribute(:id).cast(id) || id

    def resolve_meters!
      meter_ids = consumptions.pluck(:meter_id).uniq
      meters    = license.meters.where(id: meter_ids).index_by(&:id)

      consumptions.each_with_index do |consumption, index|
        next if
          meters.key?(consumption[:meter_id])

        raise MeterNotFoundError.new("meter '#{consumption[:meter_id]}' is not attached to the license", index:)
      end

      meters
    end

    # returns the IDs of the counters usage was reserved with, keyed by meter ID
    def reserve_usage!(meters, at:)
      amounts  = consumptions.group_by { it[:meter_id] }.transform_values { it.sum { it[:amount] } }
      enforced = meters.values_at(*amounts.keys).select(&:enforced?)

      MeterCounter.reserve!(enforced, amounts:, license:, at:)
    rescue MeterCounter::LimitExceededError => e
      index = consumptions.index { it[:meter_id] == e.meter.id }

      raise LimitExceededError.new(e.message, index:)
    rescue ActiveRecord::LockWaitTimeout
      raise ContentionError, 'meter is being consumed by too many concurrent requests (retry, or consume in bulk)'
    end
  end
end
