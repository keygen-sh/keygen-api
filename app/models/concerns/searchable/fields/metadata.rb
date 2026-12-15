# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Metadata matches a jsonb column by a hash of key-values, where a record
    # must contain every key-value to match. values can be any json value,
    # including nested objects and arrays, which match when contained by
    # the record's value.
    class Metadata < Field
      def types = [Hash]

      def search(scope, terms, min_length: nil)
        raise type_error unless
          terms.is_a?(Hash)

        terms.each do |key, value|
          raise length_error(min_length, key: key.to_s.camelize(:lower)) if
            too_short?(value, min_length)
        end

        return scope.none if
          terms.empty?

        terms.reduce(scope) do |scope, (key, value)|
          key = key.to_s.underscore.parameterize(separator: '_')

          scope.where("#{qualified_column(scope)} @> ?", { key => value }.to_json)
               .or(
                 scope.where("#{qualified_column(scope)} @> ?", { key => cast(value) }.to_json),
               )
        end
      end

      private

      def expectation = 'a hash of key-value search terms'

      # too_short? also checks the strings nested in an array or object
      def too_short?(value, min_length)
        case value
        in Array then value.any? { too_short?(it, min_length) }
        in Hash  then value.values.any? { too_short?(it, min_length) }
        else          super
        end
      end

      # values in a querystring are always strings, so we match a string
      # both as-is and as the scalar it may represent
      def cast(value)
        case value
        when 'true'         then true
        when 'false'        then false
        when 'null'         then nil
        when /\A\d+\z/      then value.to_i
        when /\A\d+\.\d+\z/ then value.to_f
        else                     value
        end
      end
    end
  end
end
