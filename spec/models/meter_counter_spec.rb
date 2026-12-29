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

    context 'with clickhouse', :only_clickhouse do
      it 'should seed a missing counter' do
        meter = create(:meter, :limited, account:, limit: 10)

        create(:consumption, account:, license:, meter:, amount: 6)

        expect { described_class.reserve!([meter], amounts: { meter.id => 5 }, license:) }.to raise_error described_class::LimitExceededError
        expect { described_class.reserve!([meter], amounts: { meter.id => 4 }, license:) }.to_not raise_error

        expect(consumed(meter)).to eq 10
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
end
