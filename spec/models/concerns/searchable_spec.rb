# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Searchable, type: :concern do
  let(:account) { create(:account) }

  describe '.searchable' do
    let(:model) do
      Class.new(ApplicationRecord) do
        self.table_name = 'users'

        include Searchable
      end
    end

    it 'defines a search scope for the field' do
      model.searchable :email, using: :ilike

      expect(model).to respond_to(:search_email)
      expect(model.search_fields.keys).to eq %i[email]
    end

    it 'defines search scopes for the type and id of a polymorphic field' do
      model.searchable :resource, using: :polymorphic

      expect(model).to respond_to(:search_resource, :search_resource_type, :search_resource_id)
      expect(model.search_fields.keys).to eq %i[resource resource_type resource_id]
    end

    it 'isolates fields per model' do
      model.searchable :email, using: :ilike

      expect(Group.search_fields).to_not have_key(:email)
    end

    it 'raises on an unsupported strategy' do
      expect { model.searchable :foo, using: :invalid }
        .to raise_error(ArgumentError, /unsupported search strategy/)
    end

    it 'raises on an unsupported option' do
      expect { model.searchable :foo, using: :ilike, colum: :bar }
        .to raise_error(ArgumentError, /unknown keyword: :colum/)
    end

    it 'raises when both :using and a block are given' do
      expect { model.searchable(:foo, using: :exact) { all } }
        .to raise_error(ArgumentError, /cannot use both :using and a block/)
    end

    it 'raises when :association is missing :column' do
      expect { model.searchable :foo, using: :association }
        .to raise_error(ArgumentError, /missing keyword: :column/)
    end
  end

  describe '.search' do
    let!(:jane) { create(:user, account:, first_name: 'Jane', last_name: 'Doe', email: 'jane@keygen.example', metadata: { customer_id: 'abc-123' }) }
    let!(:john) { create(:user, account:, first_name: 'John', last_name: 'Smith', email: 'john@keygen.example') }

    subject { User.for_account(account) }

    it 'matches every term by default' do
      expect(subject.search({ first_name: 'Jane', last_name: 'Doe' })).to contain_exactly(jane)
      expect(subject.search({ first_name: 'Jane', last_name: 'Smith' })).to be_empty
    end

    it 'matches any term for :or' do
      expect(subject.search({ first_name: 'Jane', last_name: 'Smith' }, op: :or)).to contain_exactly(jane, john)
    end

    it 'matches any term for :or across different associations' do
      license = create(:license, account:, owner: jane, name: 'Jane')
      other   = create(:license, account:, policy: create(:policy, account:, name: 'Pro'))

      create(:license, account:)

      expect(License.for_account(account).search({ owner: 'jane@keygen.example', policy: 'Pro' }, op: :or))
        .to contain_exactly(license, other)
    end

    it 'stays within the current scope' do
      create(:user, account: create(:account), first_name: 'Jane', last_name: 'Doe')

      expect(subject.search({ first_name: 'Jane' })).to contain_exactly(jane)
      expect(subject.search({ first_name: 'Jane', last_name: 'Doe' }, op: :or)).to contain_exactly(jane)
    end

    it 'accepts keys in any case' do
      expect(subject.search({ 'firstName' => 'Jane' })).to contain_exactly(jane)
      expect(subject.search({ 'first-name' => 'Jane' })).to contain_exactly(jane)
    end

    it 'collapses keys for the same field into a single term' do
      scope = subject.search({ 'firstName' => 'Jane', 'first_name' => 'John', 'first-name!' => 'John' }, op: :or)

      expect(scope).to contain_exactly(john)
      expect(scope.to_sql).to_not include 'UNION'
    end

    it 'returns none for an empty query' do
      expect(subject.search({})).to be_empty
    end

    it 'raises for an unsupported operation' do
      expect { subject.search({ first_name: 'Jane' }, op: :xor) }
        .to raise_error(Searchable::UnsupportedOperationError) { |err| expect(err.op).to eq :xor }
    end

    it 'raises for an unsupported field' do
      expect { subject.search({ password_digest: 'secret' }) }
        .to raise_error(Searchable::UnsupportedFieldError) { |err| expect(err.field).to eq :password_digest }
    end

    it 'raises for a term of the wrong type' do
      expect { subject.search({ email: { eq: 'jane@keygen.example' } }) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'email' must be a string") { |err| expect(err.path).to eq %w[email] }
    end

    it 'raises for a term that is too short' do
      expect { subject.search({ first_name: 'Ja' }, min_length: 3) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'firstName' is too small (minimum 3 characters)") { |err| expect(err.path).to eq %w[firstName] }
    end

    it 'raises for a metadata term that is too short' do
      expect { subject.search({ metadata: { customer_id: 'ab' } }, min_length: 3) }
        .to raise_error(Searchable::InvalidTermError, "search query for 'customerId' is too small (minimum 3 characters)") { |err| expect(err.path).to eq %w[metadata customerId] }
    end
  end

  describe 'strategies' do
    shared_examples :string_term do |scope|
      it 'returns none for a nil or blank term' do
        expect(subject.public_send(scope, nil)).to be_empty
        expect(subject.public_send(scope, '')).to be_empty
        expect(subject.public_send(scope, '   ')).to be_empty
      end

      it 'raises for a term that is not a string' do
        [1, true, %w[foo], { foo: 'bar' }, :foo].each do |term|
          expect { subject.public_send(scope, term) }.to raise_error(Searchable::InvalidTermError, /must be a string\z/)
        end
      end
    end

    describe ':uuid' do
      let!(:license) { create(:license, account:, id: 'a499bb93-9902-4b52-8a04-76944ad7f660') }
      let!(:other)   { create(:license, account:, id: 'b1d5cfaa-55cb-43d4-ac09-3a2c0e7f0a4f') }

      subject { License.for_account(account) }

      it_behaves_like :string_term, :search_id

      it 'matches a full id' do
        expect(subject.search_id('a499bb93-9902-4b52-8a04-76944ad7f660')).to contain_exactly(license)
      end

      it 'matches a partial id' do
        expect(subject.search_id('a499bb93')).to contain_exactly(license)
        expect(subject.search_id('4B52-8A04')).to contain_exactly(license)
      end

      it 'matches wildcards literally' do
        expect(subject.search_id('a499bb93%')).to be_empty
        expect(subject.search_id('____bb93')).to be_empty
      end
    end

    describe ':exact' do
      let!(:license) { create(:license, account:, key: 'TEST-KEY-123') }

      subject { License.for_account(account) }

      it_behaves_like :string_term, :search_key

      it 'matches an exact value' do
        expect(subject.search_key('TEST-KEY-123')).to contain_exactly(license)
        expect(subject.search_key('TEST-KEY')).to be_empty
        expect(subject.search_key('test-key-123')).to be_empty
      end
    end

    describe ':ilike' do
      let!(:license) { create(:license, account:, name: '100% Enterprise_License') }

      subject { License.for_account(account) }

      it_behaves_like :string_term, :search_name

      it 'matches a case-insensitive substring' do
        expect(subject.search_name('enterprise')).to contain_exactly(license)
        expect(subject.search_name('Starter')).to be_empty
      end

      it 'matches wildcards literally' do
        expect(subject.search_name('100%')).to contain_exactly(license)
        expect(subject.search_name('100_')).to be_empty
        expect(subject.search_name('Ent%License')).to be_empty
      end
    end

    describe ':metadata' do
      let!(:license) { create(:license, account:, metadata: { customer_id: '1624214616', seats: 5, trial: true, tags: %w[foo bar], plan: { name: 'pro', tier: 2 } }) }
      let!(:other)   { create(:license, account:, metadata: { customer_id: 'abc-123' }) }

      subject { License.for_account(account) }

      it 'matches a key-value' do
        expect(subject.search_metadata({ customer_id: '1624214616' })).to contain_exactly(license)
        expect(subject.search_metadata({ customer_id: '162421' })).to be_empty
      end

      it 'matches every key-value' do
        expect(subject.search_metadata({ customer_id: '1624214616', seats: 5 })).to contain_exactly(license)
        expect(subject.search_metadata({ customer_id: 'abc-123', seats: 5 })).to be_empty
      end

      it 'matches keys in any case' do
        expect(subject.search_metadata({ 'customerId' => 'abc-123' })).to contain_exactly(other)
      end

      it 'matches a string as the scalar it represents' do
        expect(subject.search_metadata({ seats: '5' })).to contain_exactly(license)
        expect(subject.search_metadata({ trial: 'true' })).to contain_exactly(license)
        expect(subject.search_metadata({ seats: "5\n" })).to be_empty
      end

      it 'matches a contained array or object' do
        expect(subject.search_metadata({ tags: %w[bar] })).to contain_exactly(license)
        expect(subject.search_metadata({ tags: %w[baz] })).to be_empty
        expect(subject.search_metadata({ plan: { name: 'pro' } })).to contain_exactly(license)
        expect(subject.search_metadata({ plan: { name: 'free' } })).to be_empty
      end

      it 'returns none for an empty hash' do
        expect(subject.search_metadata({})).to be_empty
      end

      it 'raises for a term that is not a hash' do
        [nil, 'foo', 1, %w[foo]].each do |term|
          expect { subject.search_metadata(term) }
            .to raise_error(Searchable::InvalidTermError, "search query for 'metadata' must be a hash of key-value search terms")
        end
      end

      it 'raises for a nested string that is too short' do
        [{ tags: %w[foo ba] }, { plan: { name: 'pr' } }, { plan: { tiers: [{ name: 'pr' }] } }].each do |term|
          expect { subject.search({ metadata: term }, min_length: 3) }
            .to raise_error(Searchable::InvalidTermError, /is too small/) { |err| expect(err.path).to eq ['metadata', term.keys.first.to_s] }
        end

        expect { subject.search({ metadata: { tags: %w[foo bar], seats: 5 } }, min_length: 3) }.to_not raise_error
      end
    end

    describe ':association' do
      let(:product)  { create(:product, account:, id: 'c0ffee00-0000-4000-8000-000000000001', name: 'Halo') }
      let(:policy)   { create(:policy, account:, product:, id: 'deadbeef-0000-4000-8000-000000000002', name: 'Premium') }
      let(:owner)    { create(:user, account:, id: 'f00dface-0000-4000-8000-000000000003', email: 'owner@keygen.example') }
      let(:licensee) { create(:user, account:, email: 'licensee@keygen.example') }

      let!(:license) { create(:license, account:, policy:, owner:) }
      let!(:other)   { create(:license, account:) }

      before { create(:license_user, account:, license:, user: licensee) }

      subject { License.for_account(account) }

      it_behaves_like :string_term, :search_policy

      it 'matches a full id' do
        expect(subject.search_policy(policy.id)).to contain_exactly(license)
        expect(subject.search_owner(owner.id)).to contain_exactly(license)
        expect(subject.search_user(licensee.id)).to contain_exactly(license)
        expect(subject.search_product(product.id)).to contain_exactly(license)
      end

      it 'matches the start of an id' do
        expect(subject.search_policy('deadbeef')).to contain_exactly(license)
        expect(subject.search_owner('f00dface-0000')).to contain_exactly(license)
        expect(subject.search_product('c0ffee00')).to contain_exactly(license)
      end

      it 'matches a substring of the column' do
        expect(subject.search_policy('premium')).to contain_exactly(license)
        expect(subject.search_product('hal')).to contain_exactly(license)
        expect(subject.search_owner('OWNER@')).to contain_exactly(license)
        expect(subject.search_user('licensee@keygen')).to contain_exactly(license)
        expect(subject.search_policy('starter')).to be_empty
      end

      it 'matches wildcards literally' do
        expect(subject.search_policy('Prem%')).to be_empty
        expect(subject.search_policy('Pre_ium')).to be_empty
      end

      it 'matches through another association' do
        machine = create(:machine, account:, license:, owner:)

        create(:machine, account:, license: other)

        expect(Machine.for_account(account).search_product(product.id)).to contain_exactly(machine)
        expect(Machine.for_account(account).search_product('c0ffee00')).to contain_exactly(machine)
        expect(Machine.for_account(account).search_product('halo')).to contain_exactly(machine)
        expect(Machine.for_account(account).search_owner(owner.id)).to contain_exactly(machine)
        expect(Machine.for_account(account).search_license(license.id)).to contain_exactly(machine)
      end
    end

    describe 'block' do
      let!(:jane) { create(:user, account:, first_name: 'Jane', last_name: 'Doe') }
      let!(:john) { create(:user, account:, first_name: 'John', last_name: 'Doe') }

      subject { User.for_account(account) }

      it_behaves_like :string_term, :search_full_name

      it 'matches with the block' do
        expect(subject.search_full_name('Jane Doe')).to contain_exactly(jane)
        expect(subject.search_full_name('Jane')).to be_empty
        expect(subject.search_name('john doe')).to contain_exactly(john)
      end
    end
  end
end
