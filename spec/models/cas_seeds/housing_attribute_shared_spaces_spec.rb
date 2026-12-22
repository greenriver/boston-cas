###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CasSeeds::HousingAttributeSharedSpaces do
  it 'creates the three shared-space definitions without duplicating on a second run' do
    create(:housing_attribute_definition, name: 'kitchen', group: create(:housing_attribute_group, name: 'Amenities'))

    2.times { described_class.new.run! }

    expect(HousingAttributeGroup.find_by!(name: 'Shared Spaces').definitions.pluck(:name)).to contain_exactly('Living Room', 'Bathroom')
    expect(HousingAttributeGroup.where(name: 'Shared Spaces').count).to eq(1)
    expect(HousingAttributeDefinition.where('lower(name) = ?', 'kitchen').count).to eq(1)
  end

  it 'applies the definitions it creates to the active match routes only' do
    route = create(:default_route)
    create(:provider_route, active: false)

    described_class.new.run!

    applicabilities = HousingAttributeDefinition.all.map { |definition| definition.applicabilities.pluck(:field, :value) }
    expect(applicabilities).to eq([[['match_route_id', route.id.to_s]]] * 3)
  end

  it 'creates no Shared Spaces group when all three definitions already exist' do
    amenities = create(:housing_attribute_group, name: 'Amenities')
    ['Kitchen', 'Living Room', 'Bathroom'].each { |name| create(:housing_attribute_definition, name: name, group: amenities) }

    described_class.new.run!

    expect(HousingAttributeGroup.where(name: 'Shared Spaces')).to be_empty
  end
end
