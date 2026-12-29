# frozen_string_literal: true

class Consumption < ClickhouseRecord
  self.primary_key = 'id' # for associations

  class Error < StandardError
    attr_reader :index

    def initialize(message, index:)
      @index = index

      super(message)
    end
  end

  class MeterNotFoundError < Error; end
  class LimitExceededError < Error; end
  class ContentionError < StandardError; end

  include Keygen::EE::ProtectedClass[entitlements: %i[meters]]
  include Environmental
  include Accountable
  include DateRangeable
  include Limitable
  include Orderable
  include Pageable

  keyset_pagination do |scope, cursor:, size:, order:|
    if cursor.present?
      comparator = order == :desc ? '<' : '>'

      # NB(ezekg) clickhouse raises if the keyset tuple is empty, i.e. the cursor
      #           row doesn't exist, so we're joining on a CTE beforehand.
      cursor_cte = scope.reselect(:created_date, :id)
                        .where(id: cursor)
                        .ordered(order)
                        .limit(1)

      scope = scope.with(cursor: cursor_cte)
                   .joins('JOIN cursor ON TRUE')
                   .where(
                     "(#{table_name}.created_date, UUIDToNum(#{table_name}.id)) #{comparator} (cursor.created_date, UUIDToNum(cursor.id))",
                   )
    end

    scope.ordered(order)
         .limit(size)
  end

  belongs_to :license
  belongs_to :entitlement
  belongs_to :meter

  has_environment
  has_account

  # NB(ezekg) this is based on the clickhouse table's ordering key
  scope :ordered, -> (dir = :desc) {
    case dir
    in :desc
      reorder(created_date: :desc).order('UUIDToNum(id) DESC')
    in :asc
      reorder(created_date: :asc).order('UUIDToNum(id) ASC')
    end
  }

  scope :for_entitlement, -> id {
    where(entitlement_id: id)
  }

  scope :for_meter, -> id {
    where(meter_id: id)
  }
end
