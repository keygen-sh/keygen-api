# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe CullDeadMachinesWorker do
  let(:worker)  { CullDeadMachinesWorker }
  let(:account) { create(:account) }

  before { Sidekiq::Testing.inline! }
  after  { Sidekiq::Testing.fake! }

  context 'without a monitor' do
    let(:heartbeat_jid) { nil }

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should cull a machine that is dead' do
      machine = create(:machine, :dead, heartbeat_jid:, account:)

      expect { worker.perform_async }.to(
        change { account.machines.count },
      )
    end
  end

  context 'with a monitor' do
    let(:heartbeat_jid) { SecureRandom.hex }

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is dead' do
      machine = create(:machine, :dead, heartbeat_jid:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end
  end

  context 'with 1_MINUTE_REVIVE resurrection strategy' do
    let(:policy)  { create(:policy, heartbeat_resurrection_strategy: '1_MINUTE_REVIVE', heartbeat_cull_strategy: 'DEACTIVATE_DEAD', account:) }
    let(:license) { create(:license, policy:, account:) }

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is dead but not past resurrection period' do
      machine = create(:machine, :dead, last_heartbeat_at: 1.second.ago, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should cull a machine that is dead and past resurrection period' do
      machine = create(:machine, :dead, last_heartbeat_at: 12.minutes.ago, license:, account:)

      expect { worker.perform_async }.to(
        change { account.machines.count },
      )
    end
  end

  context 'with ALWAYS_REVIVE resurrection strategy' do
    let(:policy)  { create(:policy, heartbeat_resurrection_strategy: 'ALWAYS_REVIVE', heartbeat_cull_strategy: 'KEEP_DEAD', account:) }
    let(:license) { create(:license, policy:, account:) }

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is dead' do
      machine = create(:machine, :dead, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end
  end

  context 'with KEEP_DEAD cull strategy' do
    let(:policy)  { create(:policy, heartbeat_resurrection_strategy: 'NO_REVIVE', heartbeat_cull_strategy: 'KEEP_DEAD', account:) }
    let(:license) { create(:license, policy:, account:) }

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end

    it 'should not cull a machine that is dead' do
      machine = create(:machine, :dead, license:, account:)

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )
    end
  end

  context 'with a legacy nil cull strategy' do
    let(:policy)  { create(:policy, account:) }
    let(:license) { create(:license, policy:, account:) }

    before { policy.update_column(:heartbeat_cull_strategy, nil) }

    it 'should cull a machine that is dead' do
      machine = create(:machine, :dead, license:, account:)

      expect { worker.perform_async }.to(
        change { account.machines.count }.by(-1),
      )
    end
  end

  %w[ALWAYS_REVIVE NO_REVIVE].each do |heartbeat_resurrection_strategy|
    context "when a dead machine is kept with #{heartbeat_resurrection_strategy} resurrection strategy" do
      let(:policy)  { create(:policy, heartbeat_resurrection_strategy:, heartbeat_cull_strategy: 'KEEP_DEAD', account:) }
      let(:license) { create(:license, policy:, account:) }

      it 'should send a death event once' do
        machine = create(:machine, :dead, license:, account:)

        expect(BroadcastEventService).to receive(:call) { expect(it).to include(event: 'machine.heartbeat.dead') }.exactly(1).time

        3.times { worker.perform_async }
      end

      it 'should not sweep the machine again' do
        machine = create(:machine, :dead, license:, account:)

        worker.perform_async

        expect { worker.perform_async }.to_not(
          change { machine.reload.updated_at },
        )
      end

      it 'should release the monitor' do
        machine = create(:machine, :dead, license:, account:)

        worker.perform_async

        expect(machine.reload.heartbeat_jid).to be_nil
      end

      it 'should cull the machine when the policy changes to deactivate' do
        machine = create(:machine, :dead, license:, account:)

        worker.perform_async

        policy.update!(
          heartbeat_resurrection_strategy: 'NO_REVIVE',
          heartbeat_cull_strategy: 'DEACTIVATE_DEAD',
        )

        expect { worker.perform_async }.to(
          change { account.machines.count }.by(-1),
        )
      end
    end
  end

  context 'when policy heartbeat duration changes' do
    let(:policy)  { create(:policy, require_heartbeat: true, heartbeat_duration: 10.minutes, account:) }
    let(:license) { create(:license, policy:, account:) }

    it 'should cull a machine that is idle' do
      machine = create(:machine, :idle, license:, account:)

      policy.update!(
        heartbeat_duration: 1.hour,
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to_not(
          change { account.machines.count },
        )
      end

      travel_to 61.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machines.count },
        )
      end
    end

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, license:, account:)

      policy.update!(
        heartbeat_duration: 1.hour,
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to_not(
          change { account.machines.count },
        )
      end

      travel_to 61.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machines.count },
        )
      end
    end

    it 'should cull a machine that is dead' do
      machine = create(:machine, license:, account:)

      policy.update!(
        heartbeat_duration: 1.hour,
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to_not(
          change { account.machines.count },
        )
      end

      travel_to 61.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machines.count },
        )
      end
    end
  end

  context 'when policy heartbeat requirement changes' do
    let(:policy)  { create(:policy, require_heartbeat: false, heartbeat_duration: nil, account:) }
    let(:license) { create(:license, policy:, account:) }

    it 'should not cull a machine that is idle' do
      machine = create(:machine, :idle, license:, account:)

      policy.update!(
        heartbeat_duration: 10.minutes,
        require_heartbeat: true,
      )

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machines.count },
        )
      end
    end

    it 'should not cull a machine that is alive' do
      machine = create(:machine, :alive, license:, account:)

      policy.update!(
        heartbeat_duration: 10.minutes,
        require_heartbeat: true,
      )

      expect { worker.perform_async }.to_not(
        change { account.machines.count },
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to(
          change { account.machines.count },
        )
      end
    end

    it 'should cull a machine that is dead' do
      machine = create(:machine, :dead, license:, account:)

      policy.update!(
        heartbeat_duration: 10.minutes,
        require_heartbeat: true,
      )

      expect { worker.perform_async }.to(
        change { account.machines.count },
      )

      travel_to 11.minutes.from_now do
        expect { worker.perform_async }.to_not(
          change { account.machines.count },
        )
      end
    end
  end
end
