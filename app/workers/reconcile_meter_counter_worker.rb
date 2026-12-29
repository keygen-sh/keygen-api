# frozen_string_literal: true

##
# ReconcileMeterCounterWorker compares an account's meter counters to what has been
# recorded in clickhouse, optionally for a single meter.
#
# a counter that is behind allows overage, so it's caught up. a counter that is
# ahead is never lowered, because the difference may still be queued. instead,
# we warn if it's still ahead after it hasn't been used for awhile, since that
# likely means consumptions were lost.
class ReconcileMeterCounterWorker < BaseWorker
  BATCH_SIZE     = 1_000
  SETTLE_AFTER   = 1.hour
  MAX_LOGGED_IDS = 25

  sidekiq_options queue: :cron

  def perform(account_id, meter_id = nil)
    counters = MeterCounter.where(account_id:, **{ meter_id: }.compact)
    raised   = {}
    ahead    = {}

    counters.unordered.in_batches(of: BATCH_SIZE) do |batch|
      # NB(ezekg) order matters here: counters must be read before totals, otherwise
      #           a counter could look like it's ahead when it's not.
      records = batch.to_a
      totals  = ConsumptionRollup.totals_by_license(
        account_id:,
        license_ids: records.map(&:license_id).uniq,
        meter_ids: records.map(&:meter_id).uniq,
      )

      records.each do |counter|
        total = totals.fetch([counter.license_id, counter.meter_id], 0)

        case
        when total > counter.consumed
          # the counter may have moved since we read it, so only ever raise it
          count = MeterCounter.where(id: counter.id, consumed: ...total).update_all(consumed: total)

          raised[counter.id] = total - counter.consumed if count.positive?
        when total < counter.consumed && counter.updated_at < SETTLE_AFTER.ago
          ahead[counter.id] = counter.consumed - total
        end
      end
    end

    warn_about('Raised counters', raised, account_id:)
    warn_about('Counters are ahead', ahead, account_id:)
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
