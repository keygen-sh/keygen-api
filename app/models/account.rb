# frozen_string_literal: true

class Account < ApplicationRecord
  include Keygen::EE::ProtectedMethods[:sso_organization_id=, :sso_organization_domains=, entitlements: %i[sso]]
  include Keygen::PortableClass
  include Welcomeable, Slackable
  include Limitable
  include Orderable
  include LazyColumns
  include Dirtyable
  include Pageable
  include Billable

  belongs_to :plan, optional: true, null_object: NullPlan.name
  has_one :billing, null_object: NullBilling.name
  has_many :settings, class_name: 'AccountSetting' do
    def default_license_permissions = find_by(key: :default_license_permissions)&.value
    def default_user_permissions    = find_by(key: :default_user_permissions)&.value
  end

  has_many :environments, dependent: :destroy_async
  has_many :webhook_endpoints, dependent: :destroy_async
  has_many :webhook_events, dependent: :destroy_async
  has_many :request_logs
  has_many :tokens, dependent: :destroy_async
  has_many :sessions, dependent: :destroy_async
  has_many :users, index_errors: true, dependent: :destroy_async
  has_many :second_factors, dependent: :destroy_async
  has_many :products, dependent: :destroy_async
  has_many :policies, dependent: :destroy_async
  has_many :keys, dependent: :destroy_async
  has_many :licenses, dependent: :destroy_async
  has_many :license_users, dependent: :destroy_async
  has_many :machines, dependent: :destroy_async
  has_many :machine_components, dependent: :destroy_async
  has_many :machine_processes, dependent: :destroy_async
  has_many :entitlements, dependent: :destroy_async
  has_many :policy_entitlements, dependent: :destroy_async
  has_many :license_entitlements, dependent: :destroy_async
  has_many :releases, dependent: :destroy_async
  has_many :release_engines, dependent: :destroy_async
  has_many :release_packages, dependent: :destroy_async
  has_many :release_manifests, dependent: :destroy_async
  has_many :release_descriptors, dependent: :destroy_async
  has_many :release_platforms, dependent: :destroy_async
  has_many :release_arches, dependent: :destroy_async
  has_many :release_filetypes, dependent: :destroy_async
  has_many :release_channels, dependent: :destroy_async
  has_many :release_entitlement_constraints, dependent: :destroy_async
  has_many :release_download_links, dependent: :destroy_async
  has_many :release_upgrade_links, dependent: :destroy_async
  has_many :release_upload_links, dependent: :destroy_async
  has_many :release_artifacts, dependent: :destroy_async
  has_many :event_logs
  has_many :groups, dependent: :destroy_async
  has_many :group_owners, dependent: :destroy_async

  # FIXME(ezekg) roles should have an account_id foreign key
  has_many :environment_roles, through: :environments, source: :role
  has_many :product_roles, through: :products, source: :role
  has_many :license_roles, through: :licenses, source: :role
  has_many :user_roles, through: :users, source: :role
  has_many :environment_role_permissions, through: :environments, source: :role_permissions
  has_many :product_role_permissions, through: :products, source: :role_permissions
  has_many :license_role_permissions, through: :licenses, source: :role_permissions
  has_many :user_role_permissions, through: :users, source: :role_permissions
  has_many :token_permissions, through: :tokens
  has_many :group_permissions, through: :groups

  accepts_nested_attributes_for :users, limit: 10
  tracks_nested_attributes_for :users

  accepts_nested_attributes_for :billing
  tracks_nested_attributes_for :billing

  accepts_nested_attributes_for :plan
  tracks_nested_attributes_for :plan

  encrypts :ed25519_private_key
  DEFAULT_SIGNATURE_ALGORITHM = 'ed25519'
  SIGNATURE_ALGORITHMS       = %w[
    ed25519
    rsa-pss-sha256
    rsa-sha256
    ecdsa-p256
    ecdsa-p384
    ml-dsa-87
  ].freeze

  # NB(ezekg) newer algorithms are opt-in, i.e. their key pairs are only generated on
  #           request rather than for every account, since most will never use them
  OPT_IN_SIGNATURE_ALGORITHMS = {
    'ecdsa-p384' => 'ecdsa_p384_public_key',
    'ml-dsa-87'  => 'ml_dsa_public_key',
  }.freeze

  # NB(ezekg) keys are not selected by default since they can be large, e.g. ml-dsa-87
  #           keys, and most requests use at most one of them
  PUBLIC_KEY_COLUMNS = %w[
    public_key
    ed25519_public_key
    ecdsa_public_key
    ecdsa_p384_public_key
    ml_dsa_public_key
  ].freeze

  PRIVATE_KEY_COLUMNS = %w[
    private_key
    ed25519_private_key
    ecdsa_private_key
    ecdsa_p384_private_key
    ml_dsa_private_key
  ].freeze

  lazy_columns *PUBLIC_KEY_COLUMNS, *PRIVATE_KEY_COLUMNS

  # NB(ezekg) lazy columns aren't loaded by default so we export them explicitly
  exports -> attrs {
    columns = [*PUBLIC_KEY_COLUMNS, *PRIVATE_KEY_COLUMNS]
    values  = unscoped.where(id: attrs[:id]).pick(*columns)

    attrs.merge(columns.map(&:to_sym).zip(Array(values)).to_h)
  }

  encrypts :ecdsa_p384_private_key
  encrypts :ecdsa_private_key
  encrypts :ml_dsa_private_key
  encrypts :private_key
  encrypts :secret_key

  before_validation :set_founding_nested_users_to_admins!,
    if: :users_attributes_assigned?,
    on: :create

  before_create :set_autogenerated_registration_info!

  before_create -> { self.api_version ||= Current.api_version || DEFAULT_API_VERSION }
  before_create -> { self.backend ||= CF_ACCOUNT_ID ? 'R2' : 'S3' }
  before_create -> { self.slug = slug.downcase }

  before_create :generate_secret_key!
  before_create :generate_rsa_keys!
  before_create :generate_ed25519_keys!
  before_create :generate_ecdsa_keys!

  after_commit :clear_cache!,
    on: %i[update destroy]

  validates :plan,
    presence: true,
    if: -> { Keygen.cloud? }

  validates :users,
    length: { minimum: 1, message: "must have at least one admin user" }

  validates :slug,
    format: { with: /\A[a-z0-9][-a-z0-9]+\z/, message: "can only contain lowercase letters, numbers and dashes (but cannot start with dash)" },
    exclusion: { in: EXCLUDED_ALIASES, message: "is reserved" },
    uniqueness: { case_sensitive: false },
    length: { maximum: 255 },
    unless: -> { slug.nil? }

  validates :name,
    length: { maximum: 255 }

  validates :api_version,
    allow_nil: true,
    inclusion: {
      message: 'unsupported version',
      in: RequestMigrations.supported_versions,
    }

  validates :signature_algorithm,
    allow_nil: true,
    inclusion: {
      message: 'unsupported signature algorithm',
      in: SIGNATURE_ALGORITHMS,
    }

  validate if: -> { signature_algorithm_changed? && OPT_IN_SIGNATURE_ALGORITHMS.key?(signature_algorithm) } do
    errors.add :signature_algorithm, :not_found, message: 'key pair not found' unless
      key_pair?(signature_algorithm)
  end

  validate on: %i[create], if: -> { id_before_type_cast.present? } do
    errors.add :id, :invalid, message: 'must be a valid UUID' if
      !UUID_RE.match?(id_before_type_cast)

    errors.add :id, :conflict, message: 'must not conflict with another account' if
      Account.exists?(id)
  end

  validate on: %i[create update] do
    clean_slug = "#{slug}".tr('-', '')

    errors.add :slug, :not_allowed, message: "cannot resemble a UUID" if
      clean_slug =~ UUID_RE
  end

  scope :subscribed, -> (with_trialing: true, with_pending: true) {
    state = %i[subscribed]
    state << :trialing if with_trialing
    state << :pending  if with_pending

    joins(:billing).where(billings: { state: })
  }

  scope :active, -> (with_activity_from: 90.days.ago) {
    base = subscribed

    new_accounts  = base.where('accounts.created_at > ?', with_activity_from)
    with_activity = base.where(<<~SQL.squish, with_activity_from)
      EXISTS (
        SELECT
          1
        FROM
          "event_logs"
        WHERE
          "event_logs"."account_id" = "accounts"."id" AND
          "event_logs"."created_at" > ?
        LIMIT
          1
      )
    SQL

    new_accounts.or(with_activity)
  }

  scope :subscribed_to, -> plan {
    joins(:plan, :billing).where(
      billings: { state: 'subscribed' },
      plan:,
    )
  }

  # NB(ezekg) special case since plan and billing associations use the null
  #           object pattern when self-hosting
  scope :paid, -> { Keygen.self_hosted? ? all  : subscribed_to(Plan.paid) }
  scope :free, -> { Keygen.self_hosted? ? none : subscribed_to(Plan.free) }
  scope :ent,  -> { Keygen.self_hosted? ? all  : subscribed_to(Plan.ent) }
  scope :std,  -> { Keygen.self_hosted? ? none : subscribed_to(Plan.std) }
  scope :dev,  -> { Keygen.self_hosted? ? none : subscribed_to(Plan.dev) }

  delegate :max_users, :max_policies, :max_licenses, :max_products, :max_reqs, :max_admins,
    :request_log_retention_duration, :event_log_retention_duration,
    :max_storage, :max_transfer, :max_upload,
    :ent?, :std?, :dev?,
    to: :plan

  def billing!
    raise Keygen::Error::NotFoundError.new(model: Billing.name) unless
      billing.present?

    billing
  end

  def email
    admins.last.email
  end

  # the account's default signature algorithm when one isn't explicitly requested, e.g.
  # for response signatures, license and machine files, and new webhook endpoints
  #
  # NOTE(ezekg) there are intentionally no fallbacks here: when an account has chosen an
  #             algorithm, we either sign with that algorithm or we fail. clients expect
  #             a certain algorithm, and substituting another breaks verification.
  def default_signature_algorithm
    signature_algorithm.presence || DEFAULT_SIGNATURE_ALGORITHM
  end

  # checks whether the account has a key pair for the given signature algorithm, i.e.
  # whether or not an opt-in key pair has been generated, without loading the key
  def key_pair?(algorithm)
    algorithm = algorithm.to_s.downcase
    column    = OPT_IN_SIGNATURE_ALGORITHMS[algorithm]
    return SIGNATURE_ALGORITHMS.include?(algorithm) if
      column.nil?

    return attribute_present?(column) if
      has_attribute?(column)

    self.class.unscoped.where(id:).where.not(column => nil).exists?
  end

  # generates an opt-in key pair, returning false when one already exists since an
  # existing key pair must never be replaced, i.e. it'd invalidate its signatures
  def generate_key_pair(algorithm)
    column = OPT_IN_SIGNATURE_ALGORITHMS.fetch(algorithm)

    transaction do
      # NB(ezekg) lock the row without selecting the (large) keys
      next false if
        self.class.unscoped.where(id:).lock.pick(Arel.sql("#{column} IS NOT NULL"))

      case algorithm
      in 'ecdsa-p384' then generate_ecdsa_p384_keys!
      in 'ml-dsa-87'  then generate_ml_dsa_keys!
      end

      save!
    end
  end

  # NB(ezekg) keys are no longer marshaled, so old processes must not read new accounts
  #           from the cache during a rolling deploy (and vice versa)
  CACHE_KEY_REVISION = 'r2'

  def self.cache_key(id)
    [:accounts, id, CACHE_KEY_VERSION, CACHE_KEY_REVISION].join ":"
  end

  def cache_key
    Account.cache_key id
  end

  def self.clear_cache!(id)
    key = Account.cache_key id

    Rails.cache.delete key
  end

  def clear_cache!
    [id, slug, "cname:#{cname}", "cname:#{domain}"].each { Account.clear_cache! it }
  end

  def self.daily_request_count_cache_key_ts
    now = Time.current

    now.beginning_of_day.to_i
  end

  def self.daily_request_count_cache_key(id)
    [:req, :limits, :daily, id, daily_request_count_cache_key_ts].join ':'
  end

  def daily_request_count_cache_key
    Account.daily_request_count_cache_key id
  end

  def daily_request_count=(count)
    Rails.cache.write daily_request_count_cache_key, count, raw: true
  end

  def daily_request_count
    count = Rails.cache.read daily_request_count_cache_key, raw: true

    count.to_i
  end

  def daily_request_limit
    return 2_500 if billing&.trialing? && billing&.card.nil?

    plan&.max_reqs
  end

  def daily_request_limit_exceeded?
    return false if daily_request_limit.nil?

    daily_request_count > daily_request_limit
  end

  def active_licensed_user_count
    license_counts = licenses.left_outer_joins(:users)
                             .group('users.id')
                             .reorder('users.id NULLS FIRST')
                             .distinct
                             .active
                             .count

    # FIXME(ezekg) The nil key here is really weird, but that's what AR gives us for
    #              unassigned licenses i.e. those without a user.
    total_unassigned_licenses = license_counts[nil].to_i

    # We're counting a user with any amount of licenses as 1 "licensed user."
    total_assigned_licenses = license_counts.except(nil).count

    total_licensed_users =
      total_unassigned_licenses + total_assigned_licenses

    total_licensed_users
  end

  def trialing_or_free? = (billing.trialing? && billing.card.nil?) || plan.free?
  def paid?             = (billing.active? || billing.card.present?) && plan.paid?
  def free?             = plan.free?

  def protected?
    protected
  end

  def sso? = sso_organization_id?
  def sso_for?(email)
    return false if email.blank?

    _, domain = email.downcase.match(/([^@]+)@(.+)/)
                              .captures

    domain.in?(sso_organization_domains)
  end

  def status
    billing&.state&.upcase
  end

  def admins
    persisted? ? users.admins : users.select(&:admin?) # founding users are all admins
  end

  def technical_contacts
    users.with_roles(:admin, :developer)
  end

  def self.associated_to?(association)
    associations = self.reflect_on_all_associations(:has_many)

    associations.any? { |r| r.name == association.to_sym }
  end

  def associated_to?(association)
    self.class.associated_to?(association)
  end

  def free_or_disposable_domain?
    admins.any?(&:free_or_disposable_email?)
  end

  private

  def set_founding_nested_users_to_admins!
    users.each do |user|
      next unless
        user.new_record?

      user.assign_attributes(
        role_attributes: { name: :admin },
      )
    end
  end

  def set_autogenerated_registration_info!
    founder     = admins.last # founding admin
    email_parts = founder.email_parts
    user        = email_parts[:user]
    host        = email_parts[:host]

    self.slug ||= host.parameterize.dasherize.downcase
    self.name ||= host

    # generate an account slug using the email if the current domain is a public
    # email service or if an account with the domain already exists
    if founder.free_or_disposable_email?
      self.slug = user.parameterize.dasherize.downcase
      self.name = user
    end

    # we don't want to allow uuids since they conflict with our primary keys
    if slug in UUID_RE
      errors.add :slug, :not_allowed, message: 'cannot resemble a UUID'

      throw :abort
    end

    # append a random haiku if we're dealing with a public email service
    if Account.exists?(slug:)
      unless founder.free_or_disposable_email?
        errors.add :slug, :not_allowed, message: 'already exists for this domain (please use a different domain or use account recovery)'

        throw :abort
      end

      self.slug += "-#{Haikunator.haikunate}"
    end
  end

  def generate_secret_key!   = self.secret_key ||= SecureRandom.hex(64)
  def regenerate_secret_key! = self.secret_key = SecureRandom.hex(64)

  def generate_rsa_keys!
    priv = if private_key.nil?
             OpenSSL::PKey::RSA.generate RSA_KEY_SIZE
           else
             OpenSSL::PKey::RSA.new private_key
           end
    pub = priv.public_key

    # TODO(ezekg) Rename to rsa_private_key and rsa_public_key
    self.private_key = priv.to_pem
    self.public_key = pub.to_pem
  end
  alias_method :regenerate_rsa_keys!, :generate_rsa_keys!

  def generate_ed25519_keys!
    priv = if ed25519_private_key.present?
             Ed25519::SigningKey.new([ed25519_private_key].pack("H*"))
           else
             Ed25519::SigningKey.generate
           end
    pub = priv.verify_key

    self.ed25519_private_key = priv.to_bytes.unpack1("H*")
    self.ed25519_public_key = pub.to_bytes.unpack1("H*")
  end
  alias_method :regenerate_ed25519_keys!, :generate_ed25519_keys!

  def generate_ecdsa_keys!
    ec = if ecdsa_private_key.nil?
           OpenSSL::PKey::EC.generate('prime256v1') # aka secp256r1 and nist-p256
         else
           OpenSSL::PKey::EC.new(ecdsa_private_key)
         end

    self.ecdsa_private_key = ec.private_to_pem
    self.ecdsa_public_key  = ec.public_to_pem
  end
  alias_method :regenerate_ecdsa_keys!, :generate_ecdsa_keys!

  def generate_ecdsa_p384_keys!
    ec = if ecdsa_p384_private_key.nil?
           OpenSSL::PKey::EC.generate('secp384r1') # aka nist-p384
         else
           OpenSSL::PKey::EC.new(ecdsa_p384_private_key)
         end

    self.ecdsa_p384_private_key = ec.private_to_pem
    self.ecdsa_p384_public_key  = ec.public_to_pem
  end
  alias_method :regenerate_ecdsa_p384_keys!, :generate_ecdsa_p384_keys!

  # NB(ezekg) ml-dsa requires openssl >= 3.5, so this raises on older versions
  def generate_ml_dsa_keys!
    key = if ml_dsa_private_key.nil?
            OpenSSL::PKey.generate_key('ML-DSA-87')
          else
            OpenSSL::PKey.read(ml_dsa_private_key)
          end

    self.ml_dsa_private_key = key.private_to_pem
    self.ml_dsa_public_key  = key.public_to_pem
  end
  alias_method :regenerate_ml_dsa_keys!, :generate_ml_dsa_keys!
end
