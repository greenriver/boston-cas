###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# Runs the legacy import after the groups and value types exist. The import is
# not idempotent (it regroups and recreates Shared Spaces definitions), so it
# runs only on a database with no definitions. It uses the model classes as they
# are when it runs: before a later change to groups, definitions, housing
# attributes or vacancy submissions ships, make this a no-op or independent of
# the models. Rolling back past it means restoring the database: down cannot
# restore the legacy rows and draft keys the import replaced.
class RunLegacyHousingAttributeImportAfterPlacement < ActiveRecord::Migration[8.1]
  def up
    [HousingAttributeGroup, HousingAttributeDefinition, HousingAttribute].each(&:reset_column_information)

    HousingAttributeDefinitions::LegacyImport.new(logger: Logger.new($stdout)).call unless select_value('SELECT EXISTS (SELECT 1 FROM housing_attribute_definitions)')

    change_column_null :housing_attributes, :definition_id, false
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
