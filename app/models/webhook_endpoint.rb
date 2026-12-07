# frozen_string_literal: true

class WebhookEndpoint < ApplicationRecord
  include Keygen::PortableClass
  include Environmental
  include Accountable
  include Limitable
  include Orderable
  include Pageable

  belongs_to :product, optional: true

  has_environment
  has_account

  # NOTE(ezekg) the column has a database default, so we can't rely on nil to determine
  #             whether or not an algorithm was provided.
  before_validation -> { self.signature_algorithm = account.default_signature_algorithm },
    unless: -> { signature_algorithm_came_from_user? || account.nil? },
    on: :create

  before_create -> { self.api_version ||= account.api_version }
  before_save -> { self.subscriptions = subscriptions.uniq }, if: :subscriptions?

  validates :subscriptions, length: { minimum: 1, message: 'must have at least 1 webhook event subscription' }
  validates :url, url: { protocols: %w[https] }, length: { maximum: 4.kilobytes }, presence: true
  validates :signature_algorithm,
    inclusion: { in: %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384 ml-dsa-87], message: 'unsupported signature algorithm' },
    allow_nil: true

  validate if: -> { signature_algorithm_changed? && Account::OPT_IN_SIGNATURE_ALGORITHMS.key?(signature_algorithm) && account.present? } do
    errors.add :signature_algorithm, :not_found, message: 'key pair not found' unless
      account.key_pair?(signature_algorithm)
  end

  validates :api_version,
    allow_nil: true,
    inclusion: {
      message: 'unsupported version',
      in: RequestMigrations.supported_versions,
    }

  validate do
    next if
      subscriptions == %w[*]

    event_types = EventType.pluck(:event)

    if (subscriptions - event_types).any?
      errors.add :subscriptions, :not_allowed, message: 'unsupported webhook event type for subscription'
    end
  end

  # ipaddrs resolves the endpoint's host to its validated IP addresses (see HostResolver)
  def ipaddrs = HostResolver.new(host).ipaddrs
  def host    = URI.parse(url).host

  def subscribed?(event)
    !(subscriptions & ['*', event]).empty?
  end

  def disable!
    self.subscriptions = []

    save!(validate: false, touch: false)
  end
end
