###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddDefinitionRefsToHousingAttributes < ActiveRecord::Migration[8.1]
  def change
    add_reference :housing_attributes, :definition, foreign_key: { to_table: :housing_attribute_definitions }
    add_reference :housing_attributes, :definition_value, foreign_key: { to_table: :housing_attribute_definition_values }
    add_index :housing_attributes,
              'housingable_type, housingable_id, definition_id, COALESCE(definition_value_id, 0)',
              unique: true,
              where: 'deleted_at IS NULL',
              name: 'index_housing_attributes_on_bank_identity'
  end
end
