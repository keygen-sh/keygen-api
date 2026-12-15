# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Exact matches a column by an exact value. the value can be normalized
    # with :transform before it's matched, e.g. to upcase it, and :accepts
    # widens the types of term that are accepted, which are then matched
    # as a string.
    class Exact < Field
      attr_reader :types

      def initialize(name, column: name, accepts: [String], transform: :itself)
        super(name, column:)

        @types     = accepts
        @transform = transform.to_proc
      end

      private

      def match(scope, value) = scope.where(column => @transform.call(value))
    end
  end
end
