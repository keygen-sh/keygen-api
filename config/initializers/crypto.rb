# frozen_string_literal: true

RSA_KEY_SIZE = 2048
RSA_MAX_BYTE_SIZE = RSA_KEY_SIZE / 8 - 11

DEFAULT_SIGNATURE_ALGORITHM = 'ed25519'
SIGNATURE_ALGORITHMS        = %w[
  ed25519
  rsa-pss-sha256
  rsa-sha256
  ecdsa-p256
  ecdsa-p384
  ml-dsa-87
].freeze

# newer algorithms are opt-in, i.e. an account's key pair is only generated on
# request rather than for every account, since most will never use them
OPT_IN_SIGNATURE_ALGORITHMS = %w[
  ecdsa-p384
  ml-dsa-87
].freeze
