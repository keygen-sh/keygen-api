# frozen_string_literal: true

##
# LicenseConsumptionService records a batch of meter consumptions for a license.
#
# consumptions are written asynchronously, in bulk, so a meter's limit is checked
# against an estimate of its usage rather than an exact total. the estimate is
# the last total read from the rollups, plus everything accepted since, which
# means a small overage is possible under concurrency.
class LicenseConsumptionService < BaseService
  USAGE_CACHE_TTL = 1.minute

  class Error < StandardError
    attr_reader :index

    def initialize(message, index:)
      @index = index

      super(message)
    end
  end

  class MeterNotFoundError < Error; end
  class LimitExceededError < Error; end

  def initialize(account:, license:, consumptions:)
    @account      = account
    @license      = license
    @consumptions = consumptions
  end

  def call
    meter_ids = consumptions.pluck(:meter_id).uniq
    meters    = license.meters.where(id: meter_ids).index_by(&:id)

    consumptions.each_with_index do |consumption, index|
      next if
        meters.key?(consumption[:meter_id])

      raise MeterNotFoundError.new("meter '#{consumption[:meter_id]}' is not attached to the license", index:)
    end

    amounts  = consumptions.group_by { it[:meter_id] }.transform_values { it.sum { it[:amount] } }
    enforced = meters.values.select(&:enforced?)
    usages   = usages_for(enforced)

    enforced.each do |meter|
      next unless
        usages[meter.id] + amounts[meter.id] > meter.limit

      index = consumptions.index { it[:meter_id] == meter.id }

      raise LimitExceededError.new("meter '#{meter.id}' limit has been exceeded", index:)
    end

    now        = Time.current
    attributes = consumptions.map do |consumption|
      meter = meters[consumption[:meter_id]]

      {
        'id' => SecureRandom.uuid_v7,
        'account_id' => account.id,
        'environment_id' => license.environment_id,
        'license_id' => license.id,
        'entitlement_id' => meter.entitlement_id,
        'meter_id' => meter.id,
        'amount' => consumption[:amount],
        'created_date' => now.to_date.iso8601,
        'created_at' => now.iso8601(3),
        'ttl' => account.consumption_retention_duration&.to_i,
      }
    end

    ConsumptionWorker.perform_bulk(attributes.zip)

    enforced.each do |meter|
      record_usage(meter, amount: amounts[meter.id], expected: usages[meter.id] + amounts[meter.id])
    end

    attributes.map { Consumption.new(it) }
  end

  private

  attr_reader :account,
              :license,
              :consumptions

  def usage_cache_key(meter) = "meters:usage:#{license.id}:#{meter.id}"

  # usage estimates for the given meters, keyed by meter ID
  def usages_for(meters)
    return {} if
      meters.empty?

    cached = Rails.cache.read_multi(*meters.map { usage_cache_key(it) }, raw: true)
    usages = meters.each_with_object({}) do |meter, hash|
      usage = cached[usage_cache_key(meter)]
      next if
        usage.nil?

      hash[meter.id] = usage.to_i
    end

    missing = meters.reject { usages.key?(it.id) }
    return usages if
      missing.empty?

    totals = ConsumptionRollup.totals(account_id: account.id, license_id: license.id, meter_ids: missing.map(&:id))

    missing.each do |meter|
      usages[meter.id] = total = totals.fetch(meter.id, 0)

      # NB(ezekg) never overwrite a fresher estimate from a concurrent request
      Rails.cache.write(usage_cache_key(meter), total, raw: true, unless_exist: true, expires_in: USAGE_CACHE_TTL)
    end

    usages
  end

  def record_usage(meter, amount:, expected:)
    key   = usage_cache_key(meter)
    usage = Rails.cache.increment(key, amount, expires_in: USAGE_CACHE_TTL)

    # NB(ezekg) concurrent requests only ever push the estimate higher, so a lower
    #           value means it expired before we incremented it and no longer
    #           includes past usage. drop it so that the next request reloads it.
    Rails.cache.delete(key) if
      usage.nil? || usage < expected
  end
end
