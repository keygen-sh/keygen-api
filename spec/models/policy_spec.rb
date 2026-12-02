# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe Policy, type: :model do
  let(:account) { create(:account) }

  it_behaves_like :environmental
  it_behaves_like :accountable

  describe '#environment=', only: :ee do
    context 'on create' do
      it 'should apply default environment matching product' do
        environment = create(:environment, account:)
        product     = create(:product, account:, environment:)
        policy      = create(:policy, account:, product:)

        expect(policy.environment).to eq product.environment
      end

      it 'should not raise when environment matches product' do
        environment = create(:environment, account:)
        product     = create(:product, account:, environment:)

        expect { create(:policy, account:, environment:, product:) }.to_not raise_error
      end

      it 'should raise when environment does not match product' do
        environment = create(:environment, account:)
        product     = create(:product, account:, environment: nil)

        expect { create(:policy, account:, environment:, product:) }.to raise_error ActiveRecord::RecordInvalid
      end
    end

    context 'on update' do
      it 'should not raise when environment matches product' do
        environment = create(:environment, account:)
        policy      = create(:policy, account:, environment:)

        expect { policy.update!(product: create(:product, account:, environment:)) }.to_not raise_error
      end

      it 'should raise when environment does not match product' do
        environment = create(:environment, account:)
        policy      = create(:policy, account:, environment:)

        expect { policy.update!(product: create(:product, account:, environment: nil)) }.to raise_error ActiveRecord::RecordInvalid
      end
    end
  end

  describe '#product=' do
    context 'on build' do
      it 'should denormalize product to licenses' do
        product = create(:product, account:)
        policy = build(:policy, product:, account:, licenses: build_list(:license, 10, account:))

        policy.licenses.each do |license|
          expect(license.product_id).to eq policy.product_id
        end
      end
    end

    context 'on create' do
      it 'should denormalize product to licenses' do
        product = create(:product, account:)
        policy = create(:policy, product:, account:, licenses: build_list(:license, 10, account:))

        policy.licenses.each do |license|
          expect(license.product_id).to eq policy.product_id
        end
      end
    end

    context 'on update' do
      before { Sidekiq::Testing.inline! }
      after  { Sidekiq::Testing.fake! }

      it 'should denormalize product to licenses' do
        product = create(:product, account:)
        policy  = create(:policy, account:, licenses: build_list(:license, 10, account:))

        perform_enqueued_jobs only: Denormalizable::DenormalizeAsyncJob do
          policy.update!(product:)
        end

        policy.reload.licenses.each do |license|
          expect(license.product_id).to eq policy.product_id
        end
      end

      it "should not denormalize product to other policies' licenses" do
        policy = create(:policy, account:, licenses: build_list(:license, 3, account:))
        other  = create(:policy, account:, licenses: build_list(:license, 3, account:))

        perform_enqueued_jobs only: Denormalizable::DenormalizeAsyncJob do
          policy.update!(product: create(:product, account:))
        end

        policy.reload.licenses.each do |license|
          expect(license.product_id).to eq policy.product_id
        end

        other.reload.licenses.each do |license|
          expect(license.product_id).to eq other.product_id
        end
      end
    end
  end

  describe '#scheme=' do
    context 'on create' do
      it 'should be valid when ECDSA_P256_SIGN' do
        policy = build(:policy, :ecdsa_p256_sign, account:)

        expect(policy).to be_valid
      end

      it 'should be valid when ECDSA_P384_SIGN' do
        policy = build(:policy, :ecdsa_p384_sign, account:)

        expect(policy).to be_valid
        expect { policy.save! }.to_not raise_error
        expect(policy.reload.scheme).to eq 'ECDSA_P384_SIGN'
      end

      it 'should be valid when ML_DSA_87_SIGN', :only_ml_dsa do
        policy = build(:policy, :ml_dsa_87_sign, account:)

        expect(policy).to be_valid
        expect { policy.save! }.to_not raise_error
        expect(policy.reload.scheme).to eq 'ML_DSA_87_SIGN'
      end

      it 'should not be valid when ECDSA_P384_SIGN and account is missing key' do
        allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

        policy = build(:policy, :ecdsa_p384_sign, account:)

        expect(policy).to_not be_valid
        expect(policy.errors[:scheme]).to include 'unsupported signing scheme'
      end

      it 'should not be valid when ML_DSA_87_SIGN without ml-dsa support' do
        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        policy = build(:policy, :ml_dsa_87_sign, account:)

        expect(policy).to_not be_valid
        expect(policy.errors[:scheme]).to include 'unsupported signing scheme'
      end

      it 'should not be valid when ML_DSA_87_SIGN and account is missing key', :only_ml_dsa do
        allow(account).to receive(:ml_dsa_private_key).and_return(nil)

        policy = build(:policy, :ml_dsa_87_sign, account:)

        expect(policy).to_not be_valid
        expect(policy.errors[:scheme]).to include 'unsupported signing scheme'
      end

      it 'should not be valid when unsupported' do
        policy = build(:policy, account:, scheme: 'ECDSA_P521_SIGN', encrypted: false)

        expect(policy).to_not be_valid
        expect(policy.errors[:scheme]).to include 'unsupported signing scheme'
      end
    end

    context 'on update' do
      it 'should remain valid when ECDSA_P384_SIGN and account is missing key' do
        policy = create(:policy, :ecdsa_p384_sign, account:)

        allow(account).to receive(:ecdsa_p384_private_key).and_return(nil)

        expect(policy).to be_valid
        expect { policy.update!(name: 'ECDSA P-384') }.to_not raise_error
      end

      it 'should remain valid when ML_DSA_87_SIGN without ml-dsa support', :only_ml_dsa do
        policy = create(:policy, :ml_dsa_87_sign, account:)

        allow(Keygen).to receive(:ml_dsa?).and_return(false)

        expect(policy).to be_valid
        expect { policy.update!(name: 'ML-DSA-87') }.to_not raise_error
      end
    end
  end
end
