# frozen_string_literal: true

##
# ReconcileMeterCounterWorker compares an account's meter counters to what has been
# recorded in clickhouse, optionally for a single meter.
#
# consumptions are tagged with the counter their usage was reserved with, so each
# part of a counter is reconciled on its own:
#
# - seeded: usage that wasn't reserved with the counter. it's raised when more was
#   recorded than the counter was seeded with, e.g. because consumptions were still
#   queued at the time, since a counter that is behind allows overage.
#
# - reserved: usage that was. what's recorded can lag behind, so only usage from
#   before today is compared, after giving it time to settle. reserved usage that
#   was never recorded, e.g. because we failed to queue it, is released, and it's
#   restored if it's recorded after all.
#
# a counter is never raised because more was recorded than was reserved with it,
# since that can only mean it was recorded more than once. we warn instead.
class ReconcileMeterCounterWorker < BaseWorker
  BATCH_SIZE     = 1_000
  SETTLE_AFTER   = 1.hour
  MAX_LOGGED_IDS = 25

  sidekiq_options queue: :cron

  def perform(account_id, meter_id = nil)
    counters = MeterCounter.where(account_id:, **{ meter_id: }.compact)
    now      = Time.current
    today    = now.to_date
    settled  = now >= now.beginning_of_day + SETTLE_AFTER

    raised   = {}
    released = {}
    restored = {}
    surplus  = {}

    counters.unordered.in_batches(of: BATCH_SIZE) do |batch|
      records = batch.to_a
      totals  = ConsumptionRollup.totals_by_counter(
        account_id:,
        license_ids: records.map(&:license_id).uniq,
        meter_ids: records.map(&:meter_id).uniq,
        since: today,
      )

      # everything recorded per license and meter, regardless of counter
      sums = Hash.new(0)

      totals.each do |(license_id, meter_id, _), (total, _)|
        sums[[license_id, meter_id]] += total
      end

      records.each do |counter|
        total, recent = totals.fetch([counter.license_id, counter.meter_id, counter.id], [0, 0])

        seed     = [sums[[counter.license_id, counter.meter_id]] - total - counter.seeded, 0].max
        release  = 0
        reserved = (counter.reserved_before(today) if settled)

        unless reserved.nil?
          missing = reserved - (total - recent)
          release = [missing, 0].max - counter.released

          surplus[counter.id] = -missing if missing.negative?
        end

        next if
          seed.zero? && release.zero?

        # NB(ezekg) the update is relative, so that usage reserved since we read the
        #           counter isn't lost, and it's conditional, so that it isn't
        #           applied twice if the counter is reconciled concurrently.
        count = MeterCounter.where(id: counter.id, seeded: counter.seeded, released: counter.released).update_all([
          'seeded = seeded + :seed, released = released + :release, consumed = consumed + :change',
          { seed:, release:, change: seed - release },
        ])
        next if
          count.zero?

        raised[counter.id]   = seed if seed.positive?
        released[counter.id] = release if release.positive?
        restored[counter.id] = -release if release.negative?
      end
    end

    warn_about('Raised counters', raised, account_id:)
    warn_about('Released usage that was never recorded', released, account_id:)
    warn_about('Restored usage that was recorded late', restored, account_id:)
    warn_about('Recorded more than was reserved', surplus, account_id:)
  end

  private

  # amounts are keyed by counter ID
  def warn_about(message, amounts, account_id:)
    return if
      amounts.empty?

    ids = amounts.keys.first(MAX_LOGGED_IDS)

    Keygen.logger.warn { "[workers.reconcile-meter-counter] #{message}: account_id=#{account_id} count=#{amounts.size} amount=#{amounts.values.sum} counter_ids=#{ids.join(',')}" }
  end
end
