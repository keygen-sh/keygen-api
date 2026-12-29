# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ConsumptionWorker, :only_clickhouse do
  let(:account) { create(:account) }
  let(:license) { create(:license, account:) }
  let(:meter)   { create(:meter, account:) }

  def attributes_for_consumption(amount: 1, **attributes)
    {
      'id' => SecureRandom.uuid_v7,
      'account_id' => account.id,
      'environment_id' => nil,
      'license_id' => license.id,
      'entitlement_id' => meter.entitlement_id,
      'meter_id' => meter.id,
      'amount' => amount,
      'created_date' => Date.current.iso8601,
      'created_at' => Time.current.iso8601(3),
      **attributes,
    }
  end

  def total = ConsumptionRollup.totals(account_id: account.id, license_id: license.id, meter_ids: [meter.id]).fetch(meter.id, 0)

  it 'should be a bulk job' do
    expect(described_class.sidekiq_options).to include 'queue' => PerformBulk::QUEUE_WAITING, 'queue_was' => :meters
  end

  it 'should insert consumptions in bulk' do
    described_class.new.perform(
      attributes_for_consumption(amount: 1),
      attributes_for_consumption(amount: 2),
      attributes_for_consumption(amount: 3),
    )

    expect(Consumption.where(account_id: account.id).count).to eq 3
    expect(total).to eq 6
  end

  it 'should insert consumptions with a ttl' do
    described_class.new.perform(attributes_for_consumption('ttl' => 30.days.to_i))

    expect(Consumption.where(account_id: account.id).sole.ttl).to eq 30.days.to_i
  end

  it 'should default to a ttl of 90 days' do
    described_class.new.perform(attributes_for_consumption('ttl' => nil))

    expect(Consumption.where(account_id: account.id).sole.ttl).to eq 90.days.to_i
  end

  it 'should not double count a retried batch' do
    batch = [
      attributes_for_consumption(amount: 5),
      attributes_for_consumption(amount: 5),
    ]

    3.times { described_class.new.perform(*batch) }

    expect(Consumption.where(account_id: account.id).count).to eq 2
    expect(total).to eq 10
  end

  it 'should count separate batches of identical amounts' do
    3.times { described_class.new.perform(attributes_for_consumption(amount: 5)) }

    expect(Consumption.where(account_id: account.id).count).to eq 3
    expect(total).to eq 15
  end

  it 'should roll up usage per counter' do
    counter_id = SecureRandom.uuid

    described_class.new.perform(
      attributes_for_consumption(amount: 2, 'counter_id' => counter_id),
      attributes_for_consumption(amount: 3, 'counter_id' => counter_id),
      attributes_for_consumption(amount: 4, 'counter_id' => nil),
    )

    totals = ConsumptionRollup.totals_by_counter(account_id: account.id, license_ids: [license.id], meter_ids: [meter.id], since: Date.current)

    expect(totals).to eq [license.id, meter.id, counter_id] => [5, 5], [license.id, meter.id, nil] => [4, 4]
    expect(total).to eq 9
  end
end
