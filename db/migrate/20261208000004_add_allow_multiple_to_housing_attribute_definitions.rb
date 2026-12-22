###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddAllowMultipleToHousingAttributeDefinitions < ActiveRecord::Migration[8.1]
  def up
    add_column :housing_attribute_definitions, :allow_multiple, :boolean, null: false, default: false
    execute "UPDATE housing_attribute_definitions SET allow_multiple = true WHERE value_type = 'list'"
  end

  def down
    remove_column :housing_attribute_definitions, :allow_multiple
  end
end
