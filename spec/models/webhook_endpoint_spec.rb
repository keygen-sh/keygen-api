# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe WebhookEndpoint, type: :model do
  let(:account) { create(:account, :with_ecdsa_p384_key_pair, :with_ml_dsa_87_key_pair) }

  describe '#signature_algorithm=' do
    context 'on create' do
      context 'when not provided' do
        it 'should default to ed25519' do
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ed25519'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end

        it 'should default to the account signature algorithm' do
          account  = create(:account, signature_algorithm: 'ecdsa-p256')
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ecdsa-p256'
          expect(endpoint.reload.signature_algorithm).to eq 'ecdsa-p256'
        end

        it 'should default to ecdsa-p384 for accounts using ecdsa-p384' do
          account  = create(:account, :with_ecdsa_p384_key_pair).tap { it.update!(signature_algorithm: 'ecdsa-p384') }
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ecdsa-p384'
          expect(endpoint.reload.signature_algorithm).to eq 'ecdsa-p384'
        end

        it 'should default to ml-dsa-87 for accounts using ml-dsa-87' do
          account  = create(:account, :with_ml_dsa_87_key_pair).tap { it.update!(signature_algorithm: 'ml-dsa-87') }
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ml-dsa-87'
          expect(endpoint.reload.signature_algorithm).to eq 'ml-dsa-87'
        end
      end

      context 'when provided' do
        %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384].each do |algorithm|
          it "should use #{algorithm}" do
            endpoint = create(:webhook_endpoint, account:, signature_algorithm: algorithm)

            expect(endpoint.signature_algorithm).to eq algorithm
            expect(endpoint.reload.signature_algorithm).to eq algorithm
          end
        end

        it 'should use ml-dsa-87' do
          endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ml-dsa-87')

          expect(endpoint.signature_algorithm).to eq 'ml-dsa-87'
          expect(endpoint.reload.signature_algorithm).to eq 'ml-dsa-87'
        end

        it 'should use ed25519 for accounts using ecdsa-p384' do
          account  = create(:account, :with_ecdsa_p384_key_pair).tap { it.update!(signature_algorithm: 'ecdsa-p384') }
          endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ed25519')

          expect(endpoint.signature_algorithm).to eq 'ed25519'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end

        %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
          it "should not be valid when #{algorithm} (no key pair)" do
            endpoint = build(:webhook_endpoint, account: create(:account), signature_algorithm: algorithm)

            expect(endpoint).to_not be_valid
            expect(endpoint.errors[:signature_algorithm]).to include 'key pair not found'
          end
        end

        it 'should not be valid when unsupported' do
          endpoint = build(:webhook_endpoint, account:, signature_algorithm: 'ecdsa-p521')

          expect(endpoint).to_not be_valid
          expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        end
      end
    end

    context 'on update' do
      it 'should not change when the account signature algorithm changes' do
        endpoint = create(:webhook_endpoint, account:)

        account.update!(signature_algorithm: 'ecdsa-p384')

        expect { endpoint.update!(url: 'https://keygen.example/webhooks') }.to_not(
          change { endpoint.reload.signature_algorithm },
        )

        expect(endpoint.signature_algorithm).to eq 'ed25519'
      end

      it 'should update when supported' do
        endpoint = create(:webhook_endpoint, account:)

        expect { endpoint.update!(signature_algorithm: 'ecdsa-p384') }.to(
          change { endpoint.reload.signature_algorithm }.from('ed25519').to('ecdsa-p384'),
        )
      end

      it 'should update when ml-dsa-87' do
        endpoint = create(:webhook_endpoint, account:)

        expect { endpoint.update!(signature_algorithm: 'ml-dsa-87') }.to(
          change { endpoint.reload.signature_algorithm }.from('ed25519').to('ml-dsa-87'),
        )
      end

      %w[ecdsa-p384 ml-dsa-87].each do |algorithm|
        it "should not update when #{algorithm} (no key pair)" do
          endpoint = create(:webhook_endpoint, account: create(:account))

          expect(endpoint.update(signature_algorithm: algorithm)).to be false
          expect(endpoint.errors[:signature_algorithm]).to include 'key pair not found'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end
      end

      it 'should not update when unsupported' do
        endpoint = create(:webhook_endpoint, account:)

        expect(endpoint.update(signature_algorithm: 'ecdsa-p521')).to be false
        expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
      end
    end
  end
end
