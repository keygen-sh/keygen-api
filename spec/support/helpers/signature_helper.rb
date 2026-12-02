class SignatureHelper
  class InvalidSignatureHeaderError < StandardError; end

  SIGNATURE_RE = %r{
    \A
    (keyid="(?<keyid>[^"]+)")?
    (\s*,\s*)
    (algorithm="(?<algorithm>[^"]+)")
    (\s*,\s*)
    (signature="(?<signature>[^"]+)")
    (\s*,\s*)
    (headers="(?<headers>[^"]+)")
    (\s*;\s*)?
    \z
  }xi

  def self.parse(signature_header)
    attrs = SIGNATURE_RE.match(signature_header)
    raise InvalidSignatureHeaderError, 'invalid signature header' if
      attrs.nil?

    keyid     = attrs[:keyid]
    algorithm = attrs[:algorithm]
    signature = attrs[:signature]
    headers   = attrs[:headers].split(' ')

    {
      keyid: keyid,
      algorithm: algorithm,
      signature: signature,
      headers: headers,
    }
  end

  def self.verify(account:, method:, host:, uri:, body:, signature_algorithm:, signature_header:, digest_header:, date_header:)
    sig_attrs = self.parse(signature_header)

    return false if
      sig_attrs[:keyid].present? && sig_attrs[:keyid] != account.id

    return false if
      sig_attrs[:algorithm] != signature_algorithm

    return false if
      !sig_attrs[:signature].present?

    sig_bytes    = Base64.strict_decode64(sig_attrs[:signature])
    sha256       = OpenSSL::Digest::SHA256.new
    digest       = self.digest(body:, signature_algorithm:)
    signing_data = [
      "(request-target): #{method.downcase} #{uri.presence || '/'}",
      "host: #{host}",
      "date: #{date_header}",
      "digest: #{digest}",
    ].join("\n")

    return false if
      digest != digest_header

    ok = false

    case signature_algorithm
    when 'ed25519'
      verify_key  = Ed25519::VerifyKey.new [account.ed25519_public_key].pack('H*')
      ok          = verify_key.verify(sig_bytes, signing_data) rescue false
    when 'rsa-pss-sha256'
      pub = OpenSSL::PKey::RSA.new(account.public_key)
      ok  = pub.verify_pss(sha256, sig_bytes, signing_data, salt_length: :auto, mgf1_hash: 'SHA256') rescue false
    when 'rsa-sha256'
      pub = OpenSSL::PKey::RSA.new(account.public_key)
      ok  = pub.verify(sha256, sig_bytes, signing_data) rescue false
    when 'ecdsa-p256'
      pub = OpenSSL::PKey::EC.new(account.ecdsa_public_key)
      ok  = pub.verify(sha256, sig_bytes, signing_data) rescue false
    when 'ecdsa-p384'
      pub = OpenSSL::PKey::EC.new(account.ecdsa_p384_public_key)
      ok  = pub.verify(OpenSSL::Digest::SHA384.new, sig_bytes, signing_data) rescue false
    when 'ml-dsa-87'
      pub = OpenSSL::PKey.read(account.ml_dsa_public_key)
      ok  = pub.verify(nil, sig_bytes, signing_data) rescue false
    end

    ok
  end

  # cnsa 2.0 algorithms use a sha-512 digest, everything else uses sha-256
  def self.digest(body:, signature_algorithm:)
    if signature_algorithm.in?(%w[ecdsa-p384 ml-dsa-87])
      "sha-512=#{Base64.strict_encode64(OpenSSL::Digest::SHA512.digest(body.presence || ''))}"
    else
      "sha-256=#{Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(body.presence || ''))}"
    end
  end

  def self.verify_legacy(account:, signature:, body:)
    sha256 = OpenSSL::Digest::SHA256.new
    pub    = OpenSSL::PKey::RSA.new(account.public_key)
    sig    = Base64.strict_decode64(signature)

    pub.verify(sha256, sig, body) rescue false
  end
end
