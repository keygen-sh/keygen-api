# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe ReconcileMeterCountersWorker do
  it 'should enqueue a job for each account with counters' do
    account = create(:account)

    create(:account) # without counters
    create_list(:meter_counter, 2, account:)

    expect { described_class.new.perform }.to change { ReconcileMeterCounterWorker.jobs.size }.by(1)

    expect(ReconcileMeterCounterWorker.jobs.last).to include('args' => [account.id])
  end
end
