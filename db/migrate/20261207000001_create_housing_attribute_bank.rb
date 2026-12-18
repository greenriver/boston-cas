###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class CreateHousingAttributeBank < ActiveRecord::Migration[8.1]
  def change
    create_table :housing_attribute_definitions do |t|
      t.string :name, null: false
      t.string :group_name, null: false
      t.integer :sort_order, null: false, default: 0
      t.boolean :has_values, null: false, default: false
      t.boolean :active, null: false, default: true
      t.timestamps
      t.datetime :deleted_at
      t.index 'lower(name)', unique: true, where: 'deleted_at IS NULL', name: 'index_housing_attribute_definitions_on_lower_name'
    end

    create_table :housing_attribute_definition_values do |t|
      t.references :definition, null: false, foreign_key: { to_table: :housing_attribute_definitions }
      t.string :value, null: false
      t.integer :sort_order, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.timestamps
      t.datetime :deleted_at
      t.index 'definition_id, lower(value)', unique: true, where: 'deleted_at IS NULL', name: 'index_housing_attribute_definition_values_on_lower_value'
    end

    create_table :housing_attribute_applicabilities do |t|
      t.references :definition, null: false, foreign_key: { to_table: :housing_attribute_definitions }
      t.string :field, null: false
      t.string :value, null: false
      t.timestamps
      t.index [:definition_id, :field, :value], unique: true, name: 'index_housing_attribute_applicabilities_unique'
    end
  end
end
