# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Uuid matches an id column, either exactly by a full uuid, or
    # partially by any part of one.
    class Uuid < Field
      private

      def match(scope, value)
        return scope.where(column => value) if
          UUID_RE.match?(value)

        scope.where("#{text_column(scope)} ILIKE ?", "%#{escape_like(value)}%")
      end

      # text_column casts the field's column to text, keeping a null as null
      def text_column(scope)
        if scope.model < ClickhouseRecord
          "toString(#{qualified_column(scope)})" # a cast raises for a null in clickhouse
        else
          "#{qualified_column(scope)}::text"
        end
      end
    end
  end
end
