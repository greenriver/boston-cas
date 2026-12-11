###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddHousingAttributeGroupsAndValueTypes < ActiveRecord::Migration[8.1]
  def up
    create_table :housing_attribute_groups do |t|
      t.string :name, null: false
      t.integer :sort_order, null: false, default: 0
      t.timestamps
      t.datetime :deleted_at
      t.index 'lower(name)', unique: true, where: 'deleted_at IS NULL', name: 'index_housing_attribute_groups_on_lower_name'
    end
    add_reference :housing_attribute_definitions, :group, foreign_key: { to_table: :housing_attribute_groups }
    add_column :housing_attribute_definitions, :value_type, :string
    add_column :housing_attributes, :text_value, :string, limit: 255

    backfill_groups
    execute <<~SQL.squish
      UPDATE housing_attribute_definitions d
      SET group_id = g.id
      FROM housing_attribute_groups g
      WHERE lower(g.name) = lower(trim(d.group_name))
    SQL
    execute "UPDATE housing_attribute_definitions SET value_type = CASE WHEN has_values THEN 'list' ELSE 'none' END"

    change_column_null :housing_attribute_definitions, :group_id, false
    change_column_null :housing_attribute_definitions, :value_type, false
    add_check_constraint :housing_attribute_definitions, "value_type IN ('none', 'list', 'text')", name: 'housing_attribute_definitions_value_type_check'
    remove_column :housing_attribute_definitions, :group_name
    remove_column :housing_attribute_definitions, :has_values
  end

  def down
    raise ActiveRecord::IrreversibleMigration.new('Free-text attributes exist and cannot be converted back.') if select_value("SELECT EXISTS (SELECT 1 FROM housing_attribute_definitions WHERE value_type = 'text')")

    add_column :housing_attribute_definitions, :group_name, :string
    add_column :housing_attribute_definitions, :has_values, :boolean, default: false
    execute <<~SQL.squish
      UPDATE housing_attribute_definitions d
      SET group_name = g.name, has_values = (d.value_type = 'list')
      FROM housing_attribute_groups g
      WHERE g.id = d.group_id
    SQL
    change_column_null :housing_attribute_definitions, :group_name, false
    change_column_null :housing_attribute_definitions, :has_values, false

    remove_check_constraint :housing_attribute_definitions, name: 'housing_attribute_definitions_value_type_check'
    remove_column :housing_attribute_definitions, :value_type
    remove_reference :housing_attribute_definitions, :group, foreign_key: { to_table: :housing_attribute_groups }
    remove_column :housing_attributes, :text_value
    drop_table :housing_attribute_groups
  end

  private

  def backfill_groups
    execute <<~SQL.squish
      INSERT INTO housing_attribute_groups (name, sort_order, deleted_at, created_at, updated_at)
      SELECT
        (SELECT trim(d2.group_name) FROM housing_attribute_definitions d2
          WHERE lower(trim(d2.group_name)) = s.key ORDER BY d2.id LIMIT 1),
        10 * ROW_NUMBER() OVER (ORDER BY s.min_live_sort NULLS LAST, s.key),
        CASE WHEN s.live_count = 0 THEN now() END,
        now(),
        now()
      FROM (
        SELECT
          lower(trim(group_name)) AS key,
          MIN(sort_order) FILTER (WHERE deleted_at IS NULL) AS min_live_sort,
          COUNT(*) FILTER (WHERE deleted_at IS NULL) AS live_count
        FROM housing_attribute_definitions
        GROUP BY lower(trim(group_name))
      ) s
    SQL
  end
end
