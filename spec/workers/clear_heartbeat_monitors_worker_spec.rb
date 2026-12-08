# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ClearHeartbeatMonitorsWorker do
  let(:worker)  { ClearHeartbeatMonitorsWorker }
  let(:account) { create(:account) }
  let(:policy)  { create(:policy, heartbeat_cull_strategy: 'KEEP_DEAD', account:) }
  let(:license) { create(:license, policy:, account:) }

  it 'should clear monitors for the policy' do
    machine = create(:machine, :dead, heartbeat_jid: SecureRandom.hex, license:, account:)
    process = create(:process, :dead, heartbeat_jid: SecureRandom.hex, machine:, account:)

    worker.new.perform(policy.id)

    expect(machine.reload.heartbeat_jid).to be_nil
    expect(process.reload.heartbeat_jid).to be_nil
  end

  it 'should clear monitors in batches' do
    stub_const('ClearHeartbeatMonitorsWorker::BATCH_SIZE', 2)

    machines = create_list(:machine, 5, :dead, heartbeat_jid: SecureRandom.hex, license:, account:)

    worker.new.perform(policy.id)

    expect(machines.map { it.reload.heartbeat_jid }).to all be_nil
  end

  it 'should not clear monitors for other policies' do
    machine = create(:machine, :dead, heartbeat_jid: SecureRandom.hex, account:)
    process = create(:process, :dead, heartbeat_jid: SecureRandom.hex, machine:, account:)

    worker.new.perform(policy.id)

    expect(machine.reload.heartbeat_jid).to_not be_nil
    expect(process.reload.heartbeat_jid).to_not be_nil
  end

  it 'should be queued when cull strategy changes to deactivate' do
    expect { policy.update!(heartbeat_cull_strategy: 'DEACTIVATE_DEAD') }.to(
      change { worker.jobs.size }.by(1),
    )
  end

  it 'should not be queued when cull strategy does not change' do
    expect { policy.update!(name: 'Changed') }.to_not(
      change { worker.jobs.size },
    )
  end
end
