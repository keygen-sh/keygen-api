# frozen_string_literal: true

class ConsumptionWorker < BaseWorker
  include PerformBulk::Job

  sidekiq_options queue: :meters

  def perform(*consumptions_attributes)
    # NB(ezekg) the token is derived from the batch itself, so clickhouse will drop
    #           a batch it has already seen, e.g. on retry, rather than double
    #           count it. the second setting is required, otherwise a batch that
    #           was deduplicated is still summed into our rollups by the
    #           materialized view.
    ids      = consumptions_attributes.map { it['id'] }
    settings = {
      insert_deduplication_token: "consumptions:#{Digest::SHA256.hexdigest(ids.join)}",
      deduplicate_blocks_in_dependent_materialized_views: 1,
    }

    Consumption.with_connection do |conn|
      conn.with_settings(**settings) do
        Consumption.insert_all!(consumptions_attributes)
      end
    end
  end
end
