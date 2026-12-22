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

  describe 'GET /units/new' do
    it 'renders the form when no building is given' do
      get new_unit_path

      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css('input[name="unit[name]"]')).to be_present
    end

    it 'defaults elevator accessibility from the given building' do
      get new_building_unit_path(create(:building, elevator_accessible_default: true))

      expect(Nokogiri::HTML(response.body).at_css('input[type="checkbox"][name="unit[elevator_accessible]"]')['checked']).to be_present
    end
  end

  describe 'deactivate and restore' do
    let(:viewer) { create(:user) }
    let(:building) { create(:building) }
    let!(:active_unit) { create(:unit, building: building, active: true) }
    let!(:inactive_unit) { create(:unit, building: building, active: false) }

    it 'changes the unit for a user who can edit units' do
      post unit_deactivate_path(active_unit)
      post restore_unit_path(inactive_unit)

      expect([active_unit.reload.active, inactive_unit.reload.active]).to eq([false, true])
    end

    context 'when the user can only view units' do
      before do
        viewer.roles << create(:role, can_view_units: true)
        sign_in viewer
      end

      it 'redirects to root and leaves the unit alone' do
        post unit_deactivate_path(active_unit)
        expect(response).to redirect_to(root_path)

        post restore_unit_path(inactive_unit)
        expect(response).to redirect_to(root_path)

        expect([active_unit.reload.active, inactive_unit.reload.active]).to eq([true, false])
      end

      it 'does not offer Deactivate or Restore' do
        pages = [units_path, units_path(current_tab: 'Inactive'), edit_unit_path(active_unit), edit_unit_path(inactive_unit)].map do |path|
          get path
          expect(response).to have_http_status(:ok)
          response.body
        end

        expect(pages.join).to include(active_unit.name, inactive_unit.name)
        expect(pages.join).not_to include(unit_deactivate_path(active_unit))
        expect(pages.join).not_to include(restore_unit_path(inactive_unit))
      end
    end
  end
end
