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

  context 'with clickhouse', :only_clickhouse do
    let(:license) { create(:license, account:) }

    describe '.preload' do
      it 'should preload rollup usage for multiple meters in a single query' do
        meter_a = create(:meter, :limited, account:, limit: 100)
        meter_b = create(:meter, :decrementing, account:, limit: 50)
        meter_c = create(:meter, account:)

        create(:consumption, account:, license:, meter: meter_a, amount: 12)
        create(:consumption, account:, license:, meter: meter_b, amount: 20)

        expect(ConsumptionRollup).to receive(:totals).once.and_call_original

        result = described_class.preload([meter_a, meter_b, meter_c], license:)

        expect(result).to eq [meter_a, meter_b, meter_c]
        expect(meter_a.usage).to eq described_class.new(meter: meter_a, consumed: 12)
        expect(meter_b.usage).to eq described_class.new(meter: meter_b, consumed: 20)
        expect(meter_c.usage).to eq described_class.new(meter: meter_c, consumed: 0)
      end

      it 'should preload rollup usage for a single meter' do
        meter = create(:meter, :limited, account:, limit: 100)

        create(:consumption, account:, license:, meter:, amount: 7)

        result = described_class.preload(meter, license:)

        expect(result).to eq meter
        expect(meter.usage).to eq described_class.new(meter:, consumed: 7)
      end

      it 'should prefer the counter for an enforced meter' do
        meter = create(:meter, :limited, account:, limit: 100)

        create(:meter_counter, account:, license:, meter:, consumed: 9)
        create(:consumption, account:, license:, meter:, amount: 7)

        expect(described_class.preload(meter, license:).usage.consumed).to eq 9
      end

      it 'should not use the counter of another license' do
        meter = create(:meter, :limited, account:, limit: 100)

        create(:meter_counter, account:, meter:, consumed: 9)

        expect(described_class.preload(meter, license:).usage.consumed).to eq 0
      end

      it 'should not use the counter for an unenforced meter' do
        meter = create(:meter, :limited, :allow_overage, account:, limit: 100)

        create(:meter_counter, account:, license:, meter:, consumed: 9)
        create(:consumption, account:, license:, meter:, amount: 12)

        expect(described_class.preload(meter, license:).usage.consumed).to eq 12
      end

      it 'should not query rollups when given no meters' do
        expect(ConsumptionRollup).to_not receive(:totals)

        expect(described_class.preload([], license:)).to eq []
      end
    end
  end
end
