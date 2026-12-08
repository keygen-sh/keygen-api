# frozen_string_literal: true

class ReleaseHeartbeatMonitorsWorker < BaseWorker
  BATCH_SIZE = 1_000

  def perform(policy_id)
    machines  = Machine.where(policy_id:)
    processes = MachineProcess.where(machine_id: machines.unordered.select(:id))

    # release monitors so that kept machines and processes are swept again
    [machines, processes].each do |records|
      records.where.not(heartbeat_jid: nil).unordered.in_batches(of: BATCH_SIZE) do |batch|
        batch.update_all(heartbeat_jid: nil)
      end
    end
  end
end
