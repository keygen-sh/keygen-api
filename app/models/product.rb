# frozen_string_literal: true

class Product < ApplicationRecord
  include Keygen::PortableClass
  include Environmental
  include Accountable
  include Limitable
  include Orderable
  include Pageable
  include Roleable
  include Diffable

  DISTRIBUTION_STRATEGIES = %w[
    LICENSED
    OPEN
    CLOSED
  ]

  has_many :policies, dependent: :destroy_async
  has_many :keys, through: :policies, source: :pool
  has_many :licenses, dependent: :destroy_async
  has_many :machines, through: :licenses
  has_many :users, -> { distinct.reorder("#{table_name}.created_at": DEFAULT_SORT_ORDER) }, through: :licenses do
    def owners = where.not(licenses: { user_id: nil })
  end
  has_many :tokens, as: :bearer, dependent: :destroy_async
  has_many :sessions, as: :bearer, dependent: :destroy_async
  has_many :releases, inverse_of: :product, dependent: :destroy_async
  has_many :release_packages, inverse_of: :product, dependent: :destroy_async
  has_many :release_engines, through: :release_packages, source: :engine
  has_many :release_channels, through: :releases, source: :channel
  has_many :release_artifacts, through: :releases, source: :artifacts
  has_many :release_platforms, through: :release_artifacts, source: :platform
  has_many :release_arches, through: :release_artifacts, source: :arch
  has_many :event_logs,
    as: :resource

  has_environment
  has_account
  has_role :product
  has_permissions Permission::PRODUCT_PERMISSIONS

  before_create -> { self.distribution_strategy = 'LICENSED' }, if: -> { distribution_strategy.nil? }

  validates :code,
    exclusion: { in: EXCLUDED_ALIASES, message: 'is reserved' },
    uniqueness: { case_sensitive: false, scope: :account_id },
    length: { minimum: 1, maximum: 255 },
    format: { without: UUID_RE },
    allow_blank: false,
    allow_nil: true

  validates :name, presence: true, length: { maximum: 255 }
  validates :url, url: { protocols: %w[https http], resolve: false }, length: { maximum: 255 }, allow_nil: true
  validates :distribution_strategy, inclusion: { in: DISTRIBUTION_STRATEGIES, message: "unsupported distribution strategy" }, allow_nil: true

  validates :metadata,
    json: {
      maximum_bytesize: 16.kilobytes,
      maximum_depth: 4,
      maximum_keys: 64,
    }

  scope :search_id, -> (term) {
    identifier = term.to_s
    return none if
      identifier.empty?

    return where(id: identifier) if
      UUID_RE.match?(identifier)

    where('products.id::text ILIKE ?', "%#{sanitize_sql_like(identifier)}%")
  }

  scope :search_name, -> (term) {
    return none if
      term.blank?

    where('products.name ILIKE ?', "%#{sanitize_sql_like(term.to_s)}%")
  }

  scope :search_metadata, -> (terms) {
    # FIXME(ezekg) Duplicated code for licenses, users, and machines.
    # FIXME(ezekg) Need to figure out a better way to do this. We need to be able
    #              to search for the original string values and type cast, since
    #              HTTP querystring parameters are strings.
    #
    #              Example we need to be able to search for:
    #
    #                { metadata: { external_id: "1624214616", internal_id: 1 } }
    #
    terms.reduce(self) do |scope, (key, value)|
      search_key       = key.to_s.underscore.parameterize(separator: '_')
      before_type_cast = { search_key => value }
      after_type_cast  =
        case value
        when 'true'
          { search_key => true }
        when 'false'
          { search_key => false }
        when 'null'
          { search_key => nil }
        when /^\d+$/
          { search_key => value.to_i }
        when /^\d+\.\d+$/
          { search_key => value.to_f }
        else
          { search_key => value }
        end

      scope.where('products.metadata @> ?', before_type_cast.to_json)
        .or(
          scope.where('products.metadata @> ?', after_type_cast.to_json)
        )
    end
  }

  scope :for_product, -> id {
    where(id:)
  }

  scope :for_license, -> id {
    joins(:licenses).where(licenses: { id: })
                    .reorder("#{table_name}.created_at": DEFAULT_SORT_ORDER)
                    .licensed
                    .distinct
                    .union(open)
                    .reorder(
                      "#{table_name}.created_at": DEFAULT_SORT_ORDER,
                    )
  }

  scope :for_user, -> id {
    products = User.distinct
                   .reselect(arel_table[Arel.star])
                   .joins(licenses: :product)
                   .where(users: { id: })
                   .reorder(nil)
                   .distinct

    from(products, table_name)
      .reorder("#{table_name}.created_at": DEFAULT_SORT_ORDER)
      .union(open)
      .reorder(
        "#{table_name}.created_at": DEFAULT_SORT_ORDER,
      )
  }

  scope :open,     -> { where(distribution_strategy: 'OPEN') }
  scope :licensed, -> { where(distribution_strategy: 'LICENSED') }
  scope :closed,   -> { where(distribution_strategy: 'CLOSED') }

  def licensed? = distribution_strategy.nil? || distribution_strategy == 'LICENSED'
  def closed?   = distribution_strategy == 'CLOSED'
  def open?     = distribution_strategy == 'OPEN'
end
