# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Prefix matches a column by a case-insensitive prefix.
    class Prefix < Field
      private

      def match(scope, value)
        scope.where("#{qualified_column(scope)} ILIKE ?", "#{escape_like(value)}%")
      end
    end
  end
end
