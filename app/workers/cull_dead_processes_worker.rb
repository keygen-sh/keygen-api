# frozen_string_literal: true

class CullDeadProcessesWorker < BaseWorker
  sidekiq_options queue: :cron,
                  cronitor_enabled: true

  def perform
    # sweep everything that is dead and unmonitored, except for kept processes that
    # have already had their death event sent, since there's nothing left to do
    # (a null cull strategy is a legacy policy, i.e. it deactivates dead processes)
    processes = MachineProcess.joins(:policy)
                              .where(heartbeat_jid: nil)
                              .where(<<~SQL.squish)
                                machine_processes.last_death_event_sent_at IS NULL OR
                                policies.heartbeat_cull_strategy IS DISTINCT FROM 'KEEP_DEAD'
                              SQL
                              .dead

    processes.unordered.find_each do |process|
      jid = SecureRandom.hex(12) # precalc jid so we can set it on process beforehand
      job = ProcessHeartbeatWorker.set(jid:)

      Keygen.logger.info {
        "[process.heartbeat.cull] account_id=#{process.account.id} process_id=#{process.id}" \
          " process_status=#{process.status} process_interval=#{process.interval}" \
          " process_jid=#{jid} process_jid_was=#{process.heartbeat_jid}"
      }

      unless process.update(heartbeat_jid: jid)
        Keygen.logger.warn { "[process.heartbeat.cull] failed to attach: process_id=#{process.id} jid=#{jid}" }
      end

      unless job.perform_async(process.id)
        Keygen.logger.warn { "[process.heartbeat.cull] failed to queue: process_id=#{process.id} jid=#{jid}" }
      end
    end
  end
end
