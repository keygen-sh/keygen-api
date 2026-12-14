# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Meter::Usage, type: :model do
  let(:account) { create(:account) }

  it 'should count up for an incrementing meter' do
    usage = described_class.new(meter: build(:meter, :limited, account:), consumed: 30)

    expect(usage.count).to eq 30
    expect(usage.remaining).to eq 70
  end

  it 'should count down for a decrementing meter' do
    usage = described_class.new(meter: build(:meter, :decrementing, account:), consumed: 30)

    expect(usage.count).to eq 70
    expect(usage.remaining).to eq 70
  end

  it 'should not have a remainder without a limit' do
    usage = described_class.new(meter: build(:meter, account:), consumed: 30)

    expect(usage.count).to eq 30
    expect(usage.remaining).to be_nil
  end

  describe '#exceeds?' do
    it 'should be false for an unlimited meter' do
      usage = described_class.new(meter: build(:meter, account:), consumed: 100)

      expect(usage.exceeds?(50)).to be false
    end

    it 'should be false for a limited meter that allows overage' do
      usage = described_class.new(meter: build(:meter, :limited, :allow_overage, account:, limit: 10), consumed: 10)

      expect(usage.exceeds?(5)).to be false
    end

    it 'should be false when total is at or below the limit' do
      usage = described_class.new(meter: build(:meter, :limited, account:, limit: 10), consumed: 7)

      expect(usage.exceeds?(3)).to be false
    end

    it 'should be true when total exceeds the limit' do
      usage = described_class.new(meter: build(:meter, :limited, account:, limit: 10), consumed: 7)

      expect(usage.exceeds?(4)).to be true
    end
  end

  describe '.cache_key' do
    it 'should include the account ID, license ID, and meter ID' do
      license = create(:license, account:)
      meter   = create(:meter, account:)

      expect(described_class.cache_key(license, meter)).to eq "meters:usage:#{account.id}:#{license.id}:#{meter.id}"
    end
  end

  context 'with clickhouse', :only_clickhouse do
    let(:license) { create(:license, account:) }

    before { Rails.cache.clear }

    describe '.attach' do
      it 'should attach rollup usage to multiple meters in a single query' do
        meter_a = create(:meter, :limited, account:, limit: 100)
        meter_b = create(:meter, :decrementing, account:, limit: 50)
        meter_c = create(:meter, account:)

        create(:consumption, account:, license:, meter: meter_a, amount: 12)
        create(:consumption, account:, license:, meter: meter_b, amount: 20)

        expect(ConsumptionRollup).to receive(:totals).once.and_call_original

        result = described_class.attach([meter_a, meter_b, meter_c], license:, account:)

        expect(result).to eq [meter_a, meter_b, meter_c]
        expect(meter_a.usage).to eq described_class.new(meter: meter_a, consumed: 12)
        expect(meter_b.usage).to eq described_class.new(meter: meter_b, consumed: 20)
        expect(meter_c.usage).to eq described_class.new(meter: meter_c, consumed: 0)
      end

      it 'should attach rollup usage to a single meter' do
        meter = create(:meter, :limited, account:, limit: 100)

        create(:consumption, account:, license:, meter:, amount: 7)

        result = described_class.attach(meter, license:, account:)

        expect(result).to eq meter
        expect(meter.usage).to eq described_class.new(meter:, consumed: 7)
      end

      it 'should not query rollups when given no meters' do
        expect(ConsumptionRollup).to_not receive(:totals)

        expect(described_class.attach([], license:, account:)).to eq []
      end
    end

    describe '.estimate' do
      it 'should cache rollup totals across calls' do
        meter = create(:meter, :limited, account:, limit: 100)

        create(:consumption, account:, license:, meter:, amount: 15)

        expect(ConsumptionRollup).to receive(:totals).once.and_call_original

        first  = described_class.estimate([meter], license:, account:)
        second = described_class.estimate([meter], license:, account:)

        expect(first[meter.id]).to eq described_class.new(meter:, consumed: 15)
        expect(second[meter.id]).to eq described_class.new(meter:, consumed: 15)
      end

      it 'should return an empty hash when given no meters' do
        expect(ConsumptionRollup).to_not receive(:totals)

        expect(described_class.estimate([], license:, account:)).to eq({})
      end
    end

    describe '.increment' do
      it 'should advance the cached estimate' do
        meter = create(:meter, :limited, account:, limit: 100)

        described_class.estimate([meter], license:, account:)
        described_class.increment(meter, license:, by: 5, expected: 5)

        usages = described_class.estimate([meter], license:, account:)

        expect(usages[meter.id].consumed).to eq 5
      end

      it 'should drop a stale estimate that expired before incrementing' do
        meter = create(:meter, :limited, account:, limit: 100)

        described_class.increment(meter, license:, by: 1, expected: 51)

        expect(Rails.cache.read(described_class.cache_key(license, meter), raw: true)).to be_nil
      end
    end
  end
end
