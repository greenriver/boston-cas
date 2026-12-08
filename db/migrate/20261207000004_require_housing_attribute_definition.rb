###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class RequireHousingAttributeDefinition < ActiveRecord::Migration[8.1]
  def up
    # NOT NULL is applied in 20261208000002, after the legacy import runs.
  end

  def down
    # Nothing to undo.
  end
end
