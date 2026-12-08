###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Units::HousingAttributes', type: :request do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }
  let(:other_unit) { create(:unit, building: building, name: 'Other Unit') }
  let(:utilities) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
  let(:laundry) { create(:housing_attribute_definition, name: 'Laundry') }
  let(:one) { utilities.definition_values.find_by!(value: 'One') }
  let(:two) { utilities.definition_values.find_by!(value: 'Two') }
  let(:user) { create(:user) }

  def sign_in_with(**permissions)
    user.roles << create(:role, **permissions)
    sign_in user
  end

  describe 'without can_edit_units' do
    before { sign_in_with(can_view_units: true) }

    it 'redirects to root without can_edit_units' do
      expect do
        post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: laundry.id } }
      end.not_to change(HousingAttribute, :count)

      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root without can_edit_units even for an unknown row id' do
      get edit_unit_housing_attribute_path(unit, 0)

      expect(response).to redirect_to(root_path)
    end

    it 'redirects the new modal to root' do
      get new_unit_housing_attribute_path(unit)

      expect(response).to redirect_to(root_path)
    end

    it 'redirects update to root and leaves the row unchanged' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_value_ids: [two.id] } }

      expect(response).to redirect_to(root_path)
      expect(unit.housing_attributes.reload.map(&:display_value)).to contain_exactly('One')
    end

    it 'redirects destroy to root and keeps every row' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: two)

      expect do
        delete unit_housing_attribute_path(unit, row)
      end.not_to change(HousingAttribute, :count)

      expect(response).to redirect_to(root_path)
    end

    it 'redirects the values endpoint to root without rendering options' do
      post values_unit_housing_attributes_path(unit), params: { definition_id: utilities.id }

      expect(response).to redirect_to(root_path)
      expect(response.body).not_to include("value=\"#{one.id}\"")
    end
  end

  describe 'with can_edit_units' do
    before { sign_in_with(can_edit_units: true, can_view_units: true) }

    it 'adds two values of one definition' do
      post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: utilities.id, definition_value_ids: [one.id, two.id] } }

      expect(unit.housing_attributes.reload.map(&:display_value)).to contain_exactly('One', 'Two')
      expect(response).to redirect_to(edit_unit_path(unit))
    end

    it 'adds a value-less attribute' do
      post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: laundry.id } }

      expect(unit.housing_attributes.reload.map(&:display_name)).to contain_exactly('Laundry')
    end

    it 're-renders the modal with errors when no value is chosen' do
      expect do
        post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: utilities.id } }
      end.not_to change(HousingAttribute, :count)

      expect(response.body).to include('Choose at least one value')
    end

    it 'offers an inactive definition only if already on the unit' do
      retired = create(:housing_attribute_definition, name: 'Retired Thing', active: false)

      get new_unit_housing_attribute_path(unit)
      expect(response.body).to include('Laundry').or include('Utilities').or include('<select')
      expect(response.body).not_to include('Retired Thing')

      row = create(:housing_attribute, housingable: unit, definition: retired)
      get edit_unit_housing_attribute_path(unit, row)
      expect(response.body).to include('Retired Thing')
    end

    it 'lists active definitions grouped on the new modal' do
      laundry
      get new_unit_housing_attribute_path(unit)

      expect(response.body).to include('<optgroup label="Amenities">')
      expect(response.body).to include('Laundry')
    end

    it 'updates the values for the row definition' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_value_ids: [two.id] } }

      expect(unit.housing_attributes.reload.map(&:display_value)).to contain_exactly('Two')
      expect(response).to redirect_to(edit_unit_path(unit))
    end

    it 'update ignores a posted definition_id' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_id: laundry.id, definition_value_ids: [two.id] } }

      expect(unit.housing_attributes.reload.map(&:definition)).to all(eq(utilities))
      expect(unit.housing_attributes.map(&:display_value)).to contain_exactly('Two')
    end

    it 'removes every row of the definition' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: two)

      delete unit_housing_attribute_path(unit, row)

      expect(unit.housing_attributes.reload).to be_empty
      expect(response).to redirect_to(edit_unit_path(unit))
    end

    it 'cannot edit a row on another unit' do
      row = create(:housing_attribute, housingable: other_unit, definition: utilities, definition_value: one)

      patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_value_ids: [two.id] } }

      expect(response).to have_http_status(:not_found)
      expect(row.reload.definition_value).to eq(one)
    end

    it 'renders held values as selected from the values endpoint' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      two.update!(active: false)
      other_unit_value = create(:housing_attribute_definition_value, definition: utilities, value: 'Three', active: false)

      post values_unit_housing_attributes_path(unit), params: { definition_id: utilities.id }

      expect(response.body).to match(/<option[^>]*selected[^>]*value="#{one.id}"/)
      expect(response.body).not_to match(/value="#{two.id}"/)
      expect(response.body).not_to match(/value="#{other_unit_value.id}"/)
    end

    it 'escapes HTML in attribute names on the unit edit page' do
      xss = create(:housing_attribute_definition, name: '<script>x</script>')
      create(:housing_attribute, housingable: unit, definition: xss)

      get edit_unit_path(unit)

      expect(response.body).not_to include('<script>x</script>')
      expect(response.body).to include('&lt;script&gt;x&lt;/script&gt;')
    end

    it 'renders the unit edit page with valued and value-less attributes' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: two)
      create(:housing_attribute, housingable: unit, definition: laundry)

      get edit_unit_path(unit)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Utilities: One, Two')
      expect(response.body).to match(/Laundry(?!:)/)
      expect(response.body).not_to include('Laundry:')
    end
  end
end
