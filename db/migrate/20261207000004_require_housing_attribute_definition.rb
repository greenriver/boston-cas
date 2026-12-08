###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class RequireHousingAttributeDefinition < ActiveRecord::Migration[8.1]
  def change
    change_column_null :housing_attributes, :definition_id, false
  end
end
