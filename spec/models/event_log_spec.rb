# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe EventLog, :only_ee, :only_clickhouse, type: :model do
  let(:account) { create(:account, plan: build(:plan, :ent, event_log_retention_duration: rand(1.day..365.days))) }

  before { Current.account = account }

  it_behaves_like :environmental
  it_behaves_like :accountable

  describe 'search' do
    let!(:event_log) { create(:event_log, account:, request_log_id: 'a499bb93-9902-4b52-8a04-76944ad7f660', whodunnit_type: 'User', whodunnit_id: 'b1d5cfaa-55cb-43d4-ac09-3a2c0e7f0a4f') }
    let!(:other)     { create(:event_log, account:, request_log_id: 'c0ffee00-0000-4000-8000-000000000001') }

    subject { described_class.for_account(account) }

    it 'matches a request by a full or partial id' do
      expect(subject.search_request('a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(event_log)
      expect(subject.search_request('a499bb93')).to contain_exactly(event_log)
    end

    it 'matches a whodunnit' do
      expect(subject.search_whodunnit('b1d5cfaa')).to contain_exactly(event_log)
      expect(subject.search_whodunnit({ type: 'user', id: 'b1d5cfaa' })).to contain_exactly(event_log)
      expect(subject.search_whodunnit({ type: 'license', id: 'b1d5cfaa' })).to be_empty
    end

    it 'matches any term for :or' do
      expect(subject.search({ request: 'c0ffee00', whodunnit: 'b1d5cfaa' }, op: :or)).to contain_exactly(event_log, other)
    end
  end
end
