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

  describe 'bank links' do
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

    it 'displays the current bank name and value after a rename' do
      row = create(:housing_attribute, housingable: unit, definition: valued, definition_value: valued.definition_values.first)
      valued.update!(name: 'Utility Billing')
      valued.definition_values.first.update!(value: 'Owner pays')
      row.reload
      expect([row.display_name, row.display_value]).to eq(['Utility Billing', 'Owner pays'])
    end

    it 'builds a valued row with the :valued trait' do
      row = create(:housing_attribute, :valued, housingable: unit)
      expect([row.definition.has_values, row.definition_value.definition_id]).to eq([true, row.definition_id])
    end
  end

  describe 'definition in_use?' do
    it 'is true once a row references the definition and blocks changing has_values' do
      create(:housing_attribute, housingable: unit, definition: flag)
      flag.has_values = true
      expect(flag).to be_in_use
      expect(flag).not_to be_valid
      expect(flag.errors[:has_values]).to be_present
    end
  end
end
