# frozen_string_literal: true

class Policy < ApplicationRecord
  self.lock_optimistically = false

  class UnsupportedPoolError < StandardError; end
  class EmptyPoolError < StandardError; end

  include Keygen::PortableClass
  include Denormalizable::Model
  include Environmental
  include Accountable
  include Limitable
  include Orderable
  include Pageable
  include Diffable

  # NOTE(ezekg) signed keys are soft-deprecated, i.e. existing schemes continue to work but
  #             no new schemes will be added, e.g. for ecdsa p-384 or ml-dsa. plaintext keys
  #             combined with license files are recommended as a more secure and flexible
  #             replacement, since license files support newer signature algorithms.
  CRYPTO_SCHEMES = %w[
    LEGACY_ENCRYPT
    RSA_2048_PKCS1_ENCRYPT
    RSA_2048_PKCS1_SIGN
    RSA_2048_PKCS1_PSS_SIGN
    RSA_2048_JWT_RS256
    RSA_2048_PKCS1_SIGN_V2
    RSA_2048_PKCS1_PSS_SIGN_V2
    ED25519_SIGN
    ECDSA_P256_SIGN
  ].freeze

  MACHINE_UNIQUENESS_STRATEGIES = %w[
    UNIQUE_PER_ACCOUNT
    UNIQUE_PER_PRODUCT
    UNIQUE_PER_POLICY
    UNIQUE_PER_LICENSE
  ].freeze

  COMPONENT_UNIQUENESS_STRATEGIES = %w[
    UNIQUE_PER_ACCOUNT
    UNIQUE_PER_PRODUCT
    UNIQUE_PER_POLICY
    UNIQUE_PER_LICENSE
    UNIQUE_PER_MACHINE
  ].freeze

  UNIQUENESS_STRATEGY_RANKS = {
    UNIQUE_PER_ACCOUNT: 4,
    UNIQUE_PER_PRODUCT: 3,
    UNIQUE_PER_POLICY:  2,
    UNIQUE_PER_LICENSE: 1,
    UNIQUE_PER_MACHINE: 0,
  }.with_indifferent_access
   .freeze

  MACHINE_MATCHING_STRATEGIES = %w[
    MATCH_ANY
    MATCH_TWO
    MATCH_MOST
    MATCH_ALL
  ].freeze

  COMPONENT_MATCHING_STRATEGIES = %w[
    MATCH_ANY
    MATCH_TWO
    MATCH_MOST
    MATCH_ALL
  ].freeze

  EXPIRATION_STRATEGIES = %w[
    RESTRICT_ACCESS
    REVOKE_ACCESS
    MAINTAIN_ACCESS
    ALLOW_ACCESS
  ].freeze

  EXPIRATION_BASES = %w[
    FROM_CREATION
    FROM_FIRST_VALIDATION
    FROM_FIRST_ACTIVATION
    FROM_FIRST_DOWNLOAD
    FROM_FIRST_USE
  ].freeze

  RENEWAL_BASES = %w[
    FROM_EXPIRY
    FROM_NOW
    FROM_NOW_IF_EXPIRED
  ].freeze

  RENEWAL_STRATEGIES = %w[
    MANUAL_RENEW
    NO_RENEW
  ].freeze

  TRANSFER_STRATEGIES = %w[
    RESET_EXPIRY
    KEEP_EXPIRY
  ].freeze

  AUTHENTICATION_STRATEGIES = %w[
    TOKEN
    LICENSE
    SESSION
    MIXED
    NONE
  ].freeze

  HEARTBEAT_CULL_STRATEGIES = %w[
    DEACTIVATE_DEAD
    KEEP_DEAD
  ].freeze

  HEARTBEAT_RESURRECTION_STRATEGIES = %w[
    ALWAYS_REVIVE
    15_MINUTE_REVIVE
    10_MINUTE_REVIVE
    5_MINUTE_REVIVE
    2_MINUTE_REVIVE
    1_MINUTE_REVIVE
    NO_REVIVE
  ].freeze

  HEARTBEAT_BASES = %w[
    FROM_CREATION
    FROM_FIRST_PING
  ].freeze

  MACHINE_LEASING_STRATEGIES = %w[
    PER_LICENSE
    PER_USER
  ].freeze

  PROCESS_LEASING_STRATEGIES = %w[
    PER_LICENSE
    PER_MACHINE
    PER_USER
  ].freeze

  OVERAGE_STRATEGIES = %w[
    ALWAYS_ALLOW_OVERAGE
    ALLOW_1_25X_OVERAGE
    ALLOW_1_5X_OVERAGE
    ALLOW_2X_OVERAGE
    NO_OVERAGE
  ].freeze

  # Virtual attribute that we'll use to change defaults
  attr_accessor :api_version

  belongs_to :product
  has_many :licenses, dependent: :destroy_async
  has_many :users, -> { distinct.reorder("#{table_name}.created_at": DEFAULT_SORT_ORDER) }, through: :licenses
  has_many :machines, dependent: :destroy_async
  has_many :pool, class_name: "Key", dependent: :destroy_async
  has_many :policy_entitlements, dependent: :delete_all
  has_many :entitlements, through: :policy_entitlements
  has_many :event_logs,
    as: :resource

  has_environment default: -> { product&.environment_id }
  has_account default: -> { product&.account_id }

  denormalizes :product_id,
    to: :licenses

  # Default to legacy encryption scheme so that we don't break backwards compat
  before_validation -> { self.scheme = 'LEGACY_ENCRYPT' }, on: :create, if: -> { encrypted? && scheme.nil? }

  before_create -> { self.machine_uniqueness_strategy = 'UNIQUE_PER_LICENSE' }, if: -> { machine_uniqueness_strategy.nil? }
  before_create -> { self.machine_matching_strategy = 'MATCH_ANY' }, if: -> { machine_matching_strategy.nil? }
  before_create -> { self.component_uniqueness_strategy = 'UNIQUE_PER_MACHINE' }, if: -> { component_uniqueness_strategy.nil? }
  before_create -> { self.component_matching_strategy = 'MATCH_ANY' }, if: -> { component_matching_strategy.nil? }
  before_create -> { self.expiration_strategy = 'RESTRICT_ACCESS' }, if: -> { expiration_strategy.nil? }
  before_create -> { self.expiration_basis = 'FROM_CREATION' }, if: -> { expiration_basis.nil? }
  before_create -> { self.renewal_basis = 'FROM_EXPIRY' }, if: -> { renewal_basis.nil? }
  before_create -> { self.renewal_strategy = 'MANUAL_RENEW' }, if: -> { renewal_strategy.nil? }
  before_create -> { self.transfer_strategy = 'KEEP_EXPIRY' }, if: -> { transfer_strategy.nil? }
  before_create -> { self.authentication_strategy = 'TOKEN' }, if: -> { authentication_strategy.nil? }
  before_create -> { self.heartbeat_cull_strategy = 'DEACTIVATE_DEAD' }, if: -> { heartbeat_cull_strategy.nil? }
  before_create -> { self.heartbeat_resurrection_strategy = 'NO_REVIVE' }, if: -> { heartbeat_resurrection_strategy.nil? }
  before_create -> { self.machine_leasing_strategy = 'PER_LICENSE' }, if: -> { machine_leasing_strategy.nil? }
  before_create -> { self.process_leasing_strategy = 'PER_MACHINE' }, if: -> { process_leasing_strategy.nil? }
  before_create -> { self.protected = account.protected? }, if: -> { protected.nil? }
  before_create -> { self.max_machines = 1 }, if: :node_locked?
  before_create :set_default_overage_strategy, unless: :overage_strategy?
  before_create :set_default_heartbeat_basis, unless: :heartbeat_basis?

  # dead machines and processes that were kept still hold onto their heartbeat
  # monitor, so clear them to be culled when we're no longer keeping them
  after_update_commit -> { ClearHeartbeatMonitorsWorker.perform_async(id) },
    if: -> { saved_change_to_heartbeat_cull_strategy? && deactivate_dead? }

  validates :product,
    scope: { by: :account_id }

  validates :name, presence: true, length: { maximum: 255 }
  validates :duration, numericality: { greater_than: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true, allow_blank: true
  validates :duration, numericality: { greater_than_or_equal_to: 1.day.to_i, message: "must be greater than or equal to 86400 (1 day)" }, allow_nil: true
  validates :heartbeat_duration, numericality: { greater_than: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true, allow_blank: true
  validates :heartbeat_duration, numericality: { greater_than_or_equal_to: 1.minute.to_i, message: "must be greater than or equal to 60 (1 minute)" }, allow_nil: true
  validates :max_machines, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true, allow_blank: true
  validates :max_machines, numericality: { greater_than_or_equal_to: 1, message: "must be greater than or equal to 1 for floating policy" }, allow_nil: true, if: :floating?
  validates :max_machines, numericality: { equal_to: 1, message: "must be equal to 1 for non-floating policy" }, allow_nil: true, if: :node_locked?
  validates :max_cores, numericality: { greater_than_or_equal_to: 1, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true
  validates :max_memory, numericality: { greater_than_or_equal_to: 1, less_than_or_equal_to: 9_223_372_036_854_775_807 }, allow_nil: true
  validates :max_disk, numericality: { greater_than_or_equal_to: 1, less_than_or_equal_to: 9_223_372_036_854_775_807 }, allow_nil: true
  validates :max_uses, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true, allow_blank: true
  validates :check_in_interval, inclusion: { in: %w[day week month year], message: "must be one of: day, week, month, year" }, if: :requires_check_in?
  validates :check_in_interval_count, inclusion: { in: 1..365, message: "must be a number between 1 and 365 inclusive" }, if: :requires_check_in?
  validates :scheme, inclusion: { in: %w[LEGACY_ENCRYPT], message: "unsupported encryption scheme (scheme must be LEGACY_ENCRYPT for legacy encrypted policies)" }, if: :encrypted?
  validates :scheme, inclusion: { in: CRYPTO_SCHEMES, message: "unsupported signing scheme" }, if: :scheme?
  validates :machine_uniqueness_strategy, inclusion: { in: MACHINE_UNIQUENESS_STRATEGIES, message: "unsupported machine uniqueness strategy" }, allow_nil: true
  validates :machine_matching_strategy, inclusion: { in: MACHINE_MATCHING_STRATEGIES, message: "unsupported machine matching strategy" }, allow_nil: true
  validates :component_uniqueness_strategy, inclusion: { in: COMPONENT_UNIQUENESS_STRATEGIES, message: "unsupported component uniqueness strategy" }, allow_nil: true
  validates :component_matching_strategy, inclusion: { in: COMPONENT_MATCHING_STRATEGIES, message: "unsupported component matching strategy" }, allow_nil: true
  validates :expiration_strategy, inclusion: { in: EXPIRATION_STRATEGIES, message: "unsupported expiration strategy" }, allow_nil: true
  validates :expiration_basis, inclusion: { in: EXPIRATION_BASES, message: "unsupported expiration basis" }, allow_nil: true
  validates :renewal_basis, inclusion: { in: RENEWAL_BASES, message: "unsupported renewal basis" }, allow_nil: true

  validates :metadata,
    json: {
      maximum_bytesize: 16.kilobytes,
      maximum_depth: 4,
      maximum_keys: 64,
    }

  validates :authentication_strategy,
    inclusion: { in: AUTHENTICATION_STRATEGIES, message: "unsupported authentication strategy" },
    allow_nil: true

  validates :heartbeat_cull_strategy,
    inclusion: { in: HEARTBEAT_CULL_STRATEGIES, message: "unsupported heartbeat cull strategy" },
    allow_nil: true

  validates :heartbeat_cull_strategy, inclusion: { in: %w[KEEP_DEAD], message: 'incompatible heartbeat cull strategy (must be KEEP_DEAD when resurrection strategy is ALWAYS_REVIVE)' },
    if: :always_resurrect_dead?

  validates :heartbeat_resurrection_strategy,
    inclusion: { in: HEARTBEAT_RESURRECTION_STRATEGIES, message: 'unsupported heartbeat resurrection strategy' },
    allow_nil: true

  validates :heartbeat_basis,
    inclusion: { in: HEARTBEAT_BASES, message: "unsupported heartbeat basis" },
    allow_nil: true

  validates :renewal_strategy,
    inclusion: { in: RENEWAL_STRATEGIES, message: 'unsupported renewal strategy' },
    allow_nil: true

  validates :transfer_strategy,
    inclusion: { in: TRANSFER_STRATEGIES, message: 'unsupported transfer strategy' },
    allow_nil: true

  validates :machine_leasing_strategy,
    inclusion: { in: MACHINE_LEASING_STRATEGIES, message: 'unsupported machine leasing strategy' },
    allow_nil: true

  validates :process_leasing_strategy,
    inclusion: { in: PROCESS_LEASING_STRATEGIES, message: 'unsupported process leasing strategy' },
    allow_nil: true

  validates :max_processes,
    numericality: { greater_than: 0, less_than_or_equal_to: 2_147_483_647 },
    allow_nil: true

  validates :max_users,
    numericality: { greater_than: 0, less_than_or_equal_to: 2_147_483_647 },
    allow_nil: true

  validates :overage_strategy,
    inclusion: { in: OVERAGE_STRATEGIES, message: 'unsupported overage strategy' },
    allow_nil: true

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE for node-locked policy)' },
    if: :node_locked?

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max machines value not divisible by 4)' },
    if: -> { floating? && max_machines.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max cores value not divisible by 4)' },
    if: -> { max_cores.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max memory value not divisible by 4)' },
    if: -> { max_memory.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max disk value not divisible by 4)' },
    if: -> { max_disk.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max processes value not divisible by 4)' },
    if: -> { max_processes.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_25X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_25X_OVERAGE with a max users value not divisible by 4)' },
    if: -> { max_users.to_i % 4 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE for node-locked policy)' },
    if: :node_locked?

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max machines value not divisible by 2)' },
    if: -> { floating? && max_machines.to_i % 2 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max cores value not divisible by 2)' },
    if: -> { max_cores.to_i % 2 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max memory value not divisible by 2)' },
    if: -> { max_memory.to_i % 2 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max disk value not divisible by 2)' },
    if: -> { max_disk.to_i % 2 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max processes value not divisible by 2)' },
    if: -> { max_processes.to_i % 2 > 0 }

  validates :overage_strategy, exclusion: { in: %w[ALLOW_1_5X_OVERAGE], message: 'incompatible overage strategy (cannot use ALLOW_1_5X_OVERAGE with a max users value not divisible by 2)' },
    if: -> { max_users.to_i % 2 > 0 }

  validate do
    errors.add :encrypted, :not_supported, message: "cannot be encrypted and use a pool" if pool? && encrypted?
    errors.add :scheme, :not_supported, message: "cannot use a scheme and use a pool" if pool? && scheme?
    errors.add :scheme, :invalid, message: "must be encrypted when using LEGACY_ENCRYPT scheme" if !encrypted? && legacy_scheme?
  end

  scope :search_id, -> (term) {
    identifier = term.to_s
    return none if
      identifier.empty?

    return where(id: identifier) if
      UUID_RE.match?(identifier)

    where('policies.id::text ILIKE ?', "%#{sanitize_sql_like(identifier)}%")
  }

  scope :search_name, -> (term) {
    return none if
      term.blank?

    where('policies.name ILIKE ?', "%#{sanitize_sql_like(term.to_s)}%")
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

      scope.where('policies.metadata @> ?', before_type_cast.to_json)
        .or(
          scope.where('policies.metadata @> ?', after_type_cast.to_json)
        )
    end
  }

  scope :search_product, -> (term) {
    product_identifier = term.to_s
    return none if
      product_identifier.empty?

    return where(product_id: product_identifier) if
      UUID_RE.match?(product_identifier)

    scope = joins(:product).where('products.name ILIKE ?', "%#{sanitize_sql_like(product_identifier)}%")
    return scope unless
      UUID_CHAR_RE.match?(product_identifier)

    scope.or(
      joins(:product).where(<<~SQL.squish, product_identifier.gsub(SANITIZE_TSV_RE, ' '))
        to_tsvector('simple', products.id::text)
        @@
        to_tsquery(
          'simple',
          ''' ' ||
          ?     ||
          ' ''' ||
          ':*'
        )
      SQL
    )
  }

  scope :for_product, -> id { where product_id: id }
  scope :for_license, -> id {
    joins(:licenses).where(licenses: { id: })
                    .distinct
  }

  scope :for_user, -> id {
    policies = User.distinct
                   .reselect(arel_table[Arel.star])
                   .joins(licenses: :policy)
                   .where(users: { id: })
                   .reorder(nil)

    from(policies, table_name)
  }

  def pool?
    use_pool
  end

  def strict?
    strict
  end

  def floating?
    floating
  end

  def node_locked?
    !floating
  end

  def encrypted?
    encrypted
  end

  def scheme?
    scheme.present?
  end

  def legacy_encrypted?
    encrypted? && legacy_scheme?
  end

  def legacy_scheme?
    scheme == 'LEGACY_ENCRYPT'
  end

  def protected?
    protected
  end

  def requires_check_in?
    require_check_in
  end

  def deactivate_dead?
    # NOTE(ezekg) Backwards compat
    return true if
      heartbeat_cull_strategy.nil?

    heartbeat_cull_strategy == 'DEACTIVATE_DEAD'
  end

  def keep_dead?
    heartbeat_cull_strategy == 'KEEP_DEAD'
  end

  def resurrect_dead?
    # NOTE(ezekg) Backwards compat
    return false if
      heartbeat_resurrection_strategy.nil?

    heartbeat_resurrection_strategy != 'NO_REVIVE'
  end

  def always_resurrect_dead?
    heartbeat_resurrection_strategy == 'ALWAYS_REVIVE'
  end

  def lazarus_ttl
    ttl = case heartbeat_resurrection_strategy
          when '15_MINUTE_REVIVE'
            15.minutes
          when '10_MINUTE_REVIVE'
            10.minutes
          when '5_MINUTE_REVIVE'
            5.minutes
          when '2_MINUTE_REVIVE'
            2.minutes
          when '1_MINUTE_REVIVE'
            1.minute
          else
            nil
          end

    ttl.to_i
  end

  def heartbeat_from_creation?
    heartbeat_basis == 'FROM_CREATION'
  end

  def heartbeat_from_first_ping?
    # NOTE(ezekg) Backwards compat
    return true if
      heartbeat_basis.nil?

    heartbeat_basis == 'FROM_FIRST_PING'
  end

  # FIXME(ezekg) Temporary until we fully migrate to renamed column
  def machine_uniqueness_strategy  = attributes['machine_uniqueness_strategy'] || attributes['fingerprint_uniqueness_strategy']
  def machine_uniqueness_strategy? = machine_uniqueness_strategy.present?

  def machine_unique_per_account? = machine_uniqueness_strategy == 'UNIQUE_PER_ACCOUNT'
  def machine_unique_per_product? = machine_uniqueness_strategy == 'UNIQUE_PER_PRODUCT'
  def machine_unique_per_policy?  = machine_uniqueness_strategy == 'UNIQUE_PER_POLICY'
  def machine_unique_per_license?
    return true if machine_uniqueness_strategy.nil? # NOTE(ezekg) Backwards compat

    machine_uniqueness_strategy == 'UNIQUE_PER_LICENSE'
  end

  def machine_uniqueness_strategy_rank
    UNIQUENESS_STRATEGY_RANKS.fetch(machine_uniqueness_strategy) { -1 }
  end

  def component_unique_per_account? = component_uniqueness_strategy == 'UNIQUE_PER_ACCOUNT'
  def component_unique_per_product? = component_uniqueness_strategy == 'UNIQUE_PER_PRODUCT'
  def component_unique_per_policy?  = component_uniqueness_strategy == 'UNIQUE_PER_POLICY'
  def component_unique_per_license? = component_uniqueness_strategy == 'UNIQUE_PER_LICENSE'
  def component_unique_per_machine?
    return true if component_uniqueness_strategy.nil? # NOTE(ezekg) Backwards compat

    component_uniqueness_strategy == 'UNIQUE_PER_MACHINE'
  end

  def component_uniqueness_strategy_rank
    UNIQUENESS_STRATEGY_RANKS.fetch(component_uniqueness_strategy) { -1 }
  end

  def machine_match_two?  = machine_matching_strategy == 'MATCH_TWO'
  def machine_match_most? = machine_matching_strategy == 'MATCH_MOST'
  def machine_match_all?  = machine_matching_strategy == 'MATCH_ALL'
  def machine_match_any?
    return true if machine_matching_strategy.nil? # NOTE(ezekg) Backwards compat

    machine_matching_strategy == 'MATCH_ANY'
  end

  def component_match_two?  = component_matching_strategy == 'MATCH_TWO'
  def component_match_most? = component_matching_strategy == 'MATCH_MOST'
  def component_match_all?  = component_matching_strategy == 'MATCH_ALL'
  def component_match_any?
    return true if component_matching_strategy.nil? # NOTE(ezekg) Backwards compat

    component_matching_strategy == 'MATCH_ANY'
  end

  def restrict_access?
    expiration_strategy == 'RESTRICT_ACCESS'
  end

  def revoke_access?
    # NOTE(ezekg) Backwards compat
    return true if
      expiration_strategy.nil?

    expiration_strategy == 'REVOKE_ACCESS'
  end

  def maintain_access?
    expiration_strategy == 'MAINTAIN_ACCESS'
  end

  def allow_access?
    expiration_strategy == 'ALLOW_ACCESS'
  end

  def expire_from_creation?
    # NOTE(ezekg) Backwards compat
    return true if
      expiration_basis.nil?

    expiration_basis == 'FROM_CREATION'
  end

  def expire_from_first_validation?
    expiration_basis == 'FROM_FIRST_VALIDATION'
  end

  def expire_from_first_activation?
    expiration_basis == 'FROM_FIRST_ACTIVATION'
  end

  def expire_from_first_use?
    expiration_basis == 'FROM_FIRST_USE'
  end

  def expire_from_first_download?
    expiration_basis == 'FROM_FIRST_DOWNLOAD'
  end

  def renew_from_expiry?
    # NOTE(ezekg) Backwards compat
    return true if
      renewal_basis.nil?

    renewal_basis == 'FROM_EXPIRY'
  end

  def renew_from_now?            = renewal_basis == 'FROM_NOW'
  def renew_from_now_if_expired? = renewal_basis == 'FROM_NOW_IF_EXPIRED'

  def manual_renew?
    # NOTE(ezekg) Backwards compat
    return true if
      renewal_strategy.nil?

    renewal_strategy == 'MANUAL_RENEW'
  end

  def no_renew? = renewal_strategy == 'NO_RENEW'

  def supports_token_auth?
    # NOTE(ezekg) Backwards compat
    return true if
      authentication_strategy.nil?

    authentication_strategy == 'TOKEN' || supports_mixed_auth?
  end

  def supports_license_auth?
    authentication_strategy == 'LICENSE' || supports_mixed_auth?
  end

  def supports_session_auth?
    authentication_strategy == 'SESSION' || supports_mixed_auth?
  end

  def supports_mixed_auth?
    authentication_strategy == 'MIXED'
  end

  def supports_auth?
    authentication_strategy != 'NONE'
  end

  def reset_expiry_on_transfer?
    transfer_strategy == 'RESET_EXPIRY'
  end

  def keep_expiry_on_transfer?
    # NOTE(ezekg) Backwards compat
    return true if
      transfer_strategy.nil?

    transfer_strategy == 'KEEP_EXPIRY'
  end

  # FIXME(ezekg) Temporary until we fully migrate to renamed column
  def process_leasing_strategy  = attributes['process_leasing_strategy'] || attributes['leasing_strategy']
  def process_leasing_strategy? = process_leasing_strategy.present?

  def process_lease_per_machine?
    return true unless process_leasing_strategy? # default

    process_leasing_strategy == 'PER_MACHINE'
  end

  def process_lease_per_license?
    process_leasing_strategy == 'PER_LICENSE'
  end

  def process_lease_per_user?
    process_leasing_strategy == 'PER_USER'
  end

  def machine_lease_per_license?
    return true unless machine_leasing_strategy? # default

    machine_leasing_strategy == 'PER_LICENSE'
  end

  def machine_lease_per_user?
    machine_leasing_strategy == 'PER_USER'
  end

  def always_allow_overage?
    overage_strategy == 'ALWAYS_ALLOW_OVERAGE'
  end

  def allow_1_25x_overage?
    overage_strategy == 'ALLOW_1_25X_OVERAGE'
  end

  def allow_1_5x_overage?
    overage_strategy == 'ALLOW_1_5X_OVERAGE'
  end

  def allow_2x_overage?
    overage_strategy == 'ALLOW_2X_OVERAGE'
  end

  def allow_overage?
    overage_strategy != 'NO_OVERAGE'
  end

  def no_overage?
    overage_strategy == 'NO_OVERAGE'
  end

  # NOTE(ezekg) For backwards compat
  def concurrent=(v)
    self.overage_strategy = v ? 'ALWAYS_ALLOW_OVERAGE' : 'NO_OVERAGE'
  end

  def pop!
    raise UnsupportedPoolError, 'policy does not support pool' unless
      pool?

    raise EmptyPoolError, 'policy pool is empty' if
      pool.empty?

    pool.first.destroy
  rescue ActiveRecord::StaleObjectError
    reload
    retry
  end

  def pop
    pop!
  rescue UnsupportedPoolError,
         EmptyPoolError
    nil
  end

  private

  def set_default_overage_strategy
    self.overage_strategy = if api_version == '1.0' || api_version == '1.1'
                              'ALWAYS_ALLOW_OVERAGE'
                            else
                              'NO_OVERAGE'
                            end
  end

  def set_default_heartbeat_basis
    self.heartbeat_basis = case
                           when api_version == '1.0' || api_version == '1.1' || api_version == '1.2'
                             'FROM_FIRST_PING'
                           when require_heartbeat?
                             'FROM_CREATION'
                           else
                             'FROM_FIRST_PING'
                           end
  end
end
