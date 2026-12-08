###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module CasSeeds
  class HousingAttributeSharedSpaces
    GROUP_NAME = 'Shared Spaces'

    def run!
      ['Kitchen', 'Living Room', 'Bathroom'].each do |name|
        next if HousingAttributeDefinition.exists?(['lower(name) = ?', name.downcase])

        HousingAttributeDefinition.create!(name: name, group_name: GROUP_NAME, has_values: false)
      end
    end
  end
end
