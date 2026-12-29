# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ReconcileMeterCounterWorker, :only_clickhouse do
  let(:account) { create(:account) }
  let(:license) { create(:license, account:) }
  let(:meter)   { create(:meter, :limited, account:, limit: 1_000) }

  # NB(ezekg) usage from before today is only reconciled once it has settled, so
  #           by default we run well into the day
  around do |example|
    travel_to(Time.current.change(hour: example.metadata.fetch(:hour, 12))) { example.run }
  end

  def expect_warning(message, counter, amount:)
    expect(Keygen.logger).to receive(:warn).once { |&block|
      expect(block.call).to include "#{message}: account_id=#{account.id} count=1 amount=#{amount} counter_ids=#{counter.id}"
    }
  end

  context 'when usage was not reserved with the counter' do
    it 'should raise a counter that was seeded behind' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 3, seeded: 3)

      create(:consumption, account:, license:, meter:, amount: 5)

      expect_warning('Raised counters', counter, amount: 2)

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 5, seeded: 5)
    end

    it 'should not lower a counter that was seeded ahead' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, seeded: 8)

      create(:consumption, account:, license:, meter:, amount: 5)

      expect(Keygen.logger).to_not receive(:warn)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should not lose usage that is still queued' do
      create(:license_entitlement, account:, license:, entitlement: meter.entitlement)

      # seeded while 10 were still queued, which have since been recorded
      counter = create(:meter_counter, account:, license:, meter:, consumed: 40, seeded: 40)

      create(:consumption, account:, license:, meter:, amount: 50)

      license.consume!({ meter_id: meter.id, amount: 5 }) # queued

      described_class.new.perform(account.id)
      ConsumptionWorker.drain

      expect(counter.reload).to have_attributes(consumed: 55, seeded: 50, reserved: 5)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should count usage reserved with another counter' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 2, seeded: 2)

      create(:consumption, account:, license:, meter:, amount: 2)
      create(:consumption, account:, license:, meter:, amount: 4, counter_id: SecureRandom.uuid)

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 6, seeded: 6)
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

      expect(MeterCounter.sole).to have_attributes(consumed: 15, seeded: 10)
    end

    it 'should catch up a counter that replaced one with queued consumptions' do
      create(:license_entitlement, account:, license:, entitlement: meter.entitlement)

      license.consume!({ meter_id: meter.id, amount: 5 }) # queued
      MeterCounter.delete_all # e.g. enforcement was toggled
      license.consume!({ meter_id: meter.id, amount: 2 })

      expect(MeterCounter.sole.consumed).to eq 2

      ConsumptionWorker.drain
      described_class.new.perform(account.id)

      expect(MeterCounter.sole).to have_attributes(consumed: 7, seeded: 5)
    end
  end

  context 'when usage was reserved with the counter' do
    it 'should not raise a counter for its own usage' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 5, day: Date.current, day_reserved: 5)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id)

      expect(Keygen.logger).to_not receive(:warn)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should not release usage that may still be queued' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, day: Date.current, day_reserved: 8)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id)

      expect(Keygen.logger).to_not receive(:warn)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should release usage that was never recorded' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, day: Date.yesterday, day_reserved: 8)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id, created_at: 1.day.ago)

      expect_warning('Released usage that was never recorded', counter, amount: 3)

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 5, released: 3, reserved: 8)
    end

    it 'should release usage while the counter is in use' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 20, day: Date.current, day_reserved: 12)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id, created_at: 1.day.ago)
      create(:consumption, account:, license:, meter:, amount: 2, counter_id: counter.id)

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 17, released: 3, reserved: 20)
    end

    it 'should not release usage more than once' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, day: Date.yesterday, day_reserved: 8)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id, created_at: 1.day.ago)

      3.times { described_class.new.perform(account.id) }

      expect(counter.reload).to have_attributes(consumed: 5, released: 3)
    end

    it 'should not release usage before it has settled', hour: 0 do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, day: Date.yesterday, day_reserved: 8)

      create(:consumption, account:, license:, meter:, amount: 5, counter_id: counter.id, created_at: 1.day.ago)

      expect(Keygen.logger).to_not receive(:warn)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should not release usage reserved on a later date' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 8, day: Date.tomorrow, day_reserved: 8)

      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should restore usage that was recorded late' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 5, released: 3, day: Date.yesterday, day_reserved: 8)

      create(:consumption, account:, license:, meter:, amount: 8, counter_id: counter.id, created_at: 1.day.ago)

      expect_warning('Restored usage that was recorded late', counter, amount: 3)

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 8, released: 0, reserved: 8)
    end

    it 'should warn when more was recorded than was reserved' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 5, day: Date.yesterday, day_reserved: 5)

      create(:consumption, account:, license:, meter:, amount: 8, counter_id: counter.id, created_at: 1.day.ago)

      expect_warning('Recorded more than was reserved', counter, amount: 3)
      expect { described_class.new.perform(account.id) }.to_not change { counter.reload.attributes }
    end

    it 'should release usage that failed to queue' do
      create(:license_entitlement, account:, license:, entitlement: meter.entitlement)

      now = Time.current

      travel_to now - 1.day

      allow(ConsumptionWorker).to receive(:perform_bulk).and_raise(RedisClient::ReadTimeoutError)

      expect { license.consume!({ meter_id: meter.id, amount: 4 }) }.to raise_error RedisClient::ReadTimeoutError

      allow(ConsumptionWorker).to receive(:perform_bulk).and_call_original

      license.consume!({ meter_id: meter.id, amount: 4 }) # retried

      travel_to now

      expect(MeterCounter.sole.consumed).to eq 8

      ConsumptionWorker.drain
      described_class.new.perform(account.id)

      expect(MeterCounter.sole).to have_attributes(consumed: 4, released: 4)
    end
  end

  context 'when a counter changes while it is being reconciled' do
    it 'should keep usage reserved in the meantime' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 3, seeded: 3)

      create(:consumption, account:, license:, meter:, amount: 5)

      allow(ConsumptionRollup).to receive(:totals_by_counter).and_wrap_original do |original, **kwargs|
        MeterCounter.reserve!([meter], amounts: { meter.id => 1 }, license:)

        original.call(**kwargs)
      end

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 6, seeded: 5, reserved: 1)
    end

    it 'should not be applied twice' do
      counter = create(:meter_counter, account:, license:, meter:, consumed: 3, seeded: 3)
      nested  = false

      create(:consumption, account:, license:, meter:, amount: 5)

      allow(ConsumptionRollup).to receive(:totals_by_counter).and_wrap_original do |original, **kwargs|
        unless nested
          nested = true

          described_class.new.perform(account.id) # reconciled concurrently
        end

        original.call(**kwargs)
      end

      described_class.new.perform(account.id)

      expect(counter.reload).to have_attributes(consumed: 5, seeded: 5)
    end
  end

  it 'should not mix up licenses' do
    other     = create(:license, account:)
    counter_a = create(:meter_counter, account:, license:, meter:, consumed: 1, seeded: 1)
    counter_b = create(:meter_counter, account:, license: other, meter:, consumed: 1, seeded: 1)

    create(:consumption, account:, license: other, meter:, amount: 4)

    described_class.new.perform(account.id)

    expect(counter_a.reload.consumed).to eq 1
    expect(counter_b.reload.consumed).to eq 4
  end

  it 'should only reconcile the given meter' do
    other     = create(:meter, :limited, account:)
    counter_a = create(:meter_counter, account:, license:, meter:, consumed: 1, seeded: 1)
    counter_b = create(:meter_counter, account:, license:, meter: other, consumed: 1, seeded: 1)

    create(:consumption, account:, license:, meter:, amount: 4)
    create(:consumption, account:, license:, meter: other, amount: 4)

    described_class.new.perform(account.id, meter.id)

    expect(counter_a.reload.consumed).to eq 4
    expect(counter_b.reload.consumed).to eq 1
  end

  it 'should not reconcile other accounts' do
    counter = create(:meter_counter, account:, license:, meter:, consumed: 1, seeded: 1)

    create(:consumption, account:, license:, meter:, amount: 4)

    expect { described_class.new.perform(create(:account).id) }.to_not change { counter.reload.consumed }
  end
end
