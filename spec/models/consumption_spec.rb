# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Consumption, :only_ee, :only_clickhouse, type: :model do
  let(:account) { create(:account) }

  before { Current.account = account }

  it_behaves_like :environmental
  it_behaves_like :accountable

  it 'should roll up consumptions per license and meter' do
    license = create(:license, account:)
    other   = create(:license, account:)
    meter_a = create(:meter, account:)
    meter_b = create(:meter, account:)

    create_list(:consumption, 3, account:, license:, meter: meter_a, amount: 5)
    create(:consumption, account:, license:, meter: meter_a, amount: 2, created_at: 3.days.ago)
    create(:consumption, account:, license:, meter: meter_b, amount: 7)
    create(:consumption, account:, license: other, meter: meter_a, amount: 100)

    totals = ConsumptionRollup.totals(account_id: account.id, license_id: license.id, meter_ids: [meter_a.id, meter_b.id])

    expect(totals).to eq meter_a.id => 17, meter_b.id => 7
  end

  it 'should omit meters without consumptions from totals' do
    license = create(:license, account:)
    meter   = create(:meter, account:)

    expect(ConsumptionRollup.totals(account_id: account.id, license_id: license.id, meter_ids: [meter.id])).to eq({})
  end
end
