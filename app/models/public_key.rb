# frozen_string_literal: true

class PublicKey
  include ActiveModel::Model
  include ActiveModel::Attributes

  ALGORITHMS = {
    'ed25519' => {
      column: 'ed25519_public_key',
      signature_algorithms: %w[ed25519],
    },
    'rsa-2048' => {
      column: 'public_key',
      signature_algorithms: %w[rsa-pss-sha256 rsa-sha256],
    },
    'ecdsa-p256' => {
      column: 'ecdsa_public_key',
      signature_algorithms: %w[ecdsa-p256],
    },
    'ecdsa-p384' => {
      column: 'ecdsa_p384_public_key',
      signature_algorithms: %w[ecdsa-p384],
    },
    'ml-dsa-87' => {
      column: 'ml_dsa_public_key',
      signature_algorithms: %w[ml-dsa-87],
    },
  }.freeze

  attribute :account_id, :uuid
  attribute :algorithm,  :string
  attribute :key,        :string

  def self.all(account)
    account.load_public_keys(*ALGORITHMS.values.pluck(:column))

    ALGORITHMS.keys.map { from(account, it) }
  end

  def self.find(account, algorithm)
    raise Keygen::Error::NotFoundError.new(model: PublicKey.name, id: algorithm) unless
      ALGORITHMS.key?(algorithm)

    from(account, algorithm)
  end

  # NB(ezekg) keys are base64 encoded for parity with the legacy account meta
  private_class_method def self.from(account, algorithm)
    column = ALGORITHMS.dig(algorithm, :column)
    value  = account.public_send(column)

    new(account:, algorithm:, key: Base64.strict_encode64(value))
  end

  def id                   = algorithm
  def persisted?           = true
  def signature_algorithms = ALGORITHMS.dig(algorithm, :signature_algorithms)

  def account = @account ||= Account.find_by(id: account_id)
  def account=(account)
    self.account_id = account&.id
    @account        = account
  end
end
