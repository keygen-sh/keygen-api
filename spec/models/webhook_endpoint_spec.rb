# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe WebhookEndpoint, type: :model do
  let(:account) { create(:account) }

  describe '#signature_algorithm=' do
    context 'on create' do
      context 'when not provided' do
        it 'should default to ed25519 for legacy accounts' do
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ed25519'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end

        it 'should default to ed25519 for accounts without a signature algorithm' do
          account.update_column(:signature_algorithm, nil) # i.e. an account created before the column existed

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

        it 'should default to ml-dsa-87 for new accounts', :only_ml_dsa do
          account  = create(:account, :cnsa)
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ml-dsa-87'
          expect(endpoint.reload.signature_algorithm).to eq 'ml-dsa-87'
        end

        it 'should default to ecdsa-p384 for new accounts without ml-dsa support' do
          allow(Keygen).to receive(:ml_dsa?).and_return(false)

          account  = create(:account, :cnsa)
          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ecdsa-p384'
          expect(endpoint.reload.signature_algorithm).to eq 'ecdsa-p384'
        end

        it 'should default to ed25519 when the account signature algorithm is no longer supported' do
          account = create(:account, signature_algorithm: 'ecdsa-p384')

          allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

          endpoint = create(:webhook_endpoint, account:)

          expect(endpoint.signature_algorithm).to eq 'ed25519'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end
      end

      context 'when provided' do
        %w[ed25519 rsa-pss-sha256 rsa-sha256 ecdsa-p256 ecdsa-p384].each do |algorithm|
          it "should use #{algorithm} for legacy accounts" do
            endpoint = create(:webhook_endpoint, account:, signature_algorithm: algorithm)

            expect(endpoint.signature_algorithm).to eq algorithm
            expect(endpoint.reload.signature_algorithm).to eq algorithm
          end
        end

        it 'should use ml-dsa-87 for legacy accounts', :only_ml_dsa do
          endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ml-dsa-87')

          expect(endpoint.signature_algorithm).to eq 'ml-dsa-87'
          expect(endpoint.reload.signature_algorithm).to eq 'ml-dsa-87'
        end

        it 'should use ed25519 for new accounts' do
          account  = create(:account, :cnsa)
          endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ed25519')

          expect(account.default_signature_algorithm).to_not eq 'ed25519'
          expect(endpoint.signature_algorithm).to eq 'ed25519'
          expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
        end

        it 'should use ecdsa-p256 for new accounts' do
          account  = create(:account, :cnsa)
          endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ecdsa-p256')

          expect(endpoint.signature_algorithm).to eq 'ecdsa-p256'
          expect(endpoint.reload.signature_algorithm).to eq 'ecdsa-p256'
        end

        it 'should not be valid when unsupported' do
          endpoint = build(:webhook_endpoint, account:, signature_algorithm: 'ecdsa-p521')

          expect(endpoint).to_not be_valid
          expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        end

        it 'should not be valid when ml-dsa-87 without ml-dsa support' do
          allow(Keygen).to receive(:ml_dsa?).and_return(false)

          endpoint = build(:webhook_endpoint, account:, signature_algorithm: 'ml-dsa-87')

          expect(endpoint).to_not be_valid
          expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        end

        it 'should not be valid when ml-dsa-87 and account is missing key', :only_ml_dsa do
          allow(account).to receive(:ml_dsa_private_key).and_return(nil)

          endpoint = build(:webhook_endpoint, account:, signature_algorithm: 'ml-dsa-87')

          expect(endpoint).to_not be_valid
          expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        end

        it 'should not be valid when ecdsa-p384 and account is missing key' do
          allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

          endpoint = build(:webhook_endpoint, account:, signature_algorithm: 'ecdsa-p384')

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

      it 'should not change for new accounts' do
        account  = create(:account, :cnsa)
        endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ed25519')

        expect { endpoint.update!(subscriptions: %w[*]) }.to_not(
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

      it 'should update when ml-dsa-87', :only_ml_dsa do
        endpoint = create(:webhook_endpoint, account:)

        expect { endpoint.update!(signature_algorithm: 'ml-dsa-87') }.to(
          change { endpoint.reload.signature_algorithm }.from('ed25519').to('ml-dsa-87'),
        )
      end

      it 'should not update when unsupported' do
        endpoint = create(:webhook_endpoint, account:)

        expect(endpoint.update(signature_algorithm: 'ecdsa-p521')).to be false
        expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
      end

      it 'should not update when ml-dsa-87 without ml-dsa support' do
        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        endpoint = create(:webhook_endpoint, account:)

        expect(endpoint.update(signature_algorithm: 'ml-dsa-87')).to be false
        expect(endpoint.errors[:signature_algorithm]).to include 'unsupported signature algorithm'
        expect(endpoint.reload.signature_algorithm).to eq 'ed25519'
      end

      it 'should remain valid when unchanged and account is missing key' do
        endpoint = create(:webhook_endpoint, account:, signature_algorithm: 'ecdsa-p384')

        allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

        expect(endpoint).to be_valid
        expect { endpoint.update!(url: 'https://keygen.example/webhooks') }.to_not raise_error
        expect(endpoint.reload.signature_algorithm).to eq 'ecdsa-p384'
      end
    end
  end
end
