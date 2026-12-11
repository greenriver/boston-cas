###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class ImportLegacyHousingAttributes < ActiveRecord::Migration[8.1]
  def up
    # The import runs in 20261208000002, after groups and value types exist.
  end

  def down
    # The imported catalog and backfilled ids stay in place.
  end
end
