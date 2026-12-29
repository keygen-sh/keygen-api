# frozen_string_literal: true

class ReconcileMeterCountersWorker < BaseWorker
  sidekiq_options queue: :cron,
                  cronitor_enabled: true

  def perform
    MeterCounter.unordered.distinct.pluck(:account_id).each do |account_id|
      jitter = rand(0..30.minutes)

      ReconcileMeterCounterWorker.perform_in(jitter, account_id)
    end
  end
end
