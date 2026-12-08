###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinition, type: :model do
  describe '.applicable_to' do
    let!(:route_three) { create(:default_route) }
    let!(:route_four) { create(:route_four) }

    let!(:everywhere) { create(:housing_attribute_definition, name: 'Everywhere') }
    let!(:only_route_three) { create(:housing_attribute_definition, name: 'Route 3') }
    let!(:project_based) { create(:housing_attribute_definition, name: 'Project-Based') }
    let!(:route_three_or_four_tenant) { create(:housing_attribute_definition, name: 'R3/4 Tenant') }

    before do
      create(:housing_attribute_applicability, definition: only_route_three, field: 'match_route_id', value: route_three.id.to_s)
      create(:housing_attribute_applicability, definition: project_based, field: 'program_type', value: 'Project-Based')
      create(:housing_attribute_applicability, definition: route_three_or_four_tenant, field: 'match_route_id', value: route_three.id.to_s)
      create(:housing_attribute_applicability, definition: route_three_or_four_tenant, field: 'match_route_id', value: route_four.id.to_s)
      create(:housing_attribute_applicability, definition: route_three_or_four_tenant, field: 'program_type', value: 'Tenant-Based')
    end

    it 'returns unrestricted definitions plus those matching every restricted field' do
      result = described_class.applicable_to('match_route_id' => route_four.id.to_s, 'program_type' => 'Tenant-Based')
      expect(result).to contain_exactly(everywhere, route_three_or_four_tenant)
    end

    it 'excludes a definition when only one of its restricted fields matches' do
      result = described_class.applicable_to('match_route_id' => route_three.id.to_s, 'program_type' => 'Project-Based')
      expect(result).to contain_exactly(everywhere, only_route_three, project_based)
    end

    it 'treats a missing context value as not matching a restricted field' do
      result = described_class.applicable_to('match_route_id' => nil, 'program_type' => 'Project-Based')
      expect(result).to contain_exactly(everywhere, project_based)
    end
  end

  describe '.grouped' do
    it 'orders groups by lowest sort_order then name, and definitions within a group' do
      b = create(:housing_attribute_definition, name: 'B', group_name: 'Amenities', sort_order: 5)
      a = create(:housing_attribute_definition, name: 'A', group_name: 'Amenities', sort_order: 5)
      f = create(:housing_attribute_definition, name: 'F', group_name: 'Funding', sort_order: 1)
      z = create(:housing_attribute_definition, name: 'Z', group_name: 'Zed', sort_order: 1)

      expect(described_class.grouped(described_class.all)).to eq([['Funding', [f]], ['Zed', [z]], ['Amenities', [a, b]]])
    end
  end

  describe '#in_use?' do
    let(:definition) { create(:housing_attribute_definition) }

    def draft_with(units)
      create(:vacancy_submission).tap { |vs| vs.update_column(:draft_data, vs.draft_data.merge('units' => units)) }
    end

    it 'is false with no housing attribute rows and no drafts' do
      draft_with([{ 'housing_attributes' => [{ 'definition_id' => definition.id + 1 }] }, { 'name' => 'Voucher 1' }])
      expect(definition).not_to be_in_use
    end

    it 'is true when a vacancy draft unit holds the definition' do
      draft_with([{ 'name' => 'Voucher 1' }, { 'housing_attributes' => [{ 'definition_id' => definition.id, 'definition_value_id' => nil }] }])
      expect(definition).to be_in_use
    end

    it 'stays true after the unit holding the attribute is soft-deleted' do
      unit = create(:unit, building: create(:building))
      create(:housing_attribute, housingable: unit, definition: definition)

      unit.destroy

      expect(definition).to be_in_use
    end
  end

  describe 'validations' do
    it 'rejects a case-insensitive duplicate name' do
      create(:housing_attribute_definition, name: 'Laundry')
      dup = build(:housing_attribute_definition, name: 'laundry')
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to include('has already been taken')
    end

    it 'ignores a blank new value row but keeps a filled one' do
      definition = described_class.create!(
        name: 'Sized', group_name: 'Unit', has_values: true,
        definition_values_attributes: { '0' => { value: '', sort_order: 0 }, '1' => { value: 'Small', sort_order: 1 } }
      )

      expect(definition.definition_values.pluck(:value)).to eq(['Small'])
    end

    it 'rejects values on an attribute without values' do
      definition = build(:housing_attribute_definition, has_values: false)
      definition.definition_values.build(value: 'Stray')

      expect(definition).not_to be_valid
      expect(definition.errors[:has_values]).to include('must be on for an attribute with values')
    end

    it 'accepts a value-less attribute with no values' do
      expect(build(:housing_attribute_definition, has_values: false)).to be_valid
    end

    it 'rejects an unknown applicability field' do
      rule = build(:housing_attribute_applicability, field: 'funding_source_id', value: '1')
      expect(rule).not_to be_valid
      expect(rule.errors[:field]).to include('is not included in the list')
    end

    it 'rejects a program_type that is not a sub-program type' do
      rule = build(:housing_attribute_applicability, field: 'program_type', value: 'Bogus')
      expect(rule).not_to be_valid
      expect(rule.errors[:value]).to include('is not a valid value for this field')
    end

    it 'rejects a match_route_id that is not an existing route' do
      rule = build(:housing_attribute_applicability, field: 'match_route_id', value: '0')
      expect(rule).not_to be_valid
      expect(rule.errors[:value]).to include('is not a valid value for this field')
    end
  end
  describe '.offerable and #offerable_values' do
    let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
    let!(:retired) { create(:housing_attribute_definition_value, definition: definition, value: 'Old', active: false) }

    it 'offers active values, plus retired ones only when held' do
      expect(definition.offerable_values.map(&:value)).to contain_exactly('One', 'Two')
      expect(definition.offerable_values([retired.id])).to include(retired)
      expect(definition.offerable_values([])).not_to include(retired)
    end

    it 'orders offered values by sort order, then by value ignoring case' do
      create(:housing_attribute_definition_value, definition: definition, value: 'Zero', sort_order: 0)
      create(:housing_attribute_definition_value, definition: definition, value: 'apple', sort_order: 1)
      definition.reload

      expect(definition.offerable_values([retired.id]).map(&:value)).to eq(['Old', 'Zero', 'apple', 'One', 'Two'])
    end

    it 'does not offer a definition whose only active value is deleted' do
      deleted_only = create(:housing_attribute_definition, name: 'Deleted Only', has_values: true)
      create(:housing_attribute_definition_value, definition: deleted_only, value: 'Gone').destroy

      expect(described_class.offerable).not_to include(deleted_only)
    end

    it 'keeps value-less definitions and ones with an active value, and drops Has values with none' do
      valueless = create(:housing_attribute_definition, name: 'Laundry')
      empty = create(:housing_attribute_definition, name: 'No Choices', has_values: true)
      only_retired = create(:housing_attribute_definition, name: 'Retired Only', has_values: true)
      create(:housing_attribute_definition_value, definition: only_retired, value: 'Old', active: false)

      expect(described_class.offerable).to contain_exactly(definition, valueless)
      expect(empty.offerable_values).to eq([])
    end
  end
end
