# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

describe 'keygen:permissions', type: :task do
  let(:account) { create(:account) }

  describe 'keygen:permissions:licenses:add' do
    let(:task) { 'keygen:permissions:licenses:add' }

    it 'should add permissions to licenses with default permissions' do
      licenses = create_list(:license, 5,
        permissions: License.default_permissions - %w[package.read],
        account:,
      )

      run_task task, 'package.read' do
        licenses.each do |license|
          expect(license.reload.permissions.actions).to match_array License.default_permissions
        end
      end
    end

    it 'should add multiple permissions' do
      license = create(:license, account:, permissions: License.default_permissions - %w[package.read engine.read])

      run_task task, 'package.read', 'engine.read' do
        expect(license.reload.permissions.actions).to match_array License.default_permissions
      end
    end

    it 'should add permissions in batches' do
      licenses = create_list(:license, 5,
        permissions: License.default_permissions - %w[package.read],
        account:,
      )

      stub_env 'BATCH_SIZE', '2'
      stub_env 'BATCH_WAIT', '0'

      run_task task, 'package.read' do
        licenses.each do |license|
          expect(license.reload).to have_permissions 'package.read'
        end
      end
    end

    it 'should not add permissions to licenses with custom permissions' do
      licenses = create_list(:license, 5,
        permissions: %w[license.validate license.read],
        account:,
      )

      run_task task, 'machine.create' do
        licenses.each do |license|
          expect(license.reload.permissions.actions).to match_array %w[license.validate license.read]
        end
      end
    end

    it 'should not add permissions to licenses with a superset of default permissions' do
      license = create(:license, account:, permissions: License.default_permissions - %w[package.read] + %w[account.read])

      run_task task, 'package.read' do
        expect(license.reload).to_not have_permissions 'package.read'
      end
    end

    it 'should not add permissions to licenses with a subset of default permissions' do
      license = create(:license, account:, permissions: License.default_permissions - %w[package.read engine.read])

      run_task task, 'package.read' do
        expect(license.reload).to_not have_permissions 'package.read'
      end
    end

    it 'should not add permissions that are not allowed' do
      licenses = create_list(:license, 5, account:)

      run_task task, 'license.create' do
        licenses.each do |license|
          expect(license.reload.permissions.actions).to match_array License.default_permissions
        end
      end
    end

    it 'should not add permissions to other resources' do
      license = create(:license, account:, permissions: License.default_permissions - %w[package.read])
      user    = create(:user, account:, permissions: User.default_permissions - %w[package.read])
      product = create(:product, account:, permissions: Product.default_permissions - %w[package.read])

      run_task task, 'package.read' do
        expect(license.reload).to have_permissions 'package.read'
        expect(user.reload).to_not have_permissions 'package.read'
        expect(product.reload).to_not have_permissions 'package.read'
      end
    end

    it 'should be idempotent' do
      license = create(:license, account:, permissions: License.default_permissions - %w[package.read])

      run_task task, 'package.read'
      run_task task, 'package.read' do
        expect(license.reload.permissions.actions).to match_array License.default_permissions
      end
    end

    it 'should raise for unknown permissions' do
      expect { run_task task, 'package.reed' }.to raise_error ArgumentError, /unknown permissions: package.reed/
    end

    it 'should raise for unseeded permissions' do
      Permission.where(action: 'package.read').delete_all

      expect { run_task task, 'package.read' }.to raise_error ArgumentError, /missing permissions: package.read/
    end

    it 'should raise without permissions' do
      expect { run_task task }.to raise_error ArgumentError, /permissions are required/
    end

    context 'when an account overrides its default license permissions' do
      let(:default_permissions) { %w[license.validate license.read] }

      before do
        create(:setting, account:, key: 'default_license_permissions', value: default_permissions)
      end

      it 'should add permissions to licenses with the overridden default permissions' do
        license = create(:license, account:)

        run_task task, 'package.read' do
          expect(license.reload.permissions.actions).to match_array [*default_permissions, 'package.read']
        end
      end

      it 'should not add permissions to licenses with our default permissions' do
        license = create(:license, account:, permissions: License.default_permissions - %w[package.read])

        run_task task, 'package.read' do
          expect(license.reload).to_not have_permissions 'package.read'
        end
      end

      it 'should add permissions to licenses of other accounts' do
        license = create(:license, account: create(:account), permissions: License.default_permissions - %w[package.read])

        run_task task, 'package.read' do
          expect(license.reload).to have_permissions 'package.read'
        end
      end
    end
  end

  describe 'keygen:permissions:users:add' do
    let(:task) { 'keygen:permissions:users:add' }

    it 'should add permissions to users with default permissions' do
      user = create(:user, account:, permissions: User.default_permissions - %w[package.read])

      run_task task, 'package.read' do
        expect(user.reload.permissions.actions).to match_array User.default_permissions
      end
    end

    it 'should not add permissions to admins' do
      admin = create(:admin, account:, permissions: Permission::ADMIN_PERMISSIONS - %w[package.read])

      run_task task, 'package.read' do
        expect(admin.reload).to_not have_permissions 'package.read'
      end
    end
  end

  describe 'keygen:permissions:admins:add' do
    let(:task) { 'keygen:permissions:admins:add' }

    it 'should add permissions to admins with default permissions' do
      admin = create(:admin, account:, permissions: Permission::ADMIN_PERMISSIONS - %w[package.read package.create])

      run_task task, 'package.read', 'package.create' do
        expect(admin.reload.permissions.actions).to match_array Permission::ADMIN_PERMISSIONS
      end
    end

    it 'should only add allowed permissions to read only admins' do
      admin = create(:user, :read_only, account:, permissions: Permission::READ_ONLY_PERMISSIONS - %w[package.read])

      run_task task, 'package.read', 'package.create' do
        expect(admin.reload.permissions.actions).to match_array Permission::READ_ONLY_PERMISSIONS
      end
    end

    it 'should not add permissions to users' do
      user = create(:user, account:, permissions: User.default_permissions - %w[package.read])

      run_task task, 'package.read' do
        expect(user.reload).to_not have_permissions 'package.read'
      end
    end
  end

  describe 'keygen:permissions:products:add' do
    let(:task) { 'keygen:permissions:products:add' }

    it 'should add permissions to products with default permissions' do
      product = create(:product, account:, permissions: Product.default_permissions - %w[package.read])

      run_task task, 'package.read' do
        expect(product.reload.permissions.actions).to match_array Product.default_permissions
      end
    end
  end

  describe 'keygen:permissions:environments:add' do
    let(:task) { 'keygen:permissions:environments:add' }

    it 'should add permissions to environments with default permissions' do
      environment = create(:environment, account:, permissions: Environment.default_permissions - %w[package.read])

      run_task task, 'package.read' do
        expect(environment.reload.permissions.actions).to match_array Environment.default_permissions
      end
    end
  end
end
