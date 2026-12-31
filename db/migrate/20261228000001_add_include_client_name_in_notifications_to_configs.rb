###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddIncludeClientNameInNotificationsToConfigs < ActiveRecord::Migration[8.1]
  def change
    add_column :configs, :include_client_name_in_notifications, :boolean, default: true, null: false
  end
end
