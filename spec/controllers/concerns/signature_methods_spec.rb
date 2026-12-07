# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe SignatureMethods do
  let(:account) { create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair) }
  let(:signer)  { Class.new { include SignatureMethods }.new }
  let(:params)  {
    {
      account:,
      keyid: nil,
      date: Time.current.httpdate,
      method: 'GET',
      host: 'api.keygen.sh',
      uri: '/v1/ping',
    }
  }

  describe '#generate_digest_header' do
    it 'should use sha-256 by default' do
      digest = signer.generate_digest_header(body: 'test')

      expect(digest).to eq "sha-256=#{Base64.strict_encode64(OpenSSL::Digest::SHA256.digest('test'))}"
    end

    %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 legacy].each do |algorithm|
      it "should use sha-256 for #{algorithm}" do
        digest = signer.generate_digest_header(body: 'test', algorithm:)

        expect(digest).to eq "sha-256=#{Base64.strict_encode64(OpenSSL::Digest::SHA256.digest('test'))}"
      end
    end

    %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
      it "should use sha-512 for #{algorithm}" do
        digest = signer.generate_digest_header(body: 'test', algorithm:)

        expect(digest).to eq "sha-512=#{Base64.strict_encode64(OpenSSL::Digest::SHA512.digest('test'))}"
      end
    end
  end

  describe '#generate_signature_header' do
    it 'should sign using ecdsa-p384' do
      digest = signer.generate_digest_header(body: 'test', algorithm: 'ecdsa-p384')
      header = signer.generate_signature_header(algorithm: 'ecdsa-p384', digest:, **params)

      ok = SignatureHelper.verify(
        account:,
        method: params[:method],
        host: params[:host],
        uri: params[:uri],
        body: 'test',
        signature_algorithm: 'ecdsa-p384',
        signature_header: header,
        digest_header: digest,
        date_header: params[:date],
      )

      expect(ok).to be true
    end

    it 'should sign using ml-dsa-87' do
      digest = signer.generate_digest_header(body: 'test', algorithm: 'ml-dsa-87')
      header = signer.generate_signature_header(algorithm: 'ml-dsa-87', digest:, **params)

      ok = SignatureHelper.verify(
        account:,
        method: params[:method],
        host: params[:host],
        uri: params[:uri],
        body: 'test',
        signature_algorithm: 'ml-dsa-87',
        signature_header: header,
        digest_header: digest,
        date_header: params[:date],
      )

      expect(ok).to be true
    end

    # we never want to send an empty signature for our newer algorithms
    it 'should not return a header when ecdsa-p384 signing fails' do
      allow(signer).to receive(:sign_response_data).and_return(nil)

      digest = signer.generate_digest_header(body: 'test', algorithm: 'ecdsa-p384')
      header = signer.generate_signature_header(algorithm: 'ecdsa-p384', digest:, **params)

      expect(header).to be_nil
    end

    it 'should not return a header when ml-dsa-87 signing fails' do
      allow(signer).to receive(:sign_response_data).and_return(nil)

      digest = signer.generate_digest_header(body: 'test', algorithm: 'ml-dsa-87')
      header = signer.generate_signature_header(algorithm: 'ml-dsa-87', digest:, **params)

      expect(header).to be_nil
    end
  end
end
