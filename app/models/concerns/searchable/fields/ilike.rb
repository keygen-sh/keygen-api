# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Ilike matches a column by a case-insensitive substring.
    class Ilike < Field
      private

      def match(scope, value)
        scope.where("#{qualified_column(scope)} ILIKE ?", "%#{escape_like(value)}%")
      end
    end
  end
end
