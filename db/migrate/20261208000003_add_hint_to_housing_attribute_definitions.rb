###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddHintToHousingAttributeDefinitions < ActiveRecord::Migration[8.1]
  def change
    add_column :housing_attribute_definitions, :hint, :text
  end
end
