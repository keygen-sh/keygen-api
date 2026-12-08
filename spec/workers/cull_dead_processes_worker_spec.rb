# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe CullDeadProcessesWorker do
  let(:worker)  { CullDeadProcessesWorker }
  let(:account) { create(:account) }

  before { Sidekiq::Testing.inline! }
  after  { Sidekiq::Testing.fake! }

  context 'without a monitor' do
    let(:heartbeat_jid) { nil }

    it 'should not cull a process that is alive' do
      process = create(:process, :alive, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machine_processes.count },
      )
    end

    it 'should cull a process that is dead' do
      process = create(:process, :dead, heartbeat_jid:, account:)

      expect { worker.perform_async }.to(
        change { account.machine_processes.count },
      )
    end
  end

  context 'with a monitor' do
    let(:heartbeat_jid) { SecureRandom.hex }

    it 'should not cull a process that is alive' do
      process = create(:process, :alive, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machine_processes.count },
      )
    end

    it 'should not cull a process that is dead' do
      process = create(:process, :dead, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machine_processes.count },
      )
    end
  end

  context 'with a legacy nil cull strategy' do
    let(:policy)  { create(:policy, account:) }
    let(:license) { create(:license, policy:, account:) }
    let(:machine) { create(:machine, license:, account:) }

    before { policy.update_column(:heartbeat_cull_strategy, nil) }

    it 'should cull a process that is dead' do
      process = create(:process, :dead, machine:, account:)

      expect { worker.perform_async }.to(
        change { account.machine_processes.count }.by(-1),
      )
    end
  end

  %w[ALWAYS_REVIVE NO_REVIVE].each do |heartbeat_resurrection_strategy|
    context "when a dead process is kept with #{heartbeat_resurrection_strategy} resurrection strategy" do
      let(:policy)  { create(:policy, heartbeat_resurrection_strategy:, heartbeat_cull_strategy: 'KEEP_DEAD', account:) }
      let(:license) { create(:license, policy:, account:) }
      let(:machine) { create(:machine, license:, account:) }

      it 'should send a death event once' do
        process = create(:process, :dead, machine:, account:)

        expect(BroadcastEventService).to receive(:call) { expect(it).to include(event: 'process.heartbeat.dead') }.exactly(1).time

        3.times { worker.perform_async }
      end

      it 'should not sweep the process again' do
        process = create(:process, :dead, machine:, account:)

        worker.perform_async

        expect { worker.perform_async }.to_not(
          change { process.reload.updated_at },
        )
      end

      it 'should release the monitor' do
        process = create(:process, :dead, machine:, account:)

        worker.perform_async

        expect(process.reload.heartbeat_jid).to be_nil
      end

      it 'should cull the process when the policy changes to deactivate' do
        process = create(:process, :dead, machine:, account:)

        worker.perform_async

        policy.update!(
          heartbeat_resurrection_strategy: 'NO_REVIVE',
          heartbeat_cull_strategy: 'DEACTIVATE_DEAD',
        )

        expect { worker.perform_async }.to(
          change { account.machine_processes.count }.by(-1),
        )
      end
    end
  end

  context 'when policy heartbeat duration changes' do
    let(:policy)  { create(:policy, require_heartbeat: true, heartbeat_duration: 10.minutes, account:) }
    let(:license) { create(:license, policy:, account:) }
    let(:machine) { create(:machine, license:, account:) }

    it 'should cull a process that is dead' do
      process = create(:process, machine:, account:)

      policy.update!(
        heartbeat_duration: 1.hour,
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to_not(
          change { account.machine_processes.count },
        )
      end

      travel_to 61.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machine_processes.count },
        )
      end
    end
  end
end
