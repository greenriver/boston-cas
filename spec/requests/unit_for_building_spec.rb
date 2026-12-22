###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'UnitForBuilding', type: :request do
  let!(:admin_role) { create(:admin_role) }
  let!(:admin) { create(:user) }
  let(:route) { create(:default_route) }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:building) { create(:building) }

  before do
    admin.roles << admin_role
    sign_in admin
  end

  describe 'POST create' do
    it 'renders the form with the error and creates nothing when the name is blank' do
      expect do
        post program_sub_program_unit_for_building_index_path(program, sub_program),
             params: { unit_for_building: { name: '', building_id: building.id } }
      end.not_to change(Unit, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("Name can't be blank")
      expect(response.body).to include(building.name)
    end

    it 'renders the form with the building error and creates nothing when no building is chosen' do
      expect do
        post program_sub_program_unit_for_building_index_path(program, sub_program),
             params: { unit_for_building: { name: 'Unit 4B', building_id: '' } }
      end.not_to change(Unit, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('Building must exist')
    end

    it 'keeps the posted building selected when the form re-renders' do
      create(:building, name: 'First Building')
      chosen = create(:building, name: 'Chosen Building')

      post program_sub_program_unit_for_building_index_path(program, sub_program),
           params: { unit_for_building: { name: '', building_id: chosen.id } }

      selected = Nokogiri::HTML(response.body).css('select[name="unit_for_building[building_id]"] option[selected]')
      expect(selected.map { |option| option['value'] }).to eq([chosen.id.to_s])
    end

    it 'keeps the posted name when a building attribute cannot be copied' do
      valued = create(:housing_attribute_definition, :with_values, name: 'Furniture')
      create(:housing_attribute, housingable: building, definition: valued, definition_value: valued.definition_values.first)
      other_value = create(:housing_attribute_definition, :with_values, name: 'Parking').definition_values.first
      building.housing_attributes.find_by!(definition: valued).update_column(:definition_value_id, other_value.id)

      post program_sub_program_unit_for_building_index_path(program, sub_program),
           params: { unit_for_building: { name: 'Unit 4B', building_id: building.id } }

      expect(response.body).to include('does not belong to Furniture')
      expect(Nokogiri::HTML(response.body).at_css('input[name="unit_for_building[name]"]')['value']).to eq('Unit 4B')
    end
  end

  describe 'PATCH update' do
    it 're-renders the form with the error and keeps the saved name when the name is blank' do
      unit = create(:unit, building: building, name: 'Unit 4B')

      patch program_sub_program_unit_for_building_path(program, sub_program, unit),
            params: { unit_for_building: { name: '' } }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('can&#39;t be blank')
      expect(unit.reload.name).to eq('Unit 4B')
    end

    it 'ignores a posted building and saves the other fields' do
      unit = create(:unit, building: building, name: 'Unit 4B')

      patch program_sub_program_unit_for_building_path(program, sub_program, unit),
            params: { unit_for_building: { name: 'Unit 5C', building_id: Building.maximum(:id).to_i + 1 } }

      expect(response).to redirect_to(program_sub_program_vouchers_path(program_id: program.id, sub_program_id: sub_program.id))
      expect([unit.reload.name, unit.building_id]).to eq(['Unit 5C', building.id])
    end
  end

  describe 'program access' do
    let(:submitter) { create(:user) }
    let!(:unit) { create(:unit, building: building, name: 'Unit 4B') }

    before do
      submitter.roles << create(:role, can_add_vacancies: true)
      sign_in submitter
    end

    it 'returns not found and leaves the unit alone when the user cannot see the program' do
      submitter.roles << create(:role, can_edit_units: true)

      patch program_sub_program_unit_for_building_path(program, sub_program, unit), params: { unit_for_building: { name: 'Unit 5C' } }

      expect(response).to have_http_status(:not_found)
      expect(unit.reload.name).to eq('Unit 4B')
    end

    it 'returns not found and creates no unit when the user cannot see the program' do
      expect do
        post program_sub_program_unit_for_building_index_path(program, sub_program), params: { unit_for_building: { name: 'Unit 5C', building_id: building.id } }
      end.not_to change(Unit, :count)

      expect(response).to have_http_status(:not_found)
    end

    it 'returns not found when the sub-program belongs to another program' do
      submitter.roles << create(:role, can_view_programs: true, can_edit_units: true)
      other_sub_program = create(:sub_program, program: create(:program, match_route: route))

      patch program_sub_program_unit_for_building_path(program, other_sub_program, unit), params: { unit_for_building: { name: 'Unit 5C' } }

      expect(response).to have_http_status(:not_found)
      expect(unit.reload.name).to eq('Unit 4B')
    end

    it 'redirects to root and leaves the unit alone when the user cannot edit units' do
      submitter.roles << create(:role, can_view_programs: true)

      get edit_program_sub_program_unit_for_building_path(program, sub_program, unit)
      expect(response).to redirect_to(root_path)

      patch program_sub_program_unit_for_building_path(program, sub_program, unit), params: { unit_for_building: { name: 'Unit 5C' } }

      expect(response).to redirect_to(root_path)
      expect(unit.reload.name).to eq('Unit 4B')
    end

    it 'updates the unit when the user can see the program and edit units' do
      submitter.roles << create(:role, can_view_programs: true, can_edit_units: true)

      patch program_sub_program_unit_for_building_path(program, sub_program, unit), params: { unit_for_building: { name: 'Unit 5C' } }

      expect(unit.reload.name).to eq('Unit 5C')
    end

    it 'offers Edit on the vouchers page only to users who can edit units' do
      sub_program.update!(program_type: 'Project-Based', building: building)
      create(:voucher, sub_program: sub_program, unit: unit)
      submitter.roles << create(:role, can_view_programs: true, can_view_vouchers: true, can_edit_vouchers: true)
      edit_links = -> { Nokogiri::HTML(response.body).css('a.jEditUnit').size }

      get program_sub_program_vouchers_path(program, sub_program)
      expect([Nokogiri::HTML(response.body).css('a.jAddUnit').size, edit_links.call]).to eq([1, 0])

      submitter.roles << create(:role, can_edit_units: true)
      get program_sub_program_vouchers_path(program, sub_program)
      expect(edit_links.call).to eq(1)
    end
  end
end
