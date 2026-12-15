# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Custom matches a string term with a block, which is run like the
    # body of a scope, i.e. it can call the model's other scopes.
    class Custom < Field
      def initialize(name, &matcher)
        super(name)

        @matcher = matcher
      end

      private

      def match(scope, value) = scope.instance_exec(value, &@matcher)
    end
  end
end
