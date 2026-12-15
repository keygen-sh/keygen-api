# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe RequestLog, :only_ee, :only_clickhouse, type: :model do
  let(:account) { create(:account, plan: build(:plan, :ent, request_log_retention_duration: rand(1.day..365.days))) }

  before { Current.account = account }

  it_behaves_like :environmental
  it_behaves_like :accountable

  describe 'search' do
    subject { described_class.for_account(account) }

    describe '.search' do
      let!(:get_log)  { create(:request_log, account:, method: 'GET', status: '200') }
      let!(:post_log) { create(:request_log, account:, method: 'POST', status: '201') }
      let!(:head_log) { create(:request_log, account:, method: 'HEAD', status: '404') }

      it 'matches every term by default' do
        expect(subject.search({ method: 'get', status: 200 })).to contain_exactly(get_log)
        expect(subject.search({ method: 'get', status: 201 })).to be_empty
      end

      it 'matches any term for :or' do
        expect(subject.search({ method: 'get', status: 201 }, op: :or)).to contain_exactly(get_log, post_log)
        expect(subject.search({ method: 'get', status: nil }, op: :or)).to contain_exactly(get_log)
      end

      it 'stays within the current scope' do
        create(:request_log, account: create(:account), requestor: nil, resource: nil, method: 'GET', status: '201')

        expect(subject.search({ method: 'get', status: 201 }, op: :or)).to contain_exactly(get_log, post_log)
      end
    end

    describe '.search_id' do
      let!(:log) { create(:request_log, account:, id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }

      before { create(:request_log, account:, id: 'b1d5cfaa-55cb-43d4-ac09-3a2c0e7f0a4f') }

      it 'matches a full or partial id' do
        expect(subject.search_id('a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(log)
        expect(subject.search_id('4B52-8A04')).to contain_exactly(log)
      end
    end

    describe '.search_method' do
      let!(:get_log)  { create(:request_log, account:, method: 'GET') }
      let!(:post_log) { create(:request_log, account:, method: 'POST') }

      it 'matches in any case' do
        expect(subject.search_method('post')).to contain_exactly(post_log)
        expect(subject.search_method('GET')).to contain_exactly(get_log)
      end

      it 'raises for a term that is not a string' do
        [200, %w[GET POST], { eq: 'POST' }].each do |term|
          expect { subject.search_method(term) }
            .to raise_error(Searchable::InvalidTermError, "search query for 'method' must be a string")
        end
      end
    end

    describe '.search_status' do
      let!(:ok_log)        { create(:request_log, account:, status: '200') }
      let!(:not_found_log) { create(:request_log, account:, status: '404') }

      it 'matches a string or an integer' do
        expect(subject.search_status('200')).to contain_exactly(ok_log)
        expect(subject.search_status(404)).to contain_exactly(not_found_log)
      end

      it 'raises for a term that is not a string or an integer' do
        [true, 200.5, [200], { eq: 200 }].each do |term|
          expect { subject.search_status(term) }
            .to raise_error(Searchable::InvalidTermError, "search query for 'status' must be a string or integer")
        end
      end
    end

    describe '.search_url' do
      let!(:log) { create(:request_log, account:, url: '/v1/accounts/test/licenses') }

      it 'matches a case-sensitive substring' do
        expect(subject.search_url('/licenses')).to contain_exactly(log)
        expect(subject.search_url('/LICENSES')).to be_empty
        expect(subject.search_url('/v1/%/licenses')).to be_empty
      end
    end

    describe '.search_ip' do
      let!(:log) { create(:request_log, account:, ip: '192.168.1.1') }

      it 'matches a prefix' do
        expect(subject.search_ip('192.168')).to contain_exactly(log)
        expect(subject.search_ip('168.1')).to be_empty
      end
    end

    describe '.search_requestor' do
      let!(:user_log)    { create(:request_log, account:, requestor_type: 'User', requestor_id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }
      let!(:license_log) { create(:request_log, account:, requestor_type: 'License', requestor_id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }

      it 'matches an id' do
        expect(subject.search_requestor('a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(user_log, license_log)
        expect(subject.search_requestor('a499bb93')).to contain_exactly(user_log, license_log)
      end

      it 'matches a partial id when a log has no requestor' do
        create(:request_log, account:, requestor: nil)

        expect(subject.search_requestor('a499bb93')).to contain_exactly(user_log, license_log)
      end

      it 'matches a type and an id' do
        expect(subject.search_requestor(%w[user a499bb93-9902-4b52-8a04-76944ad7f660])).to contain_exactly(user_log)
        expect(subject.search_requestor({ type: 'license', id: 'a499bb93' })).to contain_exactly(license_log)
        expect(subject.search_requestor({ 'type' => 'License', 'id' => 'a499bb93' })).to contain_exactly(license_log)
      end

      it 'matches the type or the id on its own' do
        expect(subject.search_requestor_type('user')).to contain_exactly(user_log)
        expect(subject.search_requestor_id('a499bb93')).to contain_exactly(user_log, license_log)
      end

      it 'returns none without both a type and an id' do
        [nil, [], %w[user], ['user', nil], { type: 'user' }, { id: 'a499bb93' }, { type: { eq: 'user' }, id: 'a499bb93' }].each do |term|
          expect(subject.search_requestor(term)).to be_empty
        end
      end

      it 'raises for a term that is not a string, array or hash' do
        expect { subject.search_requestor(123) }
          .to raise_error(Searchable::InvalidTermError, "search query for 'requestor' must be a string, array, or hash")
      end

      it 'raises for an id that is too short' do
        expect { subject.search({ requestor: 'a4' }, min_length: 3) }
          .to raise_error(Searchable::InvalidTermError, "search query for 'requestor' is too small (minimum 3 characters)") { |err| expect(err.path).to eq %w[requestor] }

        [%w[user a4], { type: 'user', id: 'a4' }].each do |term|
          expect { subject.search({ requestor: term }, min_length: 3) }
            .to raise_error(Searchable::InvalidTermError, "search query for 'id' is too small (minimum 3 characters)") { |err| expect(err.path).to eq %w[requestor id] }
        end
      end
    end
  end
end
