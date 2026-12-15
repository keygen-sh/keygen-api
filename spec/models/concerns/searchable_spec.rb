# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Searchable, type: :concern do
  let(:account) { create(:account) }

  describe '.included' do
    it 'raises when included outside of ActiveRecord' do
      expect {
        Class.new { include Searchable }
      }.to raise_error(ArgumentError, /cannot be used outside of ActiveRecord model/)
    end
  end

  describe '.searchable' do
    let(:model) do
      Class.new(ApplicationRecord) do
        self.table_name = 'users'

        include Searchable
      end
    end

    it 'raises on an unsupported strategy' do
      expect {
        model.searchable :foo, using: :invalid
      }.to raise_error(ArgumentError, /unsupported search strategy/)
    end

    it 'raises on an unsupported type' do
      expect {
        model.searchable :foo, using: :exact, type: :invalid
      }.to raise_error(ArgumentError, /unsupported search type/)
    end

    it 'raises when both :using and a block are provided' do
      expect {
        model.searchable(:foo, using: :exact) { |_| all }
      }.to raise_error(ArgumentError, /cannot specify both :using and a block/)
    end

    it 'raises when :association is missing :column' do
      expect {
        model.searchable :foo, using: :association
      }.to raise_error(ArgumentError, /column is required/)
    end

    it 'isolates searchable_fields per model' do
      model.searchable :email, using: :ilike

      expect(model.searchable_field?(:email)).to be true
      expect(model.searchable_field?(:nonexistent)).to be false
      expect(Group.searchable_field?(:email)).to be false
    end
  end

  describe 'type validation' do
    let!(:user)    { create(:user, account:, first_name: 'Jane', last_name: 'Doe', email: 'jane@example.com', metadata: { customer_id: 'abc-123' }) }
    let!(:license) { create(:license, account:, key: 'TEST-KEY-123') }

    it 'raises InvalidTermError for non-string values on string fields' do
      expect { User.for_account(account).search_email({ eq: 'jane@example.com' }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'email' must be a string")

      expect { User.for_account(account).search_email(['jane@example.com']) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'email' must be a string")

      expect { User.for_account(account).search_email(123) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'email' must be a string")

      expect { License.for_account(account).search_key({ foo: 'bar' }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'key' must be a string")
    end

    it 'raises InvalidTermError for non-hash values on metadata fields' do
      expect { User.for_account(account).search_metadata(['abc-123']) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'metadata' must be a hash of key-value search terms")

      expect { User.for_account(account).search_metadata(nil) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'metadata' must be a hash of key-value search terms")
    end

    it 'returns none for nil or blank values on scalar fields' do
      expect(User.for_account(account).search_email(nil)).to be_empty
      expect(User.for_account(account).search_email('')).to be_empty
      expect(User.for_account(account).search_email('   ')).to be_empty
      expect(License.for_account(account).search_key(nil)).to be_empty
      expect(License.for_account(account).search_key('')).to be_empty
    end

    it 'returns none for an empty metadata hash' do
      expect(User.for_account(account).search_metadata({})).to be_empty
    end
  end

  describe '.search' do
    let!(:jane) { create(:user, account:, first_name: 'Jane', last_name: 'Doe', email: 'jane@example.com', metadata: { customer_id: 'abc-123' }) }
    let!(:john) { create(:user, account:, first_name: 'John', last_name: 'Smith', email: 'john@example.com') }

    it 'supports AND and OR operations' do
      expect(User.for_account(account).search({ firstName: 'Jane', lastName: 'Doe' }, op: :and))
        .to contain_exactly(jane)

      expect(User.for_account(account).search({ firstName: 'Jane', lastName: 'Smith' }, op: :and))
        .to be_empty

      expect(User.for_account(account).search({ firstName: 'Jane', lastName: 'Smith' }, op: :or))
        .to contain_exactly(jane, john)
    end

    it 'raises UnsupportedOperationError for invalid operations' do
      expect { User.for_account(account).search({ firstName: 'Jane' }, op: :xor) }
        .to raise_error(Searchable::UnsupportedOperationError, "search operation 'XOR' is not supported")
    end

    it 'raises UnsupportedFieldError for unknown fields' do
      expect { User.for_account(account).search({ unknown: 'value' }) }
        .to raise_error(Searchable::UnsupportedFieldError) { |err|
          expect(err.field).to eq(:unknown)
        }
    end

    it 'enforces min_length on scalar string terms' do
      expect { User.for_account(account).search({ firstName: 'Ja' }, min_length: 3) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'firstName' is too small (minimum 3 characters)") { |err|
          expect(err.field).to eq(:first_name)
          expect(err.key).to be_nil
        }
    end

    it 'enforces min_length on nested metadata string terms' do
      expect { User.for_account(account).search({ metadata: { customerId: 'ab' } }, min_length: 3) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'customerId' is too small (minimum 3 characters)") { |err|
          expect(err.field).to eq(:metadata)
          expect(err.key).to eq(:customerId)
        }
    end

    it 'returns none for an empty query' do
      expect(User.for_account(account).search({})).to be_empty
    end
  end
end
