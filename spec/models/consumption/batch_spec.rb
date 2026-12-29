# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Consumption::Batch, :only_clickhouse, type: :model do
  let(:account) { create(:account) }
  let(:policy)  { create(:policy, account:) }
  let(:license) { create(:license, account:, policy:) }

  def create_meter(*traits, **attributes)
    meter = create(:meter, *traits, account:, **attributes)

    create(:license_entitlement, account:, license:, entitlement: meter.entitlement)

    meter
  end

  def consume(*consumptions)
    license.consume!(
      consumptions.map { |(meter, amount)| { meter_id: meter.id, amount: }.compact },
      account:,
    )
  end

  def total(meter) = ConsumptionRollup.totals(account_id: account.id, license_id: license.id, meter_ids: [meter.id]).fetch(meter.id, 0)

  it 'should queue a consumption per job' do
    meter = create_meter

    expect { consume([meter, 1], [meter, 2]) }.to change { ConsumptionWorker.jobs.size }.by(2)

    amounts = ConsumptionWorker.jobs.last(2).map { it['args'].sole['amount'] }

    expect(amounts).to eq [1, 2]
  end

  it 'should default amount to 1 when omitted' do
    meter = create_meter

    consumptions = consume([meter, nil])

    expect(consumptions.sole.amount).to eq 1
    expect(ConsumptionWorker.jobs.last['args'].sole['amount']).to eq 1
  end

  it 'should accept a single consumption hash' do
    meter = create_meter

    expect { license.consume!({ meter_id: meter.id, amount: 4 }, account:) }.to change { ConsumptionWorker.jobs.size }.by(1)

    expect(ConsumptionWorker.jobs.last['args'].sole['amount']).to eq 4
  end

  it 'should tag consumptions with the counter their usage was reserved with' do
    limited   = create_meter(:limited, limit: 10)
    unlimited = create_meter

    consume([limited, 1], [unlimited, 1])

    counter_ids = ConsumptionWorker.jobs.last(2).map { it['args'].sole['counter_id'] }

    expect(counter_ids).to eq [MeterCounter.sole.id, nil]
  end

  it 'should record usage for the day it was reserved on' do
    meter = create_meter(:limited, limit: 10)

    travel_to Time.current.end_of_day do
      consume([meter, 2])
    end

    expect(MeterCounter.sole).to have_attributes(
      day: Date.parse(ConsumptionWorker.jobs.last['args'].sole['created_date']),
      day_reserved: 2,
    )
  end

  it 'should queue consumptions without a ttl' do
    meter = create_meter

    consume([meter, 1])

    expect(ConsumptionWorker.jobs.last['args'].sole).to include 'ttl' => nil
  end

  context 'when the account has a consumption retention duration' do
    let(:account) { create(:account, plan: build(:plan, :ent, consumption_retention_duration: 30.days)) }

    it 'should queue consumptions with a ttl' do
      meter = create_meter

      consume([meter, 1])

      expect(ConsumptionWorker.jobs.last['args'].sole).to include 'ttl' => 30.days.to_i
    end
  end

  it 'should return unpersisted consumptions' do
    meter = create_meter

    consumptions = consume([meter, 3])

    expect(consumptions.sole).to have_attributes(
      account_id: account.id,
      environment_id: license.environment_id,
      license_id: license.id,
      entitlement_id: meter.entitlement_id,
      meter_id: meter.id,
      amount: 3,
    )
  end

  it 'should consume a meter attached through the policy' do
    meter = create(:meter, account:)

    create(:policy_entitlement, account:, policy:, entitlement: meter.entitlement)

    expect { consume([meter, 1]) }.to change { ConsumptionWorker.jobs.size }.by(1)
  end

  it 'should consume a meter regardless of the format of its ID' do
    meter = create_meter(limit: 2)

    consumptions = license.consume!(
      [{ meter_id: meter.id.upcase }, { meter_id: meter.id.delete('-') }],
      account:,
    )

    expect(consumptions.map(&:meter_id)).to eq [meter.id, meter.id]
    expect(MeterCounter.find_by!(license:, meter:).consumed).to eq 2
  end

  it 'should not consume a meter that is not attached' do
    attached = create_meter
    detached = create(:meter, account:)

    expect {
      expect { consume([attached, 1], [detached, 1]) }.to raise_error(Consumption::MeterNotFoundError) { |e|
        expect(e.index).to eq 1
      }
    }.to_not change { ConsumptionWorker.jobs.size }
  end

  it 'should not consume a meter from another account' do
    meter = create(:meter, account: create(:account))

    expect { consume([meter, 1]) }.to raise_error Consumption::MeterNotFoundError
  end

  context 'when persisting consumptions' do
    before { Sidekiq::Testing.inline! }
    after  { Sidekiq::Testing.fake! }

    it 'should allow consumption up to the limit' do
      meter = create_meter(:limited, limit: 10)

      expect { consume([meter, 4], [meter, 6]) }.to_not raise_error
      expect(total(meter)).to eq 10
    end

    it 'should record the counter usage was reserved with' do
      limited   = create_meter(:limited, limit: 10)
      unlimited = create_meter

      consume([limited, 4], [unlimited, 4])

      consumptions = Consumption.where(account_id: account.id)

      expect(consumptions.where(meter_id: limited.id).sole.counter_id).to eq MeterCounter.sole.id
      expect(consumptions.where(meter_id: unlimited.id).sole.counter_id).to be_nil
    end

    it 'should not allow consumption over the limit' do
      meter = create_meter(:limited, limit: 10)

      consume([meter, 8])

      expect { consume([meter, 3]) }.to raise_error Consumption::LimitExceededError
      expect(total(meter)).to eq 8
    end

    it 'should reject the entire batch when a limit is exceeded' do
      limited   = create_meter(:limited, limit: 10)
      unlimited = create_meter

      expect { consume([unlimited, 5], [limited, 6], [limited, 6]) }.to raise_error(Consumption::LimitExceededError) { |e|
        expect(e.index).to eq 1
      }

      expect(total(unlimited)).to eq 0
      expect(total(limited)).to eq 0
    end

    it 'should allow consumption over the limit when overage is allowed' do
      meter = create_meter(:limited, :allow_overage, limit: 10)

      expect { consume([meter, 25]) }.to_not raise_error
      expect(total(meter)).to eq 25
    end

    it 'should enforce the limit of a decrementing meter' do
      meter = create_meter(:decrementing, limit: 10)

      consume([meter, 10])

      expect { consume([meter, 1]) }.to raise_error Consumption::LimitExceededError
    end

    it 'should enforce limits against usage from before the meter was enforced' do
      meter = create_meter(:limited, :allow_overage, limit: 10)

      consume([meter, 9])

      meter.update!(overage_strategy: 'NO_OVERAGE')

      expect { consume([meter, 2]) }.to raise_error Consumption::LimitExceededError
      expect { consume([meter, 1]) }.to_not raise_error
    end

    it 'should restore prior usage when an entitlement is reattached' do
      meter = create_meter(:limited, limit: 10)

      consume([meter, 9])

      license.license_entitlements.destroy_all

      expect { consume([meter, 1]) }.to raise_error Consumption::MeterNotFoundError

      create(:license_entitlement, account:, license:, entitlement: meter.entitlement)

      expect { consume([meter, 2]) }.to raise_error Consumption::LimitExceededError
    end
  end

  context 'when consumptions have not been persisted yet' do
    it 'should enforce limits against queued consumptions' do
      meter = create_meter(:limited, limit: 10)

      consume([meter, 8])

      expect { consume([meter, 3]) }.to raise_error Consumption::LimitExceededError
      expect { consume([meter, 2]) }.to_not raise_error
    end

    it 'should not read usage for a meter without a limit' do
      meter = create_meter

      expect(ConsumptionRollup).to_not receive(:totals)

      expect { consume([meter, 1]) }.to_not change { MeterCounter.count }
    end

    it 'should not reserve usage when a limit is exceeded' do
      meter = create_meter(:limited, limit: 10)

      consume([meter, 8])

      expect {
        expect { consume([meter, 3]) }.to raise_error Consumption::LimitExceededError
      }.to_not change { MeterCounter.sole.consumed }.from(8)
    end

    it 'should not queue consumptions on contention' do
      meter = create_meter(:limited, limit: 10)

      allow(MeterCounter).to receive(:reserve!).and_raise(ActiveRecord::LockWaitTimeout)

      expect {
        expect { consume([meter, 1]) }.to raise_error Consumption::ContentionError
      }.to_not change { ConsumptionWorker.jobs.size }
    end

    it 'should keep the reservation when consumptions fail to queue' do
      meter = create_meter(:limited, limit: 10)

      allow(ConsumptionWorker).to receive(:perform_bulk).and_raise(RedisClient::ReadTimeoutError)

      expect { consume([meter, 4]) }.to raise_error RedisClient::ReadTimeoutError
      expect(MeterCounter.sole.consumed).to eq 4
    end
  end
end
