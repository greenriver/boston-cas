###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Buildings::HousingAttributes', type: :request do
  let(:building) { create(:building) }
  let(:laundry) { create(:housing_attribute_definition, name: 'Laundry') }
  let(:user) { create(:user) }

  describe 'without can_edit_buildings' do
    before do
      user.roles << create(:role, can_view_buildings: true)
      sign_in user
    end

    it 'redirects to root without can_edit_buildings' do
      expect do
        post building_housing_attributes_path(building), params: { housing_attribute: { definition_id: laundry.id } }
      end.not_to change(HousingAttribute, :count)

      expect(response).to redirect_to(root_path)
    end
  end

  describe 'with can_edit_buildings' do
    before do
      user.roles << create(:role, can_edit_buildings: true, can_view_buildings: true)
      sign_in user
    end

    it 'adds an attribute and redirects to the building edit page' do
      post building_housing_attributes_path(building), params: { housing_attribute: { definition_id: laundry.id } }

      expect(building.housing_attributes.reload.map(&:display_name)).to contain_exactly('Laundry')
      expect(response).to redirect_to(edit_building_path(building))
    end
  end
end
