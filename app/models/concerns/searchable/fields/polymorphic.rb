# frozen_string_literal: true

module Searchable
  module Fields
    ##
    # Polymorphic matches a polymorphic association's <name>_type and <name>_id
    # columns by an id, a [type, id] pair or a { type:, id: } hash. the type
    # can be given in any case, e.g. license, and the id may be partial.
    #
    # the type and id columns are also made searchable on their own, as
    # <name>_type and <name>_id.
    class Polymorphic < Field
      def initialize(name)
        super

        @type = Exact.new(:"#{name}_type", transform: -> { it.underscore.classify })
        @id   = Uuid.new(:"#{name}_id")
      end

      def types     = [String, Array, Hash]
      def subfields = [@type, @id]

      def search(scope, term, min_length: nil)
        case term
        in nil
          scope.none
        in String => id
          raise length_error(min_length) if
            too_short?(id, min_length)

          @id.search(scope, id)
        in [String => type, String => id]
          raise length_error(min_length, key: 'id') if
            too_short?(id, min_length)

          @id.search(@type.search(scope, type), id)
        in Hash
          search(scope, term.symbolize_keys.values_at(:type, :id), min_length:)
        in Array
          scope.none # i.e. it isn't a type and an id
        else
          raise type_error
        end
      end
    end
  end
end
