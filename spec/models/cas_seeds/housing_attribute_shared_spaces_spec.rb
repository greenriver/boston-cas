###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CasSeeds::HousingAttributeSharedSpaces do
  it 'creates the three shared-space definitions without duplicating on a second run' do
    create(:housing_attribute_definition, name: 'kitchen', group_name: 'Amenities')

    2.times { described_class.new.run! }

    expect(HousingAttributeDefinition.where(group_name: 'Shared Spaces').pluck(:name)).to contain_exactly('Living Room', 'Bathroom')
    expect(HousingAttributeDefinition.where('lower(name) = ?', 'kitchen').count).to eq(1)
  end
end
