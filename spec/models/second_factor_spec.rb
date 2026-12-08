# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe SecondFactor, type: :model do
  let(:account) { create(:account) }

  it_behaves_like :environmental
  it_behaves_like :accountable
  it_behaves_like :encryptable

  describe '#backup_codes' do
    it 'should not generate backup codes when disabled' do
      second_factor = create(:second_factor, account:)

      expect(second_factor.backup_codes).to be_nil
      expect(second_factor.backup_code_digests).to be_empty
    end

    it 'should generate backup codes when enabled' do
      second_factor = create(:second_factor, account:)
      second_factor.update!(enabled: true)

      expect(second_factor.backup_codes.size).to eq SecondFactor::BACKUP_CODE_COUNT
      expect(second_factor.backup_codes).to all match(/\A[a-z2-7]{4}(-[a-z2-7]{4}){3}\z/)
      expect(second_factor.backup_codes.uniq.size).to eq SecondFactor::BACKUP_CODE_COUNT
    end

    it 'should not persist raw backup codes' do
      second_factor = create(:second_factor, account:, enabled: true)
      codes         = second_factor.backup_codes

      expect(second_factor.backup_code_digests.size).to eq SecondFactor::BACKUP_CODE_COUNT
      expect(second_factor.backup_code_digests & codes).to be_empty
      expect(SecondFactor.find(second_factor.id).backup_codes).to be_nil
    end

    it 'should clear backup codes when disabled' do
      second_factor = create(:second_factor, account:, enabled: true)
      second_factor.update!(enabled: false)

      expect(second_factor.backup_codes).to be_nil
      expect(second_factor.backup_code_digests).to be_empty
    end
  end

  describe '#verify' do
    let(:second_factor) { create(:second_factor, account:, enabled: true) }

    it 'should verify a valid otp' do
      otp = ROTP::TOTP.new(second_factor.secret).now

      expect(second_factor.verify(otp)).to be_truthy
      expect(second_factor.backup_code_digests.size).to eq SecondFactor::BACKUP_CODE_COUNT
    end

    it 'should not verify an invalid otp' do
      expect(second_factor.verify('000000')).to be_falsey
    end

    it 'should verify a valid backup code' do
      code = second_factor.backup_codes.first

      expect(second_factor.verify(code)).to be_truthy
    end

    it 'should verify a backup code regardless of formatting' do
      code = second_factor.backup_codes.first

      expect(second_factor.verify(" #{code.delete('-').upcase} ")).to be_truthy
    end

    it 'should consume a backup code' do
      code, other = second_factor.backup_codes

      expect(second_factor.verify(code)).to be_truthy
      expect(second_factor.reload.backup_code_digests.size).to eq SecondFactor::BACKUP_CODE_COUNT - 1

      expect(second_factor.verify(code)).to be_falsey
      expect(second_factor.verify(other)).to be_truthy
    end

    it 'should not verify an invalid backup code' do
      expect(second_factor.verify('aaaa-bbbb-cccc-dddd')).to be_falsey
      expect(second_factor.verify('')).to be_falsey
      expect(second_factor.verify(nil)).to be_falsey
    end

    it 'should not verify a backup code digest' do
      digest = second_factor.backup_code_digests.first

      expect(second_factor.verify(digest)).to be_falsey
    end

    it 'should not verify a backup code when disabled' do
      code = second_factor.backup_codes.first
      second_factor.update_columns(enabled: false)

      expect(second_factor.verify(code)).to be_falsey
    end
  end

  describe '#environment=', only: :ee do
    context 'on create' do
      it 'should apply default environment matching user' do
        environment = create(:environment, account:)
        user     = create(:user, account:, environment:)
        second_factor     = create(:second_factor, account:, user:)

        expect(second_factor.environment).to eq user.environment
      end

      it 'should not raise when environment matches user' do
        environment = create(:environment, account:)
        user     = create(:user, account:, environment:)

        expect { create(:second_factor, account:, environment:, user:) }.to_not raise_error
      end

      it 'should raise when environment does not match user' do
        environment = create(:environment, account:)
        user     = create(:user, account:, environment: nil)

        expect { create(:second_factor, account:, environment:, user:) }.to raise_error ActiveRecord::RecordInvalid
      end
    end

    context 'on update' do
      it 'should not raise when environment matches user' do
        environment = create(:environment, account:)
        second_factor     = create(:second_factor, account:, environment:)

        expect { second_factor.update!(user: create(:user, account:, environment:)) }.to_not raise_error
      end

      it 'should raise when environment does not match user' do
        environment = create(:environment, account:)
        second_factor     = create(:second_factor, account:, environment:)

        expect { second_factor.update!(user: create(:user, account:, environment: nil)) }.to raise_error ActiveRecord::RecordInvalid
      end
    end
  end
end
