# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Meter, type: :model do
  let(:account) { create(:account) }

  it_behaves_like :environmental
  it_behaves_like :accountable

  it 'should default to an incrementing meter without overage' do
    meter = create(:meter, account:, consumption_strategy: nil, overage_strategy: nil)

    expect(meter.consumption_strategy).to eq 'INCREMENT'
    expect(meter.overage_strategy).to eq 'NO_OVERAGE'
    expect(meter.limit).to be_nil
  end

  it 'should not allow an unsupported consumption strategy' do
    meter = build(:meter, account:, consumption_strategy: 'INVALID')

    expect(meter).to_not be_valid
    expect(meter.errors[:consumption_strategy]).to include 'unsupported consumption strategy'
  end

  it 'should not allow an unsupported overage strategy' do
    meter = build(:meter, account:, overage_strategy: 'ALLOW_2X_OVERAGE')

    expect(meter).to_not be_valid
    expect(meter.errors[:overage_strategy]).to include 'unsupported overage strategy'
  end

  it 'should not allow a non-positive limit' do
    meter = build(:meter, account:, limit: 0)

    expect(meter).to_not be_valid
    expect(meter.errors[:limit]).to be_present
  end

  it 'should require a limit for a decrementing meter' do
    meter = build(:meter, account:, consumption_strategy: 'DECREMENT', limit: nil)

    expect(meter).to_not be_valid
    expect(meter.errors[:limit]).to include 'is required for a decrementing meter'
  end

  it 'should not allow multiple meters for an entitlement' do
    entitlement = create(:entitlement, account:)

    create(:meter, account:, entitlement:)

    meter = build(:meter, account:, entitlement:)

    expect(meter).to_not be_valid
    expect(meter.errors[:entitlement]).to include 'already exists'
  end

  it 'should not allow an entitlement from another account' do
    entitlement = create(:entitlement, account: create(:account))
    meter       = build(:meter, account:, entitlement:)

    expect(meter).to_not be_valid
  end

  it 'should not allow the entitlement to be changed' do
    meter = create(:meter, account:)

    expect(meter.update(entitlement: create(:entitlement, account:))).to be false
    expect(meter.errors[:entitlement]).to include 'is immutable'
  end

  it 'should be deleted with its entitlement' do
    meter = create(:meter, account:)

    expect { meter.entitlement.destroy }.to change { Meter.exists?(meter.id) }.from(true).to(false)
  end

  describe '#enforced?' do
    it 'should not enforce a meter without a limit' do
      expect(build(:meter, account:).enforced?).to be false
    end

    it 'should enforce a limited meter' do
      expect(build(:meter, :limited, account:).enforced?).to be true
    end

    it 'should not enforce a limited meter that allows overage' do
      expect(build(:meter, :limited, :allow_overage, account:).enforced?).to be false
    end
  end

  describe Meter::Usage do
    it 'should count up for an incrementing meter' do
      usage = Meter::Usage.new(meter: build(:meter, :limited, account:), consumed: 30)

      expect(usage.count).to eq 30
      expect(usage.remaining).to eq 70
    end

    it 'should count down for a decrementing meter' do
      usage = Meter::Usage.new(meter: build(:meter, :decrementing, account:), consumed: 30)

      expect(usage.count).to eq 70
      expect(usage.remaining).to eq 70
    end

    it 'should not have a remainder without a limit' do
      usage = Meter::Usage.new(meter: build(:meter, account:), consumed: 30)

      expect(usage.count).to eq 30
      expect(usage.remaining).to be_nil
    end
  end

  describe 'License#meters' do
    let(:policy)  { create(:policy, account:) }
    let(:license) { create(:license, account:, policy:) }

    it 'should include meters attached through the license and its policy' do
      license_meter = create(:meter, account:)
      policy_meter  = create(:meter, account:)
      other_meter   = create(:meter, account:)

      create(:license_entitlement, account:, license:, entitlement: license_meter.entitlement)
      create(:policy_entitlement, account:, policy:, entitlement: policy_meter.entitlement)

      expect(license.meters).to match_array [license_meter, policy_meter]
      expect(license.meters).to_not include other_meter
    end
  end
end
