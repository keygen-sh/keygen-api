# frozen_string_literal: true

class RequestLog < ClickhouseRecord
  self.primary_key = 'id' # for associations

  include Keygen::EE::ProtectedClass[entitlements: %i[request_logs]]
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

  belongs_to :requestor, polymorphic: true, optional: true
  belongs_to :resource,  polymorphic: true, optional: true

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

  scope :without_blobs, -> {
    select(column_names - %w[request_headers request_body response_headers response_body response_signature])
  }

  searchable :id,             using: :uuid
  searchable :requestor,      using: :polymorphic
  searchable :requestor_type, using: :exact, transform: -> { it.underscore.classify }
  searchable :requestor_id,   using: :uuid
  searchable :resource,       using: :polymorphic
  searchable :resource_type,  using: :exact, transform: -> { it.underscore.classify }
  searchable :resource_id,    using: :uuid
  searchable :method,         using: :exact, transform: :upcase
  searchable :status,         using: :exact, type: %i[string integer]
  searchable :url,            using: :like
  searchable :ip,             using: :prefix
end
