# frozen_string_literal: true

class Meter < ApplicationRecord
  include Keygen::EE::ProtectedClass[entitlements: %i[meters]]
  include Keygen::PortableClass
  include Environmental
  include Accountable
  include Limitable
  include Orderable
  include Pageable
  include Diffable

  CONSUMPTION_STRATEGIES = %w[
    INCREMENT
    DECREMENT
  ].freeze

  OVERAGE_STRATEGIES = %w[
    ALWAYS_ALLOW_OVERAGE
    NO_OVERAGE
  ].freeze

  # time to wait before reconciling counters after a meter becomes enforced
  RECONCILE_WAIT = 5.minutes

  belongs_to :entitlement
  has_many :consumptions
  has_many :counters, class_name: 'MeterCounter', dependent: :delete_all
  has_many :event_logs,
    as: :resource

  has_environment default: -> { entitlement&.environment_id }
  has_account default: -> { entitlement&.account_id }

  # usage is only available when a meter is loaded in the context of a license
  attr_accessor :usage

  before_validation -> { self.consumption_strategy ||= 'INCREMENT' }
  before_validation -> { self.overage_strategy ||= 'NO_OVERAGE' }

  # counters are only kept while a meter is enforced, so they're stale after it's
  # toggled. they'll be seeded with the current usage the next time they're used.
  after_update -> { counters.delete_all }, if: :enforcement_changed?

  # consumptions may still be queued when a meter becomes enforced, in which case new
  # counters will be behind, so catch them up once the queue has had time to drain.
  after_update_commit -> { ReconcileMeterCounterWorker.perform_in(RECONCILE_WAIT, account_id, id) },
    if: -> { enforced? && enforcement_changed? && Keygen.database.clickhouse_enabled? }

  validates :entitlement,
    uniqueness: { message: 'already exists', scope: :account_id },
    scope: { by: :account_id }

  validates :consumption_strategy,
    inclusion: { in: CONSUMPTION_STRATEGIES, message: 'unsupported consumption strategy' }

  validates :overage_strategy,
    inclusion: { in: OVERAGE_STRATEGIES, message: 'unsupported overage strategy' }

  validates :limit,
    numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 9_223_372_036_854_775_807 },
    allow_nil: true

  validates :limit,
    presence: { message: 'is required for a decrementing meter' },
    if: :decrement?

  validate on: :update do
    next unless
      entitlement_id_changed?

    errors.add :entitlement, :not_allowed, message: 'is immutable'
  end

  scope :accessible_by, -> accessor {
    case accessor
    in role: Role(:admin | :product)
      all
    in role: Role(:environment)
      for_environment(accessor)
    in role: Role(:user | :license)
      where(entitlement_id: accessor.entitlements.reorder(nil).select(:id))
    else
      none
    end
  }

  scope :for_entitlement, -> id {
    where(entitlement_id: id)
  }

  delegate :code, :name,
    to: :entitlement,
    allow_nil: true

  def increment? = consumption_strategy == 'INCREMENT'
  def decrement? = consumption_strategy == 'DECREMENT'
  def limited?   = limit.present?

  def allow_overage? = overage_strategy == 'ALWAYS_ALLOW_OVERAGE'
  def enforced?      = limited? && !allow_overage?

  private

  def enforcement_changed?
    enforced_was = limit_before_last_save.present? && overage_strategy_before_last_save != 'ALWAYS_ALLOW_OVERAGE'

    enforced_was != enforced?
  end
end
