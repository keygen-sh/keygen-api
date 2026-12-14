# frozen_string_literal: true

class Meter
  ##
  # Usage represents a license's consumed total for a meter, in terms of the
  # meter's strategy, and manages loading rollup totals and caching usage
  # estimates for limit enforcement.
  class Usage
    CACHE_TTL = 1.minute

    attr_reader :meter,
                :consumed

    def initialize(meter:, consumed: 0)
      @meter    = meter
      @consumed = consumed
    end

    def remaining        = (meter.limit - consumed if meter.limited?)
    def count            = meter.decrement? ? remaining : consumed
    def exceeds?(amount) = meter.enforced? && consumed + amount > meter.limit

    def ==(other)
      other.is_a?(self.class) && other.meter == meter && other.consumed == consumed
    end
    alias eql? ==

    def hash = [meter, consumed].hash

    # attach exact rollup usage to one or more meters for a license, in a single query
    def self.attach(meters, license:, account: nil)
      records   = meters.is_a?(Meter) ? [meters] : meters
      meter_ids = records.map(&:id)
      return meters if
        meter_ids.empty?

      totals = ConsumptionRollup.totals(account_id: account&.id || license.account_id, license_id: license.id, meter_ids:)

      records.each do |meter|
        meter.usage = new(meter:, consumed: totals.fetch(meter.id, 0))
      end

      meters
    end

    # cached usage estimates for the given meters, keyed by meter ID
    def self.estimate(meters, license:, account: nil)
      return {} if
        meters.empty?

      account_id = account&.id || license.account_id
      cached     = Rails.cache.read_multi(*meters.map { cache_key(license, it, account_id:) }, raw: true)
      usages     = meters.each_with_object({}) do |meter, hash|
        consumed = cached[cache_key(license, meter, account_id:)]
        next if
          consumed.nil?

        hash[meter.id] = new(meter:, consumed: consumed.to_i)
      end

      missing = meters.reject { usages.key?(it.id) }
      return usages if
        missing.empty?

      totals = ConsumptionRollup.totals(account_id:, license_id: license.id, meter_ids: missing.map(&:id))

      missing.each do |meter|
        consumed         = totals.fetch(meter.id, 0)
        usages[meter.id] = new(meter:, consumed:)

        # NB(ezekg) never overwrite a fresher estimate from a concurrent request
        Rails.cache.write(cache_key(license, meter, account_id:), consumed, raw: true, unless_exist: true, expires_in: CACHE_TTL)
      end

      usages
    end

    # advance the cached usage estimate after consumptions have been accepted
    def self.increment(meter, by:, expected:, license:, account: nil)
      key   = cache_key(license, meter, account_id: account&.id || license.account_id)
      usage = Rails.cache.increment(key, by, expires_in: CACHE_TTL)

      # NB(ezekg) concurrent requests only ever push the estimate higher, so a lower
      #           value means it expired before we incremented it and no longer
      #           includes past usage. drop it so that the next request reloads it.
      Rails.cache.delete(key) if
        usage.nil? || usage < expected
    end

    def self.cache_key(license, meter, account_id: license.account_id) = "meters:usage:#{account_id}:#{license.id}:#{meter.id}"
  end
end
