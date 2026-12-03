# frozen_string_literal: true

RSA_KEY_SIZE = 2048
RSA_MAX_BYTE_SIZE = RSA_KEY_SIZE / 8 - 11

# ml-dsa requires openssl >= 3.5
OPENSSL_MIN_VERSION = '3.5.0'

unless OpenSSL::OPENSSL_LIBRARY_VERSION.start_with?('OpenSSL ') &&
       Gem::Version.new(OpenSSL::OPENSSL_LIBRARY_VERSION[/\d+\.\d+\.\d+/]) >= Gem::Version.new(OPENSSL_MIN_VERSION)
  raise "OpenSSL >= #{OPENSSL_MIN_VERSION} is required (got #{OpenSSL::OPENSSL_LIBRARY_VERSION})"
end
