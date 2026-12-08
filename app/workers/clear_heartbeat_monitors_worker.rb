# frozen_string_literal: true

class ClearHeartbeatMonitorsWorker < BaseWorker
  BATCH_SIZE = 1_000

  def perform(policy_id)
    machines  = Machine.where(policy_id:)
    processes = MachineProcess.where(machine_id: machines.unordered.select(:id))

    # clear monitors so that kept machines and processes are swept again
    [machines, processes].each do |records|
      monitored    = records.where.not(heartbeat_jid: nil).unordered
      update_count = nil

      # cleared records leave the scope, so we don't need an order or a cursor
      # (ordering by id here makes postgres walk the entire primary key)
      until update_count == 0
        batch = records.klass.where(id: monitored.limit(BATCH_SIZE).select(:id))

        update_count = batch.unordered.update_all(heartbeat_jid: nil)
      end
    end
  end
end
