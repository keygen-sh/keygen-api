# frozen_string_literal: true

module Searchable
  ##
  # Field is a searchable field of a model. it checks that a search term
  # is something the field can be searched by, and then narrows a scope
  # to the records matching the term.
  #
  # subclasses define how a term is matched by implementing #match.
  class Field
    attr_reader :name,
                :column

    def initialize(name, column: name)
      @name   = name.to_sym
      @column = column.to_sym
    end

    # label is the field's name as known to api consumers
    def label = name.to_s.camelize(:lower)

    # types are the classes of term that the field can be searched by
    def types = [String]

    # subfields are any other fields that the field makes searchable
    def subfields = []

    ##
    # search narrows scope to the records matching term. it raises an
    # InvalidTermError when the term is the wrong type, or when it is
    # a string shorter than min_length.
    def search(scope, term, min_length: nil)
      return scope.none if
        term.nil?

      raise type_error unless
        types.any? { term.is_a?(it) }

      raise length_error(min_length) if
        too_short?(term, min_length)

      value = term.to_s
      return scope.none if
        value.blank?

      match(scope, value)
    end

    private

    def match(scope, value) = raise NotImplementedError, "#{self.class.name} must implement #match"

    def too_short?(term, min_length)
      min_length && term.is_a?(String) && term.size < min_length
    end

    def type_error
      InvalidTermError.new("search query for '#{label}' must be #{expectation}", path: [label])
    end

    # length_error is for a term that is too short, or for the key of a
    # nested term that is, e.g. a metadata key
    def length_error(min_length, key: nil)
      InvalidTermError.new(
        "search query for '#{key || label}' is too small (minimum #{min_length} characters)",
        path: [label, *key],
      )
    end

    # expectation describes the types of term the field accepts, e.g. "a string or integer"
    def expectation
      names = types.map { it.name.downcase }.to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')

      "#{names.start_with?(/[aeiou]/) ? 'an' : 'a'} #{names}"
    end

    # qualified_column is the field's column as a quoted sql identifier
    def qualified_column(scope)
      "#{scope.quoted_table_name}.#{scope.model.adapter_class.quote_column_name(column)}"
    end

    # escape_like escapes the wildcards in a value used in a like pattern
    def escape_like(value) = ActiveRecord::Base.sanitize_sql_like(value)
  end
end
