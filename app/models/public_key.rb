# frozen_string_literal: true

class PublicKey
  include ActiveModel::Model
  include ActiveModel::Attributes

  COLUMNS = {
    'ed25519'    => 'ed25519_public_key',
    'rsa-2048'   => 'public_key',
    'ecdsa-p256' => 'ecdsa_public_key',
    'ecdsa-p384' => 'ecdsa_p384_public_key',
    'ml-dsa-87'  => 'ml_dsa_public_key',
  }.freeze

  attribute :account_id, :uuid
  attribute :algorithm,  :string
  attribute :key,        :string

  def self.all(account)
    account.load_lazy_columns(*COLUMNS.values)

    COLUMNS.keys.map { from(account, it) }
  end

  def self.find(account, algorithm)
    raise Keygen::Error::NotFoundError.new(model: PublicKey.name, id: algorithm) unless
      COLUMNS.key?(algorithm)

    from(account, algorithm)
  end

  # NB(ezekg) keys are base64 encoded for parity with the legacy account meta
  private_class_method def self.from(account, algorithm)
    key = account.public_send(COLUMNS[algorithm])

    new(account:, algorithm:, key: Base64.strict_encode64(key))
  end

  def id         = algorithm
  def persisted? = true

  def account = @account ||= Account.find_by(id: account_id)
  def account=(account)
    self.account_id = account&.id
    @account        = account
  end
end
