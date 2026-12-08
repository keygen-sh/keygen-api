# frozen_string_literal: true

class SecondFactor < ApplicationRecord
  SECOND_FACTOR_ISSUER = 'Keygen'
  SECOND_FACTOR_IMAGE  = 'https://keygen.sh/images/logomark.png'
  SECOND_FACTOR_DRIFT  = 10

  # backup codes are 80-bit random base32 strings, e.g. "abcd-efgh-ijkl-mnop",
  # which is enough entropy to safely store as an unsalted sha256 digest
  BACKUP_CODE_ALPHABET = [*'a'..'z', *'2'..'7'].freeze
  BACKUP_CODE_LENGTH   = 16
  BACKUP_CODE_COUNT    = 10

  include Environmental
  include Accountable
  include Limitable
  include Orderable
  include Pageable

  encrypts :secret

  belongs_to :user

  has_environment default: -> { user&.environment_id }
  has_account default: -> { user&.account_id }

  # the raw backup codes are ephemeral: they're only available on the instance
  # that generated them, since we only persist their digests
  attr_reader :backup_codes

  before_create :generate_secret!
  before_save :generate_backup_codes!, if: -> { enabled_changed?(to: true) }
  before_save :clear_backup_codes!, if: -> { enabled_changed?(to: false) }

  validates :user,
    scope: { by: :account_id }

  scope :enabled,  -> { where(enabled: true) }
  scope :disabled, -> { where(enabled: false) }

  scope :for_product, -> id { joins(user: :licenses).where(licenses: { product_id: id }).distinct }
  scope :for_user, -> id { joins(:user).where(user: { id: }) }

  def uri
    return nil if enabled?

    totp = ROTP::TOTP.new(secret, issuer: SECOND_FACTOR_ISSUER, image: SECOND_FACTOR_IMAGE)

    totp.provisioning_uri(user.email)
  end

  # verifies a totp, falling back to a single-use backup code
  def verify(otp)
    with_lock do
      verify_totp(otp) || verify_backup_code(otp)
    end
  end

  private

  def verify_totp(otp)
    totp = ROTP::TOTP.new(secret, issuer: SECOND_FACTOR_ISSUER)
    ts   = totp.verify(otp.to_s, drift_behind: SECOND_FACTOR_DRIFT, after: last_verified_at.to_i)

    if ts.present?
      update(last_verified_at: Time.at(ts))
    end

    ts
  end

  # backup codes can only be used once and only while the second factor is enabled
  def verify_backup_code(code)
    return false unless
      enabled?

    digest = digest_backup_code(code)
    return false if
      digest.nil?

    # no short-circuit so that we compare against all digests in constant-time
    matches = backup_code_digests.select { ActiveSupport::SecurityUtils.secure_compare(it, digest) }
    return false if
      matches.empty?

    update(backup_code_digests: backup_code_digests - matches)
  end

  def digest_backup_code(code)
    normalized = code.to_s.downcase.delete('^a-z0-9')
    return nil unless
      normalized.size == BACKUP_CODE_LENGTH

    Digest::SHA256.hexdigest(normalized)
  end

  def generate_backup_codes!
    codes = BACKUP_CODE_COUNT.times.map do
      SecureRandom.alphanumeric(BACKUP_CODE_LENGTH, chars: BACKUP_CODE_ALPHABET)
    end

    self.backup_code_digests = codes.map { digest_backup_code(it) }

    @backup_codes = codes.map { it.scan(/.{4}/).join('-') }
  end

  def clear_backup_codes!
    self.backup_code_digests = []

    @backup_codes = nil
  end

  def generate_secret!
    self.secret = ROTP::Base32.random
  end
end
