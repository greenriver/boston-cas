###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddVacancyPlacementAndRequiredRules < ActiveRecord::Migration[8.1]
  def change
    add_column :housing_attribute_groups, :vacancy_placement, :string, null: false, default: 'below_details'
    add_check_constraint :housing_attribute_groups, "vacancy_placement IN ('above_details', 'below_details')", name: 'housing_attribute_groups_vacancy_placement_check'

    create_table :housing_attribute_required_rules do |t|
      t.references :definition, null: false, foreign_key: { to_table: :housing_attribute_definitions }
      t.references :trigger_definition, foreign_key: { to_table: :housing_attribute_definitions }
      t.references :trigger_value, foreign_key: { to_table: :housing_attribute_definition_values }
      t.string :match_route_ids, array: true, null: false, default: []
      t.string :program_types, array: true, null: false, default: []
      t.string :building_ids, array: true, null: false, default: []
      t.timestamps
    end
  end
end
