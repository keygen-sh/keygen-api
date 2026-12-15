# frozen_string_literal: true

##
# Searchable makes a model searchable by a declared set of fields.
#
#   class License < ApplicationRecord
#     include Searchable
#
#     searchable :id,       using: :uuid
#     searchable :name,     using: :ilike
#     searchable :metadata, using: :metadata
#     searchable :policy,   using: :association, column: :name
#   end
#
# each field defines a search_<name> scope, and fields can be searched
# together with .search:
#
#   License.search_name('acme')
#   License.search({ name: 'acme', policy: 'pro' }, op: :or)
#
# search terms usually come straight from a request, so a field checks the
# type of its term before building a query, raising an InvalidTermError
# for e.g. a hash given to a field that is matched by a string.
module Searchable
  extend ActiveSupport::Concern

  OPERATIONS = %i[and or].freeze
  STRATEGIES = {
    uuid:        Fields::Uuid,        # a full or partial id
    exact:       Fields::Exact,       # an exact value
    ilike:       Fields::Ilike,       # a case-insensitive substring
    like:        Fields::Like,        # a case-sensitive substring
    prefix:      Fields::Prefix,      # a case-insensitive prefix
    metadata:    Fields::Metadata,    # a hash of metadata key-values
    polymorphic: Fields::Polymorphic, # an id, a [type, id] pair or a { type:, id: } hash
    association: Fields::Association, # an associated record's id or column
  }.freeze

  class Error < StandardError; end

  class UnsupportedOperationError < Error
    attr_reader :op

    def initialize(op)
      @op = op

      super("search operation '#{op}' is not supported")
    end
  end

  class UnsupportedFieldError < Error
    attr_reader :field

    def initialize(field)
      @field = field

      super("search query '#{field}' is not supported")
    end
  end

  class InvalidTermError < Error
    # path locates the invalid term in a query, e.g. %w[metadata customerId]
    attr_reader :path

    def initialize(message, path:)
      @path = path

      super(message)
    end
  end

  included do
    class_attribute :search_fields, instance_accessor: false, instance_predicate: false, default: {}.freeze
  end

  class_methods do
    ##
    # searchable declares a searchable field and defines a search_<name>
    # scope for it. the field is matched :using one of the STRATEGIES, or
    # by a block, which is run like a scope body and given a string term.
    #
    # any other options are given to the strategy, e.g. :column.
    def searchable(name, using: nil, **options, &block)
      raise ArgumentError, 'cannot use both :using and a block' if
        using && block

      field = if block
                Fields::Custom.new(name, **options, &block)
              else
                strategy = STRATEGIES.fetch(using) { raise ArgumentError, "unsupported search strategy: #{using.inspect}" }

                strategy.new(name, **options)
              end

      [field, *field.subfields].each { define_search_field(it) }
    end

    ##
    # search narrows the current scope to the records that match a query,
    # i.e. a hash of search terms keyed by field. records match every
    # term for :and, and at least one term for :or.
    #
    # string terms must be at least :min_length characters, when given.
    def search(query, op: :and, min_length: nil)
      raise UnsupportedOperationError, op unless
        OPERATIONS.include?(op)

      scopes = search_terms_for(query).map do |name, term|
        field = search_fields.fetch(name) { raise UnsupportedFieldError, name }

        field.search(all, term, min_length:)
      end

      return none if
        scopes.empty?

      case op
      when :and
        scopes.reduce(:merge)
      when :or
        # scopes may join different tables in postgres, so we use a union
        # rather than an or. clickhouse rejects the bare union we generate,
        # but its scopes never join, so we use an or.
        if self < ClickhouseRecord
          scopes.reduce(:or)
        else
          scopes.reduce(:union)
        end
      end
    end

    private

    def define_search_field(field)
      self.search_fields = search_fields.merge(field.name => field).freeze

      scope :"search_#{field.name}", -> (term) { field.search(self, term) }
    end

    # search_terms_for keys a query's terms by field name. keys may be in
    # any case, e.g. firstName, and keys for the same field collapse into
    # a single term, so that a query never has more terms than fields.
    def search_terms_for(query)
      query.to_h do |key, term|
        [key.to_s.underscore.parameterize(separator: '_').to_sym, term]
      end
    end
  end
end
