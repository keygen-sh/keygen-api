# frozen_string_literal: true

namespace :keygen do
  desc 'Tasks for managing permissions'
  namespace :permissions do
    # NB(ezekg) models are referenced by name since they aren't loaded yet
    targets = {
      admins:       ['User',        %w[admin developer support_agent sales_agent read_only]],
      environments: ['Environment', %w[environment]],
      products:     ['Product',     %w[product]],
      licenses:     ['License',     %w[license]],
      users:        ['User',        %w[user]],
    }

    # default permissions that can be overridden per-account, by role
    settings = {
      'license' => :default_license_permissions,
      'user'    => :default_user_permissions,
    }

    # adds permissions to roles that still have their default permission set,
    # i.e. roles with a custom permission set are skipped. permissions are
    # inserted in bulk, without loading or saving any models, so that this
    # stays fast for accounts with millions of licenses or users.
    add_permissions = -> model, role_names, new_permissions {
      batch_size = ENV.fetch('BATCH_SIZE') { 1_000 }.to_i
      batch_wait = ENV.fetch('BATCH_WAIT') { 0.1 }.to_f

      raise ArgumentError, 'permissions are required' if
        new_permissions.empty?

      unknown_permissions = new_permissions - Permission::ALL_PERMISSIONS
      raise ArgumentError, "unknown permissions: #{unknown_permissions.join(',')}" if
        unknown_permissions.any?

      missing_permissions = new_permissions - Permission.where(action: new_permissions).pluck(:action)
      raise ArgumentError, "missing permissions: #{missing_permissions.join(',')} (have they been seeded?)" if
        missing_permissions.any?

      add = -> roles, default_permissions, allowed_permissions {
        # a role has the default permission set if it has every default
        # permission and nothing else, not counting the new permissions
        default_ids = Permission.where(action: default_permissions - new_permissions).ids
        new_ids     = Permission.where(action: new_permissions & allowed_permissions).ids
        next 0 if
          default_ids.empty? || new_ids.empty?

        sql = <<~SQL.squish
          INSERT INTO role_permissions (role_id, permission_id, created_at, updated_at)
          SELECT
            default_roles.role_id,
            permissions.id,
            current_timestamp,
            current_timestamp
          FROM
            (
              SELECT
                role_permissions.role_id
              FROM
                role_permissions
              WHERE
                role_permissions.role_id IN (:role_ids)
              GROUP BY
                role_permissions.role_id
              HAVING
                count(*) = :default_count AND
                count(*) FILTER (WHERE role_permissions.permission_id IN (:default_ids)) = :default_count
            ) default_roles
          CROSS JOIN
            permissions
          WHERE
            permissions.id IN (:new_ids)
          ON CONFLICT (role_id, permission_id) DO NOTHING
        SQL

        count = 0

        roles.in_batches(of: batch_size, use_ranges: true) do |batch|
          count += Role.connection.exec_update(
            Role.sanitize_sql([sql, { role_ids: batch.select(:id), default_ids:, new_ids:, default_count: default_ids.size }]),
          )

          sleep batch_wait
        end

        count
      }

      count = 0

      role_names.each do |name|
        roles = Role.where(resource_type: model.name, name:)

        # defaults for licenses and users don't depend on the record, but
        # defaults for admins depend on their role
        subject = settings.key?(name) ? model : model.new(role_attributes: { name: })

        # accounts that override their default permissions are compared
        # against their own defaults, not ours
        overrides = AccountSetting.where(key: settings[name])
                                  .select { it.value.present? }
                                  .to_h { [it.account_id, it.value] }

        count += add.call(
          roles.where.not(account_id: overrides.keys),
          subject.default_permissions,
          subject.allowed_permissions,
        )

        overrides.each do |account_id, default_permissions|
          count += add.call(
            roles.where(account_id:),
            default_permissions,
            subject.allowed_permissions,
          )
        end
      end

      count
    }

    targets.each do |target, (model_name, role_names)|
      desc "Tasks for managing #{target.to_s.singularize} permissions"
      namespace target do
        desc "Add a new set of permissions to all #{target} with default permissions"
        task add: %i[environment] do |_, args|
          permissions = args.extras

          Keygen.logger.info { "Adding #{permissions.join(',')} permissions to #{target}..." }

          count = add_permissions.call(model_name.constantize, role_names, permissions)

          Keygen.logger.info { "Added #{count} permissions to #{target}" }
        end
      end
    end
  end
end
