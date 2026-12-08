###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Units', type: :request do
  let!(:admin_role) { create(:admin_role) }
  let!(:admin) { create(:user) }

  before do
    admin.roles << admin_role
    sign_in admin
  end

  describe 'POST /units' do
    it 'shows the attribute error and creates nothing when a building attribute cannot be copied' do
      building = create(:building)
      valued = create(:housing_attribute_definition, :with_values, name: 'Furniture')
      create(:housing_attribute, housingable: building, definition: valued, definition_value: valued.definition_values.first)
      other_value = create(:housing_attribute_definition, :with_values, name: 'Parking').definition_values.first
      building.housing_attributes.find_by!(definition: valued).update_column(:definition_value_id, other_value.id)

      expect do
        post units_path, params: { unit: { name: 'Unit 1', building_id: building.id, available: true } }
      end.not_to change(Unit, :count)

      expect(HousingAttribute.with_deleted.where(housingable_type: 'Unit')).to be_empty
      expect(response.body).to include('does not belong to Furniture')
    end
  end
end
