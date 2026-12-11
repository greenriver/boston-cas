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

        group = HousingAttributeGroup.find_or_create_by_name!(GROUP_NAME)
        HousingAttributeDefinition.create!(name: name, group: group, value_type: 'none')
      end
    end
  end
end
