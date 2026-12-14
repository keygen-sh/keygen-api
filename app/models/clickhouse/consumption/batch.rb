# frozen_string_literal: true

class Consumption
  ##
  # Batch records a batch of meter consumptions for a license.
  #
  # consumptions are written asynchronously, in bulk, so a meter's limit is checked
  # against an estimate of its usage rather than an exact total. the estimate is
  # the last total read from the rollups, plus everything accepted since, which
  # means a small overage is possible under concurrency.
  class Batch
    attr_reader :account,
                :license,
                :consumptions

    def initialize(license:, consumptions:, account: license.account)
      @account      = account
      @license      = license
      @consumptions = Array.wrap(consumptions).map { it.reverse_merge(amount: 1) }
    end

    def record!
      meters                    = resolve_meters!
      enforced, amounts, usages = check_limits!(meters)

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
        Meter::Usage.increment(
          meter,
          account:,
          license:,
          by: amounts[meter.id],
          expected: usages[meter.id].consumed + amounts[meter.id],
        )
      end

      attributes.map { Consumption.new(it) }
    end

    private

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

    def check_limits!(meters)
      amounts  = consumptions.group_by { it[:meter_id] }.transform_values { it.sum { it[:amount] } }
      enforced = meters.values.select(&:enforced?)
      usages   = Meter::Usage.estimate(enforced, license:, account:)

      enforced.each do |meter|
        next unless
          usages[meter.id].exceeds?(amounts[meter.id])

        index = consumptions.index { it[:meter_id] == meter.id }

        raise LimitExceededError.new("meter '#{meter.id}' limit has been exceeded", index:)
      end

      [enforced, amounts, usages]
    end
  end
end
