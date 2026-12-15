# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Association matches an associated record, either exactly by a full uuid,
    # or partially by the start of one or by a substring of its :column. with
    # :exact, the column is also matched by an exact value.
    #
    # the association defaults to the field's name, and :table is the name
    # the association's table is joined as, when it isn't the table's own.
    class Association < Field
      # the term is only ever hex digits and dashes, so it needs no sanitizing
      # before it's quoted into the tsquery
      ID_PREFIX_SQL = "to_tsvector('simple', %s.id::text) @@ to_tsquery('simple', ''' ' || ? || ' ''' || ':*')"

      def initialize(name, column:, association: name, table: nil, exact: false)
        super(name, column:)

        @association = association
        @table       = table
        @exact       = exact
      end

      private

      def match(scope, value)
        return match_id(scope, value) if
          UUID_RE.match?(value)

        joined  = scope.joins(@association)
        table   = table_for(scope)
        matches = joined.where("#{table}.#{column} ILIKE ?", "%#{escape_like(value)}%")
        matches = matches.or(joined.where(table => { column => value })) if @exact
        matches = matches.or(joined.where(format(ID_PREFIX_SQL, table), value)) if UUID_CHAR_RE.match?(value)

        matches
      end

      # match_id matches on the foreign key when the model has it, to skip a join
      def match_id(scope, id)
        reflection = scope.model.reflect_on_association(@association)

        if reflection.belongs_to?
          scope.where(reflection.foreign_key => id)
        else
          scope.joins(@association).where(table_for(scope) => { id: })
        end
      end

      def table_for(scope) = @table || scope.model.reflect_on_association(@association).table_name
    end
  end
end
