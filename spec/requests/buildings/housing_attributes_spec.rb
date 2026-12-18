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

    it 'redirects to root without can_edit_buildings even for an unknown row id' do
      get edit_building_housing_attribute_path(building, 0)

      expect(response).to redirect_to(root_path)
    end
  end

  describe 'with can_edit_buildings' do
    let(:utilities) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
    let(:one) { utilities.definition_values.find_by!(value: 'One') }
    let(:two) { utilities.definition_values.find_by!(value: 'Two') }

    before do
      user.roles << create(:role, can_edit_buildings: true, can_view_buildings: true)
      sign_in user
    end

    it 'adds an attribute and redirects to the building edit page' do
      post building_housing_attributes_path(building), params: { housing_attribute: { definition_id: laundry.id } }

      expect(building.housing_attributes.reload.map { _1.definition.name }).to contain_exactly('Laundry')
      expect(response).to redirect_to(edit_building_path(building))
    end

    it 'adds a free-text attribute with its text' do
      rent = create(:housing_attribute_definition, :free_text, name: 'Rent')

      post building_housing_attributes_path(building), params: { housing_attribute: { definition_id: rent.id, text_value: ' $1,200 ' } }

      expect(building.housing_attributes.reload.pluck(:definition_id, :text_value)).to eq([[rent.id, '$1,200']])
    end

    it 'updates the values for the row definition' do
      row = create(:housing_attribute, housingable: building, definition: utilities, definition_value: one)

      patch building_housing_attribute_path(building, row), params: { housing_attribute: { definition_value_ids: [two.id] } }

      expect(building.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
      expect(response).to redirect_to(edit_building_path(building))
    end

    it 'removes every row of the definition and keeps other definitions' do
      row = create(:housing_attribute, housingable: building, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: building, definition: utilities, definition_value: two)
      create(:housing_attribute, housingable: building, definition: laundry)

      delete building_housing_attribute_path(building, row)

      expect(building.housing_attributes.reload.map { _1.definition.name }).to contain_exactly('Laundry')
      expect(response).to redirect_to(edit_building_path(building))
    end

    it 'cannot edit a row on another building' do
      other_building = create(:building, name: 'Other Building')
      row = create(:housing_attribute, housingable: other_building, definition: utilities, definition_value: one)

      patch building_housing_attribute_path(building, row), params: { housing_attribute: { definition_value_ids: [two.id] } }

      expect(response).to have_http_status(:not_found)
      expect(row.reload.definition_value).to eq(one)
    end

    it 'offers Edit only for attributes with values on the building edit page' do
      valued_definition = create(:housing_attribute_definition, :with_values, name: 'Utilities')
      plain = create(:housing_attribute, housingable: building, definition: laundry)
      valued = create(:housing_attribute, housingable: building, definition: valued_definition, definition_value: valued_definition.definition_values.first)
      get edit_building_path(building)

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("a[href='#{edit_building_housing_attribute_path(building, valued)}']")).not_to be_nil
      expect(page.at_css("a[href='#{edit_building_housing_attribute_path(building, plain)}']")).to be_nil
      expect(page.at_css("a[href='#{building_housing_attribute_path(building, plain)}'][data-method='delete']")).not_to be_nil
    end
  end
end
