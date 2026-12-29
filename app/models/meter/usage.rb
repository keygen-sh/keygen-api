# frozen_string_literal: true

class Meter
  ##
  # Usage represents a license's consumed total for a meter, in terms of the
  # meter's strategy, and manages loading totals.
  class Usage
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

    # preload usage for one or more of a license's meters. enforced meters use their
    # counter, since that's what the limit is checked against. everything else, i.e.
    # unenforced meters and meters without a counter yet, uses the rollup total.
    def self.preload(meters, license:)
      records = meters.is_a?(Meter) ? [meters] : meters.to_a
      return meters if
        records.empty?

      enforced = records.select(&:enforced?)
      totals   = if enforced.any?
                   MeterCounter.where(license_id: license.id, meter_id: enforced.map(&:id)).pluck(:meter_id, :consumed).to_h
                 else
                   {}
                 end

      missing = records.map(&:id) - totals.keys
      totals.merge!(
        ConsumptionRollup.totals(account_id: license.account_id, license_id: license.id, meter_ids: missing),
      )

      records.each do |meter|
        meter.usage = new(meter:, consumed: totals.fetch(meter.id, 0))
      end

      meters
    end
  end
end
