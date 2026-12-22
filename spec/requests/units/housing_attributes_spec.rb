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
  let(:amenities) { create(:housing_attribute_group, name: 'Amenities') }
  let(:utilities) { create(:housing_attribute_definition, :with_values, :allow_multiple, name: 'Utilities', group: amenities) }
  let(:laundry) { create(:housing_attribute_definition, name: 'Laundry', group: amenities) }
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
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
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

      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One', 'Two')
      expect(response).to redirect_to(edit_unit_path(unit))
    end

    context 'with a list that takes one value' do
      let(:values) { heating.definition_values.order(:sort_order).to_a }
      let(:heating) { create(:housing_attribute_definition, :with_values, name: 'Heating', group: amenities) }

      def value_select
        Nokogiri::HTML(response.body).at_css("select.jValues[name='housing_attribute[definition_value_ids][]']")
      end

      it 'refuses two values and re-renders a single select' do
        expect do
          post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: heating.id, definition_value_ids: values.map(&:id) } }
        end.not_to change(HousingAttribute, :count)

        expect(response.body).to include('Heating takes only one value')
        expect(value_select['multiple']).to be_nil
      end

      it 'edits the held value through a single select' do
        row = create(:housing_attribute, housingable: unit, definition: heating, definition_value: values.first)

        get edit_unit_housing_attribute_path(unit, row)
        expect(value_select['multiple']).to be_nil
        expect(value_select.css('option[selected]').map(&:text)).to eq(['One'])

        patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_value_ids: [values.second.id] } }
        expect(unit.housing_attributes.reload.map { _1.definition_value.value }).to contain_exactly('Two')
      end

      it 'tells the add form which lists allow multiple values' do
        heating
        utilities
        get new_unit_housing_attribute_path(unit)

        options = Nokogiri::HTML(response.body).css('select.jDefinition option[data-value-type=list]').to_h { |option| [option.text, option['data-allow-multiple']] }
        expect(options).to eq('Heating' => 'false', 'Utilities' => 'true')
      end
    end

    it 'adds a value-less attribute' do
      post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: laundry.id } }

      expect(unit.housing_attributes.reload.map { _1.definition.name }).to contain_exactly('Laundry')
    end

    it 're-renders the modal with errors when no value is chosen' do
      expect do
        post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: utilities.id } }
      end.not_to change(HousingAttribute, :count)

      expect(response.body).to include('Choose at least one value')
      expect(Nokogiri::HTML(response.body).at_css('select.jValues')['data-placeholder']).to eq('Please choose')
    end

    it 'offers an inactive definition only if already on the unit' do
      laundry
      retired = create(:housing_attribute_definition, name: 'Retired Thing', active: false)

      get new_unit_housing_attribute_path(unit)
      expect(response.body).to include('Laundry')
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

      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
      expect(response).to redirect_to(edit_unit_path(unit))
    end

    it 'update ignores a posted definition_id' do
      row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { definition_id: laundry.id, definition_value_ids: [two.id] } }

      expect(unit.housing_attributes.reload.map(&:definition)).to all(eq(utilities))
      expect(unit.housing_attributes.map { _1.definition_value&.value }).to contain_exactly('Two')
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

    describe 'modal inputs' do
      let(:page) { Nokogiri::HTML(response.body) }
      let(:values_name) { 'housing_attribute[definition_value_ids][]' }

      it 'marks each attribute option with its value type and starts with Values hidden' do
        laundry
        utilities
        get new_unit_housing_attribute_path(unit)

        expect(page.at_css("select.select2 option[value='#{laundry.id}']")['data-value-type']).to eq('none')
        expect(page.at_css("select.select2 option[value='#{utilities.id}']")['data-value-type']).to eq('list')
        expect(page.at_css('.jValuesWrapper')['class']).to include('d-none')
        expect(page.at_css("select[name='#{values_name}']")['disabled']).not_to be_nil
      end

      it 'leaves out list attributes with no active value from the Attribute select' do
        laundry
        utilities
        empty = create(:housing_attribute_definition, name: 'No Choices', value_type: 'list')
        only_retired = create(:housing_attribute_definition, name: 'Retired Only', value_type: 'list')
        create(:housing_attribute_definition_value, definition: only_retired, value: 'Old', active: false)
        get new_unit_housing_attribute_path(unit)

        ids = page.css('select.select2 option').map { _1['value'] }
        expect(ids).to include(laundry.id.to_s, utilities.id.to_s)
        expect(ids).not_to include(empty.id.to_s, only_retired.id.to_s)
      end

      it 'leaves out the Values field when editing a value-less attribute' do
        row = create(:housing_attribute, housingable: unit, definition: laundry)
        get edit_unit_housing_attribute_path(unit, row)

        expect(page.at_css("select[name='#{values_name}']")).to be_nil
        expect(page.css('label').map { _1.text.strip }).not_to include('Values')
      end

      it 'shows Values as a select2 multi-select when editing an attribute with values' do
        row = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
        get edit_unit_housing_attribute_path(unit, row)

        select = page.at_css("select.select2[multiple][name='#{values_name}']")
        expect(select.css('option[selected]').map(&:text)).to eq(['One'])
        expect(select['disabled']).to be_nil
      end
    end

    describe 'edit buttons on the unit page' do
      let(:page) { Nokogiri::HTML(response.body) }

      it 'offers Edit only for attributes with values, and Remove for both' do
        plain = create(:housing_attribute, housingable: unit, definition: laundry)
        valued = create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
        get edit_unit_path(unit)

        expect(page.at_css("a[href='#{edit_unit_housing_attribute_path(unit, valued)}']")).not_to be_nil
        expect(page.at_css("a[href='#{edit_unit_housing_attribute_path(unit, plain)}']")).to be_nil
        [plain, valued].each do |row|
          expect(page.at_css("a[href='#{unit_housing_attribute_path(unit, row)}'][data-method='delete']")).not_to be_nil
        end
      end
    end

    describe 'free text' do
      let(:page) { Nokogiri::HTML(response.body) }
      let(:rent) { create(:housing_attribute_definition, :free_text, name: 'Rent', group: amenities) }

      it 'marks the free-text option and renders a hidden, capped text box with the hint' do
        rent
        get new_unit_housing_attribute_path(unit)

        expect(page.at_css("select.select2 option[value='#{rent.id}']")['data-value-type']).to eq('text')
        input = page.at_css("input[name='housing_attribute[text_value]']")
        expect([input['maxlength'], input['disabled']]).to eq(['255', 'disabled'])
        expect(input.ancestors('.jTextWrapper').first['class']).to include('d-none')
        expect(page.text).to include('Do not enter client information.')
      end

      it 'adds the attribute with its text, and refuses blank text' do
        post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: rent.id, text_value: '   ' } }
        expect(unit.housing_attributes.reload).to be_empty
        expect(response.body).to include('Rent needs text')

        post unit_housing_attributes_path(unit), params: { housing_attribute: { definition_id: rent.id, text_value: ' $1,200 ' } }
        expect(unit.housing_attributes.reload.pluck(:definition_id, :text_value)).to eq([[rent.id, '$1,200']])
      end

      it "carries the unit's stored text on its option in the Add modal, and none on other free-text options" do
        create(:housing_attribute, housingable: unit, definition: rent, text_value: '$1,200')
        create(:housing_attribute, housingable: other_unit, definition: rent, text_value: '$900')
        deposit = create(:housing_attribute_definition, :free_text, name: 'Deposit', group: amenities)
        get new_unit_housing_attribute_path(unit)

        expect(page.at_css("select.select2 option[value='#{rent.id}']")['data-text']).to eq('$1,200')
        expect(page.at_css("select.select2 option[value='#{deposit.id}']")['data-text']).to be_nil
      end

      it 'edits the text in place from a prefilled modal' do
        row = create(:housing_attribute, housingable: unit, definition: rent, text_value: '$1,200')
        get edit_unit_housing_attribute_path(unit, row)
        expect(page.at_css("input[name='housing_attribute[text_value]']")['value']).to eq('$1,200')

        patch unit_housing_attribute_path(unit, row), params: { housing_attribute: { text_value: '$1,300' } }
        expect(unit.housing_attributes.reload.pluck(:id, :text_value)).to eq([[row.id, '$1,300']])
      end

      it 'lists the text with an Edit button on the unit page and escapes markup' do
        row = create(:housing_attribute, housingable: unit, definition: rent, text_value: '<b>$1,200</b>')
        create(:housing_attribute, housingable: unit, definition: laundry)
        get edit_unit_path(unit)

        item = page.css('li').find { _1.text.include?('Rent:') }
        expect(item.at_css('span').text).to eq('Rent: <b>$1,200</b>')
        expect(item.at_css('b')).to be_nil
        expect(item.at_css("a[href='#{edit_unit_housing_attribute_path(unit, row)}']")).not_to be_nil
        laundry_item = page.css('li').find { _1.text.include?('Laundry') }
        expect(laundry_item.css('a').map { _1.text.strip }).to eq(['Remove'])
      end

      it 'renders the unit page when a row points at a deleted definition' do
        create(:housing_attribute, housingable: unit, definition: rent, text_value: '$1,200')
        rent.update_column(:deleted_at, Time.current)

        get edit_unit_path(unit)

        expect(response).to have_http_status(:ok)
        expect(page.css('li').map(&:text).grep(/Rent/)).to be_empty
      end
    end

    describe 'updating without a housing_attribute key' do
      it 'leaves a value-less row in place and redirects to the unit page' do
        row = create(:housing_attribute, housingable: unit, definition: laundry)

        expect { patch unit_housing_attribute_path(unit, row) }.not_to(change { unit.housing_attributes.pluck(:id, :definition_id) })
        expect(response).to redirect_to(edit_unit_path(unit))
      end

      it 'shows the validation error instead of a 400 and keeps the held value for a row with values' do
        create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
        row = unit.housing_attributes.find_by!(definition: utilities)
        patch unit_housing_attribute_path(unit, row)

        expect(response.body).to include('Choose at least one value')
        expect(unit.housing_attributes.where(definition: utilities).pluck(:definition_value_id)).to eq([one.id])
      end
    end
  end
end
