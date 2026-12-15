# frozen_string_literal: true

class EventLog < ClickhouseRecord
  self.primary_key = 'id' # for associations

  include Keygen::EE::ProtectedClass[entitlements: %i[event_logs]]
  include Environmental
  include Accountable
  include DateRangeable
  include Limitable
  include Orderable
  include Pageable
  include Searchable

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

  belongs_to :event_type
  belongs_to :resource,    polymorphic: true, optional: true
  belongs_to :whodunnit,   polymorphic: true, optional: true
  belongs_to :request_log,                    optional: true

  has_environment
  has_account

  validates :metadata,
    json: {
      maximum_bytesize: 16.kilobytes,
      maximum_depth: 4,
      maximum_keys: 64,
    }

  # NB(ezekg) this is based on the clickhouse table's ordering key
  scope :ordered, -> (dir = :desc) {
    case dir
    in :desc
      reorder(created_date: :desc).order('UUIDToNum(id) DESC')
    in :asc
      reorder(created_date: :asc).order('UUIDToNum(id) ASC')
    end
  }

  scope :for_event_types, -> events {
    event_type_ids = EventType.where(event: events)
                              .ids

    where(event_type_id: event_type_ids)
  }

  scope :for_event_type, -> event {
    for_event_types(event)
  }

  searchable :request_id,     using: :uuid, column: :request_log_id
  searchable :whodunnit,      using: :polymorphic
  searchable :whodunnit_type, using: :exact, transform: -> { it.underscore.classify }
  searchable :whodunnit_id,   using: :uuid
  searchable :resource,       using: :polymorphic
  searchable :resource_type,  using: :exact, transform: -> { it.underscore.classify }
  searchable :resource_id,    using: :uuid
end
