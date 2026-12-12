###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttribute, type: :model do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }
  let(:valued) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
  let(:other) { create(:housing_attribute_definition, :with_values, name: 'Parking') }
  let(:flag) { create(:housing_attribute_definition, name: 'Laundry') }

  describe 'catalog links' do
    it 'requires a definition on create' do
      row = build(:housing_attribute, housingable: unit, definition: nil, name: nil)
      expect(row).not_to be_valid
      expect(row.errors[:definition]).to include("can't be blank")
    end

    it 'requires a value when the definition has values' do
      row = build(:housing_attribute, housingable: unit, definition: valued, definition_value: nil)
      expect(row).not_to be_valid
      expect(row.errors[:definition_value]).to include("can't be blank")
    end

    it 'rejects a value when the definition has no values' do
      row = build(:housing_attribute, housingable: unit, definition: flag, definition_value: valued.definition_values.first)
      expect(row).not_to be_valid
      expect(row.errors[:definition_value]).to include('must be blank')
    end

    it 'rejects a value that belongs to another definition' do
      row = build(:housing_attribute, housingable: unit, definition: valued, definition_value: other.definition_values.first)
      expect(row).not_to be_valid
      expect(row.errors[:definition_value]).to include('does not belong to Utilities')
    end

    it 'allows two different values of one definition on the same unit' do
      create(:housing_attribute, housingable: unit, definition: valued, definition_value: valued.definition_values.first)
      second = build(:housing_attribute, housingable: unit, definition: valued, definition_value: valued.definition_values.second)
      expect(second).to be_valid
    end

    it 'stores free text on a single line' do
      rent = create(:housing_attribute_definition, :free_text, name: 'Rent')
      row = create(:housing_attribute, housingable: unit, definition: rent, text_value: " $1,200\nper   month ")

      expect(row.reload.text_value).to eq('$1,200 per month')
    end

    it 'displays the current catalog name and value after a rename' do
      row = create(:housing_attribute, housingable: unit, definition: valued, definition_value: valued.definition_values.first)
      valued.update!(name: 'Utility Billing')
      valued.definition_values.first.update!(value: 'Owner pays')
      row.reload
      expect([row.display_name, row.display_value]).to eq(['Utility Billing', 'Owner pays'])
    end

    it 'builds a valued row with the :valued trait' do
      row = create(:housing_attribute, :valued, housingable: unit)
      expect([row.definition.value_type, row.definition_value.definition_id]).to eq(['list', row.definition_id])
    end
  end

  describe 'free text' do
    let(:rent) { create(:housing_attribute_definition, :free_text, name: 'Rent') }

    it 'stores stripped text and requires it' do
      row = create(:housing_attribute, housingable: unit, definition: rent, text_value: "  $1,200 \n")
      expect([row.reload.text_value, row.display_value]).to eq(['$1,200', '$1,200'])
      expect(build(:housing_attribute, housingable: unit, definition: rent, text_value: '   ').tap(&:valid?).errors[:text_value]).to include("can't be blank")
    end

    it 'allows 255 characters and rejects 256' do
      expect(build(:housing_attribute, housingable: unit, definition: rent, text_value: 'a' * 255)).to be_valid
      expect(build(:housing_attribute, housingable: unit, definition: rent, text_value: 'a' * 256)).not_to be_valid
    end

    it 'rejects a catalog value on a free-text attribute and text on other types' do
      other_value = create(:housing_attribute_definition, :with_values).definition_values.first
      expect(build(:housing_attribute, housingable: unit, definition: rent, text_value: 'x', definition_value: other_value).tap(&:valid?).errors[:definition_value]).to include('must be blank')
      laundry = create(:housing_attribute_definition, name: 'Laundry')
      expect(build(:housing_attribute, housingable: unit, definition: laundry, text_value: 'x').tap(&:valid?).errors[:text_value]).to include('must be blank')
    end
  end
end
