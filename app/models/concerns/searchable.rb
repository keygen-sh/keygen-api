# frozen_string_literal: true

module Searchable
  extend ActiveSupport::Concern

  SEARCH_OPERATIONS = %i[AND OR].freeze

  TYPES = {
    string:  [String, Symbol],
    integer: [Integer],
    number:  [Numeric],
    boolean: [TrueClass, FalseClass],
    array:   [Array],
    hash:    [Hash],
  }.freeze

  STRATEGIES = %i[
    uuid
    exact
    ilike
    like
    prefix
    metadata
    polymorphic
    association
  ].freeze

  DEFAULT_TYPES = {
    uuid:        %i[string],
    exact:       %i[string],
    ilike:       %i[string],
    like:        %i[string],
    prefix:      %i[string],
    metadata:    %i[hash],
    polymorphic: %i[string array hash],
    association: %i[string],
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

      super("search query '#{field.to_s.camelize(:lower)}' is not supported")
    end
  end

  class InvalidTermError < Error
    attr_reader :field,
                :key

    def initialize(message, field:, key: nil)
      @field = field
      @key   = key

      super(message)
    end
  end

  Field = Data.define(:name, :strategy, :types, :allow_nil, :column, :transform, :options, :handler) do
    def label = name.to_s.camelize(:lower)

    def validate!(term, min_length: nil)
      if term.nil?
        return if
          allow_nil

        raise InvalidTermError.new(type_error_message, field: name)
      end

      unless valid_type?(term)
        raise InvalidTermError.new(type_error_message, field: name)
      end

      validate_min_length!(term, min_length) if
        min_length.present?
    end

    def valid_type?(term)
      types.any? do |type|
        TYPES.fetch(type).any? { term.is_a?(it) }
      end
    end

    def coerce(term)
      value = case term
              when Symbol, Numeric
                term.to_s
              else
                term
              end

      case transform
      when Symbol
        value.public_send(transform)
      when Proc
        transform.call(value)
      else
        value
      end
    end

    private

    def validate_min_length!(term, min_length)
      case
      when strategy == :metadata && term.is_a?(Hash)
        if (key, _ = term.find { |_, v| v.is_a?(String) && v.size < min_length })
          raise InvalidTermError.new(
            "search query for '#{key.to_s.camelize(:lower)}' is too small (minimum #{min_length} characters)",
            field: name,
            key:,
          )
        end
      when term.is_a?(String) || term.is_a?(Symbol)
        if term.to_s.size < min_length
          raise InvalidTermError.new(
            "search query for '#{label}' is too small (minimum #{min_length} characters)",
            field: name,
          )
        end
      end
    end

    def type_error_message
      return "search query for '#{label}' must be a hash of key-value search terms" if
        strategy == :metadata

      expected = types.map(&:to_s).to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')
      article  = expected.start_with?(/[aeiou]/i) ? 'an' : 'a'

      "search query for '#{label}' must be #{article} #{expected}"
    end
  end

  included do
    raise ArgumentError, "cannot be used outside of ActiveRecord model (got #{ancestors})" unless
      self < ::ActiveRecord::Base

    class_attribute :searchable_fields, instance_writer: false, default: {}.freeze

    scope :search, -> (query, op: :and, min_length: nil) {
      op = op.to_s.upcase.to_sym

      raise UnsupportedOperationError, op unless
        SEARCH_OPERATIONS.include?(op)

      return none if
        query.blank?

      raise ArgumentError, "query must be a Hash (got #{query.class})" unless
        query.is_a?(Hash)

      base_scope    = all
      search_scopes = query.map do |key, value|
        attribute = key.to_s.underscore.parameterize(separator: '_').to_sym
        field     = searchable_fields[attribute]

        raise UnsupportedFieldError, attribute if
          field.nil?

        field.validate!(value, min_length:)

        base_scope.public_send(:"search_#{attribute}", value)
      end

      search_scopes.reduce do |res, scp|
        case op
        when :AND then res.merge(scp)
        when :OR  then res.union(scp)
        else           res.none
        end
      end
    }
  end

  class_methods do
    def searchable_field?(name) = searchable_fields.key?(name.to_sym)

    ##
    # searchable declares a searchable field and defines a type-validated
    # `search_<name>` scope on the model.
    #
    # Supported strategies (:using):
    #   :uuid        - exact UUID match or partial ILIKE on text cast
    #   :exact       - exact equality match (supports :transform)
    #   :ilike       - case-insensitive substring match
    #   :like        - case-sensitive substring match
    #   :prefix      - case-insensitive prefix match
    #   :metadata    - JSONB containment match with string/scalar type-casting
    #   :polymorphic - polymorphic (type, id), [type, id], { type:, id: }, or id match
    #   :association - association UUID / ILIKE / TSV match
    #
    # Alternatively, pass a block to define custom search behavior with automatic
    # type validation and blank/nil handling.
    def searchable(name, using: nil, type: nil, allow_nil: nil, column: nil, transform: nil, **options, &block)
      if block.present?
        raise ArgumentError, 'cannot specify both :using and a block' if
          using.present?

        strategy = :custom
        types    = Array(type || :string).map(&:to_sym)
      else
        raise ArgumentError, "unsupported search strategy: #{using.inspect}" unless
          STRATEGIES.include?(using)

        raise ArgumentError, 'column is required for association search' if
          using == :association && column.nil?

        strategy = using
        types    = Array(type || DEFAULT_TYPES.fetch(strategy)).map(&:to_sym)
      end

      if (invalid = types - TYPES.keys).any?
        raise ArgumentError, "unsupported search type: #{invalid.map(&:inspect).join(', ')}"
      end

      field = Field.new(
        name:      name.to_sym,
        strategy:,
        types:     types.freeze,
        allow_nil: allow_nil.nil? ? strategy != :metadata : allow_nil,
        column:    (column || name).to_sym,
        transform:,
        options:   options.freeze,
        handler:   block,
      )

      self.searchable_fields = searchable_fields.merge(field.name => field).freeze

      scope :"search_#{field.name}", build_search_scope(field)
    end

    private

    def clickhouse? = self < ClickhouseRecord

    def build_search_scope(field)
      case field.strategy
      when :uuid        then build_uuid_scope(field)
      when :exact       then build_exact_scope(field)
      when :ilike       then build_ilike_scope(field)
      when :like        then build_like_scope(field)
      when :prefix      then build_prefix_scope(field)
      when :metadata    then build_metadata_scope(field)
      when :polymorphic then build_polymorphic_scope(field)
      when :association then build_association_scope(field)
      when :custom      then build_custom_scope(field)
      end
    end

    def build_scalar_scope(field, handler)
      -> (term) {
        field.validate!(term)
        return none if
          term != false && term.blank?

        value = field.coerce(term)
        return none if
          value != false && value.blank?

        instance_exec(value, &handler)
      }
    end

    def build_uuid_scope(field)
      clickhouse = clickhouse?

      build_scalar_scope(field, -> (value) {
        if UUID_RE.match?(value)
          where(field.column => value)
        elsif clickhouse
          where("ilike(#{field.column}::String, ?)", "%#{sanitize_sql_like(value)}%")
        else
          where("#{table_name}.#{field.column}::text ILIKE ?", "%#{sanitize_sql_like(value)}%")
        end
      })
    end

    def build_exact_scope(field)
      build_scalar_scope(field, -> (value) {
        where(field.column => value)
      })
    end

    def build_ilike_scope(field)
      clickhouse = clickhouse?

      build_scalar_scope(field, -> (value) {
        if clickhouse
          where("ilike(#{field.column}, ?)", "%#{sanitize_sql_like(value)}%")
        else
          where("#{table_name}.#{field.column} ILIKE ?", "%#{sanitize_sql_like(value)}%")
        end
      })
    end

    def build_like_scope(field)
      clickhouse = clickhouse?

      build_scalar_scope(field, -> (value) {
        if clickhouse
          where("like(#{field.column}, ?)", "%#{sanitize_sql_like(value)}%")
        else
          where("#{table_name}.#{field.column} LIKE ?", "%#{sanitize_sql_like(value)}%")
        end
      })
    end

    def build_prefix_scope(field)
      clickhouse = clickhouse?

      build_scalar_scope(field, -> (value) {
        if clickhouse
          where("ilike(#{field.column}, ?)", "#{sanitize_sql_like(value)}%")
        else
          where("#{table_name}.#{field.column} ILIKE ?", "#{sanitize_sql_like(value)}%")
        end
      })
    end

    def build_metadata_scope(field)
      -> (terms) {
        field.validate!(terms)
        return none if
          terms.blank?

        column = connection.quote_column_name(field.column)

        terms.reduce(self) do |scope, (key, value)|
          search_key       = key.to_s.underscore.parameterize(separator: '_')
          before_type_cast = { search_key => value }
          after_type_cast  =
            case value
            when 'true'
              { search_key => true }
            when 'false'
              { search_key => false }
            when 'null'
              { search_key => nil }
            when /^\d+$/
              { search_key => value.to_i }
            when /^\d+\.\d+$/
              { search_key => value.to_f }
            else
              { search_key => value }
            end

          scope.where("#{quoted_table_name}.#{column} @> ?", before_type_cast.to_json)
            .or(
              scope.where("#{quoted_table_name}.#{column} @> ?", after_type_cast.to_json),
            )
        end
      }
    end

    def build_polymorphic_scope(field)
      type_scope = :"search_#{field.name}_type"
      id_scope   = :"search_#{field.name}_id"

      -> (*terms) {
        case terms
        in [] | [nil]
          none
        in [term]
          field.validate!(term)

          case term
          in Hash => params
            type, id = params.symbolize_keys.values_at(:type, :id)
            return none unless
              (type in String | Symbol) && id.is_a?(String)

            public_send(type_scope, type).public_send(id_scope, id)
          in [String | Symbol => type, String => id]
            public_send(type_scope, type).public_send(id_scope, id)
          in String | Symbol => id
            public_send(id_scope, id)
          else
            none
          end
        in [String | Symbol => type, String => id]
          public_send(type_scope, type).public_send(id_scope, id)
        else
          none
        end
      }
    end

    def build_association_scope(field)
      assoc       = field.options.fetch(:association, field.name)
      foreign_key = field.options[:foreign_key]
      by_id       = field.options[:by_id]
      exact       = field.options.fetch(:exact, false)
      table_opt   = field.options[:table]
      col         = field.column

      build_scalar_scope(field, -> (value) {
        if UUID_RE.match?(value)
          if by_id.present?
            instance_exec(value, &by_id)
          elsif foreign_key.present?
            where(foreign_key => value)
          else
            joins(assoc).where(assoc => { id: value })
          end
        else
          table = table_opt || reflect_on_association(assoc)&.table_name || assoc

          scope = if exact
                    joins(assoc).where(table => { col => value })
                                .or(
                                  joins(assoc).where("#{table}.#{col} ILIKE ?", "%#{sanitize_sql_like(value)}%"),
                                )
                  else
                    joins(assoc).where("#{table}.#{col} ILIKE ?", "%#{sanitize_sql_like(value)}%")
                  end

          if UUID_CHAR_RE.match?(value)
            scope.or(
              joins(assoc).where(<<~SQL.squish, value.gsub(SANITIZE_TSV_RE, ' '))
                to_tsvector('simple', #{table}.id::text)
                @@
                to_tsquery(
                  'simple',
                  ''' ' ||
                  ?     ||
                  ' ''' ||
                  ':*'
                )
              SQL
            )
          else
            scope
          end
        end
      })
    end

    def build_custom_scope(field)
      build_scalar_scope(field, field.handler)
    end
  end
end
