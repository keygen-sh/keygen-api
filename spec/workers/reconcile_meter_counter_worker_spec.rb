# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ReconcileMeterCounterWorker, :only_clickhouse do
  let(:account) { create(:account) }
  let(:license) { create(:license, account:) }
  let(:meter)   { create(:meter, :limited, account:) }

  it 'should raise a counter that is behind' do
    counter = create(:meter_counter, account:, license:, meter:, consumed: 3)

    create(:consumption, account:, license:, meter:, amount: 5)

    expect(Keygen.logger).to receive(:warn).once { |&message|
      expect(message.call).to include "count=1 amount=2 counter_ids=#{counter.id}"
    }
    expect { described_class.new.perform(account.id) }.to change { counter.reload.consumed }.from(3).to(5)
  end

  it 'should not lower a counter that is ahead' do
    counter = create(:meter_counter, account:, license:, meter:, consumed: 8)

    create(:consumption, account:, license:, meter:, amount: 5)

    expect(Keygen.logger).to_not receive(:warn)
    expect { described_class.new.perform(account.id) }.to_not change { counter.reload.consumed }
  end

  it 'should warn when a settled counter is ahead' do
    counter = create(:meter_counter, account:, license:, meter:, consumed: 8, updated_at: 2.hours.ago)

    create(:consumption, account:, license:, meter:, amount: 5)

    expect(Keygen.logger).to receive(:warn).once { |&message|
      expect(message.call).to include "count=1 amount=3 counter_ids=#{counter.id}"
    }
    expect { described_class.new.perform(account.id) }.to_not change { counter.reload.consumed }
  end

  it 'should not mix up licenses' do
    other     = create(:license, account:)
    counter_a = create(:meter_counter, account:, license:, meter:, consumed: 1)
    counter_b = create(:meter_counter, account:, license: other, meter:, consumed: 1)

    create(:consumption, account:, license: other, meter:, amount: 4)

    described_class.new.perform(account.id)

    expect(counter_a.reload.consumed).to eq 1
    expect(counter_b.reload.consumed).to eq 4
  end

  it 'should only reconcile the given meter' do
    other     = create(:meter, :limited, account:)
    counter_a = create(:meter_counter, account:, license:, meter:, consumed: 1)
    counter_b = create(:meter_counter, account:, license:, meter: other, consumed: 1)

    create(:consumption, account:, license:, meter:, amount: 4)
    create(:consumption, account:, license:, meter: other, amount: 4)

    described_class.new.perform(account.id, meter.id)

    expect(counter_a.reload.consumed).to eq 4
    expect(counter_b.reload.consumed).to eq 1
  end

  it 'should catch up a counter that was seeded while consumptions were queued' do
    create(:license_entitlement, account:, license:, entitlement: meter.entitlement)
    meter.update!(overage_strategy: 'ALWAYS_ALLOW_OVERAGE')

    license.consume!({ meter_id: meter.id, amount: 10 }) # queued
    meter.update!(overage_strategy: 'NO_OVERAGE')
    license.consume!({ meter_id: meter.id, amount: 5 })

    expect(MeterCounter.sole.consumed).to eq 5

    ConsumptionWorker.drain
    described_class.drain

    expect(MeterCounter.sole.consumed).to eq 15
  end

  it 'should not reconcile other accounts' do
    counter = create(:meter_counter, account:, license:, meter:, consumed: 1)

    create(:consumption, account:, license:, meter:, amount: 4)

    expect { described_class.new.perform(create(:account).id) }.to_not change { counter.reload.consumed }
  end
end
