# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe RequestLogger, type: :concern, only: :ee do
  controller_class = Class.new(ActionController::API) do
    include RequestLogger
  end

  let(:controller) { controller_class.new }
  let(:request)    { instance_double(ActionDispatch::Request) }
  let(:response)   { instance_double(ActionDispatch::Response) }

  before do
    allow(controller).to receive(:request).and_return(request)
    allow(controller).to receive(:response).and_return(response)
  end

  describe '#request_log_request_body' do
    it 'returns nil when the request body is empty' do
      allow(request).to receive(:request_parameters).and_return({}.with_indifferent_access)

      expect(controller.send(:request_log_request_body)).to be_nil
    end

    it 'returns nil when the request body has no meta or data keys' do
      allow(request).to receive(:request_parameters).and_return({ 'foo' => 'bar' }.with_indifferent_access)

      expect(controller.send(:request_log_request_body)).to be_nil
    end

    it 'serializes meta and data keys to camel case' do
      allow(request).to receive(:request_parameters).and_return({
        'data' => {
          'type' => 'users',
          'attributes' => { 'first_name' => 'Jane' },
        },
        'meta' => { 'request_id' => 'abc' },
      }.with_indifferent_access)

      body   = controller.send(:request_log_request_body)
      parsed = JSON.parse(body)

      expect(parsed).to eq(
        'data' => {
          'type' => 'users',
          'attributes' => { 'firstName' => 'Jane' },
        },
        'meta' => { 'requestId' => 'abc' },
      )
    end

    it 'redacts sensitive values from request body' do
      allow(request).to receive(:request_parameters).and_return({
        'data' => {
          'type' => 'users',
          'attributes' => {
            'email'    => 'user@example.com',
            'password' => 'supersecretpassword',
            'token'    => 'abcdefghijklmnopqrstuvwxyz',
          },
        },
        'meta' => {
          'otp'    => '123456',
          'secret' => 'a-very-secret-value',
          'auth'   => { 'api_key' => 'topsecretapikey12345' },
        },
      }.with_indifferent_access)

      body   = controller.send(:request_log_request_body)
      parsed = JSON.parse(body)

      expect(parsed).to eq(
        'data' => {
          'type' => 'users',
          'attributes' => {
            'email'    => 'user@example.com',
            'password' => 's...d',
            'token'    => 'abcd...wxyz',
          },
        },
        'meta' => {
          'otp'    => '1...6',
          'secret' => 'a...e',
          'auth'   => { 'apiKey' => 'tops...2345' },
        },
      )
    end

    it 'redacts sensitive values under benign keys from request body' do
      allow(request).to receive(:request_parameters).and_return({
        'data' => {
          'type' => 'webhook-endpoints',
          'attributes' => {
            'url'  => 'https://example.com/webhooks',
            'name' => 'prod-webhooks',
          },
        },
        'meta' => {
          'uri'    => 'otpauth://totp/Keygen:user%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Keygen',
          'bearer' => "admin-#{'a1' * 32}v3",
          'legacy' => ["prod-#{'b2' * 32}v2", "#{'c3' * 16}.#{'d4' * 16}.#{'e5' * 32}v1"],
          'header' => "Bearer activ-#{'f6' * 16}v3",
        },
      }.with_indifferent_access)

      body   = controller.send(:request_log_request_body)
      parsed = JSON.parse(body)

      expect(parsed).to eq(
        'data' => {
          'type' => 'webhook-endpoints',
          'attributes' => {
            'url'  => 'https://example.com/webhooks',
            'name' => 'prod-webhooks',
          },
        },
        'meta' => {
          'uri'    => 'otpa...ygen',
          'bearer' => 'admi...a1v3',
          'legacy' => %w[prod...b2v2 c3c3...e5v1],
          'header' => 'Bear...f6v3',
        },
      )
    end
  end

  describe '#request_log_response_body' do
    it 'returns nil when the response body is empty' do
      allow(response).to receive(:body).and_return('')

      expect(controller.send(:request_log_response_body)).to be_nil
    end

    it 'redacts sensitive values from response body' do
      allow(response).to receive(:content_type).and_return('application/vnd.api+json')
      allow(response).to receive(:body).and_return({
        'data' => {
          'type' => 'licenses',
          'attributes' => {
            'key'         => 'AAAA-BBBB-CCCC-DDDD-EEEE-FFFF',
            'certificate' => '-----BEGIN CERT-----abcdefghij-----END CERT-----',
            'email'       => 'user@example.com',
          },
        },
        'meta' => {
          'secret' => 'topsecretvalue123456',
        },
      }.to_json)

      result = controller.send(:request_log_response_body)
      parsed = JSON.parse(result)

      expect(parsed).to eq(
        'data' => {
          'type' => 'licenses',
          'attributes' => {
            'key'         => 'AAAA...FFFF',
            'certificate' => '----...----',
            'email'       => 'user@example.com',
          },
        },
        'meta' => {
          'secret' => 'tops...3456',
        },
      )
    end

    it 'redacts sensitive values under benign keys from response body' do
      allow(response).to receive(:content_type).and_return('application/vnd.api+json')
      allow(response).to receive(:body).and_return({
        'data' => {
          'type' => 'second-factors',
          'attributes' => {
            'uri'     => 'otpauth://totp/Keygen:user%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Keygen',
            'enabled' => false,
          },
        },
        'meta' => {
          'bearer' => "env-#{'a1' * 32}v3",
          'name'   => 'env-staging',
        },
      }.to_json)

      result = controller.send(:request_log_response_body)
      parsed = JSON.parse(result)

      expect(parsed).to eq(
        'data' => {
          'type' => 'second-factors',
          'attributes' => {
            'uri'     => 'otpa...ygen',
            'enabled' => false,
          },
        },
        'meta' => {
          'bearer' => 'env-...a1v3',
          'name'   => 'env-staging',
        },
      )
    end

    it 'returns raw text for text responses' do
      allow(response).to receive(:content_type).and_return('text/plain')
      allow(response).to receive(:body).and_return('hello world')

      expect(controller.send(:request_log_response_body)).to eq 'hello world'
    end

    it 'returns nil for binary responses' do
      allow(response).to receive(:content_type).and_return('application/octet-stream')
      allow(response).to receive(:body).and_return('binarydata')

      expect(controller.send(:request_log_response_body)).to be_nil
    end
  end

  describe '#request_log_signature' do
    # encoded signature sizes for each of our signing algorithms
    {
      'ed25519'        => 88,
      'ecdsa-p256'     => 96,
      'ecdsa-p384'     => 140,
      'rsa-sha256'     => 344,
      'rsa-pss-sha256' => 344,
      'ml-dsa-87'      => 6172,
    }.each do |algorithm, size|
      it "middle-truncates #{algorithm} signatures" do
        keyid  = SecureRandom.uuid
        sig    = SecureRandom.alphanumeric(size)
        header = %(keyid="#{keyid}", algorithm="#{algorithm}", signature="#{sig}", headers="(request-target) host date digest")

        allow(response).to receive(:headers).and_return('Keygen-Signature' => header)

        expect(controller.send(:request_log_signature)).to eq(
          %(keyid="#{keyid}", algorithm="#{algorithm}", signature="#{sig.first(16)}...#{sig.last(16)}", headers="(request-target) host date digest"),
        )
      end
    end

    it 'does not truncate signatures that are already short' do
      header = %(keyid="#{SecureRandom.uuid}", algorithm="ed25519", signature="#{'a' * 32}", headers="(request-target) host date digest")

      allow(response).to receive(:headers).and_return('Keygen-Signature' => header)

      expect(controller.send(:request_log_signature)).to eq header
    end

    it 'does not truncate empty signatures' do
      header = %(keyid="#{SecureRandom.uuid}", algorithm="ed25519", signature="", headers="(request-target) host date digest")

      allow(response).to receive(:headers).and_return('Keygen-Signature' => header)

      expect(controller.send(:request_log_signature)).to eq header
    end

    it 'returns nil when the response is not signed' do
      allow(response).to receive(:headers).and_return({})

      expect(controller.send(:request_log_signature)).to be_nil
    end
  end

  describe '#request_log_response_headers' do
    it 'middle-truncates ml-dsa-87 signatures' do
      sig    = Base64.strict_encode64(Random.bytes(4627))
      header = %(keyid="#{SecureRandom.uuid}", algorithm="ml-dsa-87", signature="#{sig}", headers="(request-target) host date digest")

      allow(response).to receive(:headers).and_return(
        'Keygen-Signature' => header,
        'Keygen-Digest' => 'sha-512=abc',
        'Content-Type' => 'application/vnd.api+json',
        'X-Request-Id' => SecureRandom.uuid,
      )

      headers = controller.send(:request_log_response_headers)

      expect(headers).to eq(
        'Keygen-Signature' => controller.send(:request_log_signature),
        'Keygen-Digest' => 'sha-512=abc',
        'Content-Type' => 'application/vnd.api+json',
      )

      expect(headers['Keygen-Signature']).to include %(signature="#{sig.first(16)}...#{sig.last(16)}")
      expect(headers['Keygen-Signature'].size).to be < 256
    end

    it 'middle-truncates ed25519 signatures' do
      sig    = Base64.strict_encode64(Random.bytes(64))
      header = %(keyid="#{SecureRandom.uuid}", algorithm="ed25519", signature="#{sig}", headers="(request-target) host date digest")

      allow(response).to receive(:headers).and_return('Keygen-Signature' => header)

      headers = controller.send(:request_log_response_headers)

      expect(headers.keys).to eq %w[Keygen-Signature]
      expect(headers['Keygen-Signature']).to include %(signature="#{sig.first(16)}...#{sig.last(16)}")
    end

    it 'omits the signature when the response is not signed' do
      allow(response).to receive(:headers).and_return('Content-Type' => 'application/vnd.api+json')

      expect(controller.send(:request_log_response_headers)).to eq 'Content-Type' => 'application/vnd.api+json'
    end
  end
end
