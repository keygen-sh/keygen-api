# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe RequestLog, :only_ee, :only_clickhouse, type: :model do
  let(:account) { create(:account, plan: build(:plan, :ent, request_log_retention_duration: rand(1.day..365.days))) }

  before { Current.account = account }

  it_behaves_like :environmental
  it_behaves_like :accountable

  describe '.search_method' do
    let!(:get_log)  { create(:request_log, account:, method: 'GET') }
    let!(:post_log) { create(:request_log, account:, method: 'POST') }

    it 'matches a string case-insensitively' do
      expect(described_class.for_account(account).search_method('post')).to contain_exactly(post_log)
      expect(described_class.for_account(account).search_method('GET')).to contain_exactly(get_log)
    end

    it 'matches a symbol' do
      expect(described_class.for_account(account).search_method(:post)).to contain_exactly(post_log)
    end

    it 'returns none for nil or blank values' do
      expect(described_class.for_account(account).search_method(nil)).to be_empty
      expect(described_class.for_account(account).search_method('')).to be_empty
      expect(described_class.for_account(account).search_method('   ')).to be_empty
    end

    it 'raises InvalidTermError for non-string values' do
      expect { described_class.for_account(account).search_method({ eq: 'POST' }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'method' must be a string")

      expect { described_class.for_account(account).search_method(%w[GET POST]) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'method' must be a string")

      expect { described_class.for_account(account).search_method(200) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'method' must be a string")
    end
  end

  describe '.search_status' do
    let!(:ok_log)        { create(:request_log, account:, status: '200') }
    let!(:not_found_log) { create(:request_log, account:, status: '404') }

    it 'matches a string or integer' do
      expect(described_class.for_account(account).search_status('200')).to contain_exactly(ok_log)
      expect(described_class.for_account(account).search_status(404)).to contain_exactly(not_found_log)
    end

    it 'returns none for nil or blank values' do
      expect(described_class.for_account(account).search_status(nil)).to be_empty
      expect(described_class.for_account(account).search_status('')).to be_empty
    end

    it 'raises InvalidTermError for invalid types' do
      expect { described_class.for_account(account).search_status({ eq: 200 }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'status' must be a string or integer")

      expect { described_class.for_account(account).search_status([200]) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'status' must be a string or integer")
    end
  end

  describe '.search_url' do
    let!(:log) { create(:request_log, account:, url: '/v1/accounts/test/licenses') }

    it 'matches a partial string' do
      expect(described_class.for_account(account).search_url('/licenses')).to contain_exactly(log)
    end

    it 'returns none for nil or blank values' do
      expect(described_class.for_account(account).search_url(nil)).to be_empty
      expect(described_class.for_account(account).search_url('')).to be_empty
    end

    it 'raises InvalidTermError for non-string values' do
      expect { described_class.for_account(account).search_url({ foo: 'bar' }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'url' must be a string")

      expect { described_class.for_account(account).search_url(['/licenses']) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'url' must be a string")
    end
  end

  describe '.search_ip' do
    let!(:log) { create(:request_log, account:, ip: '192.168.1.1') }

    it 'matches a prefix string' do
      expect(described_class.for_account(account).search_ip('192.168')).to contain_exactly(log)
    end

    it 'returns none for nil or blank values' do
      expect(described_class.for_account(account).search_ip(nil)).to be_empty
      expect(described_class.for_account(account).search_ip('')).to be_empty
    end

    it 'raises InvalidTermError for non-string values' do
      expect { described_class.for_account(account).search_ip({ foo: 'bar' }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'ip' must be a string")
    end
  end

  describe '.search_requestor' do
    let!(:user_log)    { create(:request_log, account:, requestor_type: 'User', requestor_id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }
    let!(:license_log) { create(:request_log, account:, requestor_type: 'License', requestor_id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }

    it 'matches string, array, hash, and two-argument forms' do
      expect(described_class.for_account(account).search_requestor('a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(user_log, license_log)
      expect(described_class.for_account(account).search_requestor(%w[user a499bb93-9902-4b52-8a04-76944ad7f660])).to contain_exactly(user_log)
      expect(described_class.for_account(account).search_requestor({ type: 'license', id: 'a499bb93-9902-4b52-8a04-76944ad7f660' })).to contain_exactly(license_log)
      expect(described_class.for_account(account).search_requestor(:user, 'a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(user_log)
    end

    it 'returns none for nil or hashes missing keys' do
      expect(described_class.for_account(account).search_requestor(nil)).to be_empty
      expect(described_class.for_account(account).search_requestor({ foo: 'bar' })).to be_empty
    end

    it 'raises InvalidTermError for invalid types' do
      expect { described_class.for_account(account).search_requestor(123) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'requestor' must be a string, array, or hash")
    end
  end
end
