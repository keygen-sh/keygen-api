# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ConsumptionRollup, :only_clickhouse, type: :model do
  let(:account) { create(:account) }
  let(:license) { create(:license, account:) }
  let(:meter)   { create(:meter, account:) }

  describe '.totals_by_counter' do
    def totals(license_ids: [license.id], meter_ids: [meter.id], since: Date.current)
      described_class.totals_by_counter(account_id: account.id, license_ids:, meter_ids:, since:)
    end

    it 'should total usage per counter' do
      counter_id = SecureRandom.uuid

      create(:consumption, account:, license:, meter:, amount: 1)
      create(:consumption, account:, license:, meter:, amount: 2)
      create(:consumption, account:, license:, meter:, amount: 3, counter_id:)
      create(:consumption, account:, license:, meter:, amount: 4, counter_id:)

      expect(totals).to eq(
        [license.id, meter.id, nil] => [3, 3],
        [license.id, meter.id, counter_id] => [7, 7],
      )
    end

    it 'should total usage since a date' do
      counter_id = SecureRandom.uuid

      create(:consumption, account:, license:, meter:, amount: 1, counter_id:, created_at: 2.days.ago)
      create(:consumption, account:, license:, meter:, amount: 2, counter_id:, created_at: 1.day.ago)
      create(:consumption, account:, license:, meter:, amount: 4, counter_id:)

      expect(totals(since: Date.current)).to eq [license.id, meter.id, counter_id] => [7, 4]
      expect(totals(since: Date.yesterday)).to eq [license.id, meter.id, counter_id] => [7, 6]
    end

    it 'should total usage per license and meter' do
      other_license = create(:license, account:)
      other_meter   = create(:meter, account:)

      create(:consumption, account:, license:, meter:, amount: 1)
      create(:consumption, account:, license: other_license, meter:, amount: 2)
      create(:consumption, account:, license:, meter: other_meter, amount: 4)

      expect(totals(license_ids: [license.id, other_license.id], meter_ids: [meter.id, other_meter.id])).to eq(
        [license.id, meter.id, nil] => [1, 1],
        [other_license.id, meter.id, nil] => [2, 2],
        [license.id, other_meter.id, nil] => [4, 4],
      )
    end

    it 'should not total usage for other accounts' do
      other_account = create(:account)
      other_license = create(:license, account: other_account)
      other_meter   = create(:meter, account: other_account)

      create(:consumption, account: other_account, license: other_license, meter: other_meter, amount: 1)

      expect(totals(license_ids: [other_license.id], meter_ids: [other_meter.id])).to be_empty
    end

    it 'should not query without any licenses or meters' do
      [account, license, meter] # preload

      expect { totals(license_ids: []) }.to match_queries(count: 0)
      expect { totals(meter_ids: []) }.to match_queries(count: 0)
    end
  end
end
