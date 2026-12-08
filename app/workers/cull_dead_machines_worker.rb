# frozen_string_literal: true

class CullDeadMachinesWorker < BaseWorker
  sidekiq_options queue: :cron,
                  cronitor_enabled: true

  def perform
    # sweep everything that is dead and unmonitored, except for kept machines that
    # have already had their death event sent, since there's nothing left to do
    # (a null cull strategy is a legacy policy, i.e. it deactivates dead machines)
    machines = Machine.joins(:policy)
                      .where(heartbeat_jid: nil)
                      .where(<<~SQL.squish)
                        machines.last_death_event_sent_at IS NULL OR
                        policies.heartbeat_cull_strategy IS DISTINCT FROM 'KEEP_DEAD'
                      SQL
                      .dead

    machines.unordered.find_each do |machine|
      jid = SecureRandom.hex(12) # precalc jid so we can set it on machine beforehand
      job = MachineHeartbeatWorker.set(jid:)

      Keygen.logger.info {
        "[machine.heartbeat.cull] account_id=#{machine.account_id} machine_id=#{machine.id}" \
          " machine_status=#{machine.heartbeat_status} machine_interval=#{machine.heartbeat_duration}" \
          " machine_jid=#{jid} machine_jid_was=#{machine.heartbeat_jid}"
      }

      unless machine.update(heartbeat_jid: jid)
        Keygen.logger.warn { "[machine.heartbeat.cull] failed to attach: machine_id=#{machine.id} jid=#{jid}" }
      end

      unless job.perform_async(machine.id)
        Keygen.logger.warn { "[machine.heartbeat.cull] failed to queue: machine_id=#{machine.id} jid=#{jid}" }
      end
    end
  end
end
