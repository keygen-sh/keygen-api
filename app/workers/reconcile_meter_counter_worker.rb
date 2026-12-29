# frozen_string_literal: true

##
# ReconcileMeterCounterWorker compares an account's meter counters to what has been
# recorded in clickhouse.
#
# a counter that is behind allows overage, so it's caught up. a counter that is
# ahead is never lowered, because the difference may still be queued. instead,
# we warn if it's still ahead after it hasn't been used for awhile, since that
# likely means consumptions were lost.
class ReconcileMeterCounterWorker < BaseWorker
  BATCH_SIZE   = 1_000
  SETTLE_AFTER = 1.hour

  sidekiq_options queue: :cron

  def perform(account_id)
    behind = ahead = missing = 0

    MeterCounter.where(account_id:).unordered.in_batches(of: BATCH_SIZE) do |batch|
      # NB(ezekg) order matters here: counters must be read before totals, otherwise
      #           a counter could look like it's ahead when it's not.
      counters = batch.to_a
      totals   = ConsumptionRollup.totals_by_license(
        account_id:,
        license_ids: counters.map(&:license_id).uniq,
        meter_ids: counters.map(&:meter_id).uniq,
      )

      counters.each do |counter|
        total = totals.fetch([counter.license_id, counter.meter_id], 0)

        case
        when total > counter.consumed
          # the counter may have moved since we read it, so only ever raise it
          behind += MeterCounter.where(id: counter.id, consumed: ...total).update_all(consumed: total)
        when total < counter.consumed && counter.updated_at < SETTLE_AFTER.ago
          ahead   += 1
          missing += counter.consumed - total
        end
      end
    end

    Keygen.logger.warn { "[workers.reconcile-meter-counter] Raised counters: account_id=#{account_id} count=#{behind}" } if
      behind.positive?

    Keygen.logger.warn { "[workers.reconcile-meter-counter] Counters are ahead: account_id=#{account_id} count=#{ahead} amount=#{missing}" } if
      ahead.positive?
  end
end
