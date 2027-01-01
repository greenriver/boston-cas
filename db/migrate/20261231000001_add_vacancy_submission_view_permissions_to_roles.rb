###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddVacancySubmissionViewPermissionsToRoles < ActiveRecord::Migration[8.1]
  PERMISSIONS = [:can_view_all_vacancy_submissions, :can_view_assigned_vacancy_submissions].freeze

  def up
    PERMISSIONS.each do |permission|
      # Role.ensure_permissions_exist, called by earlier migrations, adds a nullable column for
      # every permission in the model.
      add_column :roles, permission, :boolean, default: false, null: false, if_not_exists: true
      change_column_default :roles, permission, false
      change_column_null :roles, permission, false, false
    end
  end

  def down
    PERMISSIONS.each { |permission| remove_column :roles, permission }
  end
end
