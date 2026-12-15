# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Like matches a column by a case-sensitive substring.
    class Like < Field
      private

      def match(scope, value)
        scope.where("#{qualified_column(scope)} LIKE ?", "%#{escape_like(value)}%")
      end
    end
  end
end
