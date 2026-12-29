# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe MeterCounter, type: :model do
  let(:account) { create(:account) }
  let(:license) { create(:license, account:) }

  it_behaves_like :accountable

  def consumed(meter) = described_class.find_by(license:, meter:)&.consumed

  describe '.reserve!' do
    it 'should reserve usage' do
      meter = create(:meter, :limited, account:, limit: 10)

      create(:meter_counter, account:, license:, meter:, consumed: 3)

      described_class.reserve!([meter], amounts: { meter.id => 7 }, license:)

      expect(consumed(meter)).to eq 10
    end

    it 'should not reserve usage over the limit' do
      meter = create(:meter, :limited, account:, limit: 10)

      create(:meter_counter, account:, license:, meter:, consumed: 3)

      expect { described_class.reserve!([meter], amounts: { meter.id => 8 }, license:) }.to raise_error(described_class::LimitExceededError) { |e|
        expect(e.meter).to eq meter
      }

      expect(consumed(meter)).to eq 3
    end

    it 'should not reserve any usage when one meter is over its limit' do
      meter_a = create(:meter, :limited, account:, limit: 10)
      meter_b = create(:meter, :limited, account:, limit: 10)

      create(:meter_counter, account:, license:, meter: meter_a, consumed: 0)
      create(:meter_counter, account:, license:, meter: meter_b, consumed: 10)

      expect { described_class.reserve!([meter_a, meter_b], amounts: { meter_a.id => 1, meter_b.id => 1 }, license:) }.to(
        raise_error(described_class::LimitExceededError),
      )

      expect(consumed(meter_a)).to eq 0
      expect(consumed(meter_b)).to eq 10
    end

    it 'should count each license separately' do
      other = create(:license, account:)
      meter = create(:meter, :limited, account:, limit: 10)

      create(:meter_counter, account:, license:, meter:, consumed: 0)
      create(:meter_counter, account:, license: other, meter:, consumed: 10)

      expect { described_class.reserve!([meter], amounts: { meter.id => 10 }, license:) }.to_not raise_error
    end

    it 'should not query without any meters' do
      license # preload

      expect { described_class.reserve!([], amounts: {}, license:) }.to match_queries(count: 0)
    end

    it 'should not return any counters without any meters' do
      expect(described_class.reserve!([], amounts: {}, license:)).to eq({})
    end

    it 'should return the counters usage was reserved with' do
      meter_a = create(:meter, :limited, account:, limit: 10)
      meter_b = create(:meter, :limited, account:, limit: 10)

      counter_a = create(:meter_counter, account:, license:, meter: meter_a)
      counter_b = create(:meter_counter, account:, license:, meter: meter_b)

      counters = described_class.reserve!([meter_b, meter_a], amounts: { meter_a.id => 1, meter_b.id => 1 }, license:)

      expect(counters).to eq meter_a.id => counter_a.id, meter_b.id => counter_b.id
    end

    context 'when tracking what was reserved' do
      let(:meter)    { create(:meter, :limited, account:, limit: 100) }
      let!(:counter) { create(:meter_counter, account:, license:, meter:, consumed: 3, seeded: 3) }
      let(:now)      { Time.current }

      def reserve(amount, at:) = described_class.reserve!([meter], amounts: { meter.id => amount }, license:, at:)

      it 'should track usage reserved on the same day' do
        reserve(2, at: now.beginning_of_day)
        reserve(3, at: now.end_of_day)

        expect(counter.reload).to have_attributes(consumed: 8, seeded: 3, reserved: 5, day: now.to_date, day_reserved: 5)
      end

      it 'should start over on a later day' do
        reserve(2, at: now)
        reserve(3, at: now + 1.day)

        expect(counter.reload).to have_attributes(consumed: 8, seeded: 3, reserved: 5, day: now.to_date + 1, day_reserved: 3)
      end

      it 'should not track usage reserved for an earlier day' do
        reserve(2, at: now)
        reserve(3, at: now - 1.day)

        expect(counter.reload).to have_attributes(consumed: 8, seeded: 3, reserved: 5, day: now.to_date, day_reserved: 2)
      end

      it 'should not track usage that was not reserved' do
        expect { reserve(98, at: now) }.to raise_error described_class::LimitExceededError

        expect(counter.reload).to have_attributes(consumed: 3, day: nil, day_reserved: 0)
      end
    end

    context 'with clickhouse', :only_clickhouse do
      it 'should seed a missing counter' do
        meter = create(:meter, :limited, account:, limit: 10)

        create(:consumption, account:, license:, meter:, amount: 6)

        expect { described_class.reserve!([meter], amounts: { meter.id => 5 }, license:) }.to raise_error described_class::LimitExceededError
        expect { described_class.reserve!([meter], amounts: { meter.id => 4 }, license:) }.to_not raise_error

        expect(consumed(meter)).to eq 10
        expect(described_class.sole).to have_attributes(seeded: 6, reserved: 4)
      end

      it 'should not overwrite an existing counter when seeding' do
        meter_a = create(:meter, :limited, account:, limit: 10)
        meter_b = create(:meter, :limited, account:, limit: 10)

        create(:meter_counter, account:, license:, meter: meter_a, consumed: 5)

        described_class.reserve!([meter_a, meter_b], amounts: { meter_a.id => 1, meter_b.id => 2 }, license:)

        expect(consumed(meter_a)).to eq 6
        expect(consumed(meter_b)).to eq 2
      end

      it 'should only read usage once' do
        meter = create(:meter, :limited, account:, limit: 10)

        expect(ConsumptionRollup).to receive(:totals).once.and_call_original

        3.times { described_class.reserve!([meter], amounts: { meter.id => 1 }, license:) }
      end
    end

    context 'when there is concurrency', :skip_transaction_cleaner do
      it 'should never exceed the limit' do
        meter = create(:meter, :limited, account:, limit: 10)

        create(:meter_counter, account:, license:, meter:)
        stub_const("#{described_class}::LOCK_TIMEOUT", '10s')

        results = 25.times.map {
          Thread.new do
            described_class.with_connection do
              described_class.reserve!([meter], amounts: { meter.id => 1 }, license:)

              :reserved
            rescue described_class::LimitExceededError
              :exceeded
            end
          end
        }.map(&:value)

        expect(results.tally).to eq reserved: 10, exceeded: 15
        expect(consumed(meter)).to eq 10
      end

      it 'should not deadlock when meters are given in a different order' do
        meters  = create_list(:meter, 2, :limited, account:, limit: 1_000)
        amounts = meters.to_h { [it.id, 1] }

        meters.each { create(:meter_counter, account:, license:, meter: it) }
        stub_const("#{described_class}::LOCK_TIMEOUT", '10s')

        threads = [meters, meters.reverse].map do |ordered|
          Thread.new do
            described_class.with_connection do
              25.times { described_class.reserve!(ordered, amounts:, license:) }
            end
          end
        end

        expect { threads.each(&:join) }.to_not raise_error
        expect(meters.map { consumed(it) }).to eq [50, 50]
      end

      it 'should timeout when locked by another request' do
        meter   = create(:meter, :limited, account:, limit: 10)
        counter = create(:meter_counter, account:, license:, meter:)

        with_locked_counter(counter) do
          expect { described_class.reserve!([meter], amounts: { meter.id => 1 }, license:) }.to raise_error ActiveRecord::LockWaitTimeout
        end

        expect(consumed(meter)).to eq 0
        expect { described_class.reserve!([meter], amounts: { meter.id => 1 }, license:) }.to_not raise_error
      end

      it 'should not leak the lock timeout' do
        meter = create(:meter, :limited, account:, limit: 10)

        create(:meter_counter, account:, license:, meter:)

        described_class.with_connection do |conn|
          expect { described_class.reserve!([meter], amounts: { meter.id => 1 }, license:) }.to_not(
            change { conn.select_value('SHOW lock_timeout') },
          )
        end
      end
    end
  end

  def with_locked_counter(counter)
    locked, release = Queue.new, Queue.new

    thread = Thread.new do
      described_class.with_connection do
        described_class.transaction do
          described_class.lock.find(counter.id)
          locked << true
          release.pop
        end
      end
    end

    locked.pop

    yield
  ensure
    release << true
    thread.join
  end

  it 'should be deleted with its license' do
    counter = create(:meter_counter, account:, license:)

    expect { license.destroy }.to change { described_class.exists?(counter.id) }.from(true).to(false)
  end

  it 'should be deleted with its meter' do
    counter = create(:meter_counter, account:, license:)

    expect { counter.meter.destroy }.to change { described_class.exists?(counter.id) }.from(true).to(false)
  end

  it 'should be deleted with its entitlement' do
    counter = create(:meter_counter, account:, license:)

    expect { counter.meter.entitlement.destroy }.to change { described_class.exists?(counter.id) }.from(true).to(false)
  end

  it 'should be exported as seeded' do
    counter = create(:meter_counter, account:, license:, consumed: 10, seeded: 4, released: 1, day: Date.current, day_reserved: 3)

    expect(counter.attributes_for_export).to include(id: counter.id, consumed: 10, seeded: 10, released: 0, day: nil, day_reserved: 0)
  end

  it 'should be imported with a new ID' do
    exported = create(:meter_counter, account:, license:, consumed: 10).attributes_for_export
    imported = described_class.attributes_for_import([exported]).sole

    expect(imported.except(:id)).to eq exported.except(:id)
    expect(imported[:id]).to_not eq exported[:id]
  end

  describe '#reserved' do
    it 'should be what was reserved with the counter' do
      counter = described_class.new(consumed: 10, seeded: 4, released: 1)

      expect(counter.reserved).to eq 7
    end
  end

  describe '#reserved_before' do
    let(:counter) { described_class.new(consumed: 10, seeded: 4, released: 1, day: Date.new(2026, 1, 2), day_reserved: 3) }

    it 'should be everything reserved after the last day' do
      expect(counter.reserved_before(Date.new(2026, 1, 3))).to eq 7
    end

    it 'should not include usage reserved on the last day' do
      expect(counter.reserved_before(Date.new(2026, 1, 2))).to eq 4
    end

    it 'should not be known before the last day' do
      expect(counter.reserved_before(Date.new(2026, 1, 1))).to be_nil
    end

    it 'should be everything reserved when there is no last day' do
      counter = described_class.new(consumed: 10, seeded: 4)

      expect(counter.reserved_before(Date.new(2026, 1, 1))).to eq 6
    end
  end
end
