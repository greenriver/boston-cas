###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class RunLegacyHousingAttributeImport < ActiveRecord::Migration[8.1]
  def up
    # The import runs in 20261209000002, after the placement column exists.
  end

  def down
    # Reversed by 20261209000002.
  end
end
