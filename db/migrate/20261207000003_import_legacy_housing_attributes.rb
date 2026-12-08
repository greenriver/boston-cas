###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class ImportLegacyHousingAttributes < ActiveRecord::Migration[8.1]
  def up
    HousingAttributeDefinitions::LegacyImport.new(logger: Logger.new($stdout)).call
  end

  def down
    # The imported bank and backfilled ids stay in place.
  end
end
