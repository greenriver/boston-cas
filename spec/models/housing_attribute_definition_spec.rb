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
    it 'orders groups by sort order then name, and definitions by sort order then name' do
      funding = create(:housing_attribute_group, name: 'Funding', sort_order: 20)
      amenities = create(:housing_attribute_group, name: 'amenities', sort_order: 10)
      zed = create(:housing_attribute_group, name: 'Zed', sort_order: 20)
      b = create(:housing_attribute_definition, name: 'B', group: amenities, sort_order: 5)
      a = create(:housing_attribute_definition, name: 'a', group: amenities, sort_order: 5)
      first = create(:housing_attribute_definition, name: 'Z first', group: amenities, sort_order: 1)
      f = create(:housing_attribute_definition, name: 'F', group: funding, sort_order: 0)
      z = create(:housing_attribute_definition, name: 'Z', group: zed, sort_order: 0)

      expect(described_class.grouped(described_class.all)).to eq([[amenities, [first, a, b]], [funding, [f]], [zed, [z]]])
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
        name: 'Sized', group: create(:housing_attribute_group, name: 'Unit'), value_type: 'list',
        definition_values_attributes: { '0' => { value: '', sort_order: 0 }, '1' => { value: 'Small', sort_order: 1 } }
      )

      expect(definition.definition_values.pluck(:value)).to eq(['Small'])
    end

    it 'accepts a value-less attribute with no values' do
      expect(build(:housing_attribute_definition, value_type: 'none')).to be_valid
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

  describe 'value type' do
    it 'accepts only none, list and text' do
      definition = build(:housing_attribute_definition, value_type: 'number')
      expect(definition).not_to be_valid
      expect(definition.errors[:value_type]).to include('is not included in the list')
    end

    it 'refuses to change the type after create, even while unused' do
      definition = create(:housing_attribute_definition, value_type: 'none')

      expect(definition.update(value_type: 'text')).to be(false)
      expect(definition.errors[:value_type]).to eq(['cannot be changed. Delete the attribute and create a new one.'])
      expect(definition.reload.value_type).to eq('none')
    end

    it 'rejects values on a free-text attribute' do
      definition = build(:housing_attribute_definition, :free_text, definition_values_attributes: [{ value: 'One' }])
      expect(definition).not_to be_valid
      expect(definition.errors[:value_type]).to include('must be List of values for an attribute with values')
    end
  end

  describe 'sort order' do
    it 'requires an integer' do
      expect(build(:housing_attribute_definition, sort_order: nil).tap(&:valid?).errors[:sort_order]).to eq(["can't be blank"])
      expect(build(:housing_attribute_definition, sort_order: 'abc').tap(&:valid?).errors[:sort_order]).to eq(['is not a number'])
    end

    it 'rejects a value outside 0..1,000,000 instead of raising a range error on save' do
      too_big = build(:housing_attribute_definition, sort_order: 3_000_000_000)
      expect(too_big.save).to be(false)
      expect(too_big.errors[:sort_order]).to include('must be less than or equal to 1000000')
      expect(build(:housing_attribute_definition, sort_order: -1).tap(&:valid?).errors[:sort_order]).to include('must be greater than or equal to 0')
      expect(build(:housing_attribute_definition, sort_order: 1_000_000)).to be_valid
    end
  end

  describe 'group' do
    it 'requires a group and rejects a deleted one' do
      expect(build(:housing_attribute_definition, group: nil).tap(&:valid?).errors[:group]).to include('must exist')

      deleted = create(:housing_attribute_group).tap(&:destroy)
      expect(build(:housing_attribute_definition, group: deleted).tap(&:valid?).errors[:group]).to eq(['has been deleted'])
    end
  end

  describe '#destroy' do
    let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Monthly Rent') }

    it 'soft-deletes an unused definition and its values, removes its restrictions, and frees the name' do
      create(:housing_attribute_applicability, definition: definition)
      value_ids = definition.definition_values.pluck(:id)

      expect(definition.destroy).to be_truthy
      expect(described_class.find_by(id: definition.id)).to be_nil
      expect(HousingAttributeDefinitionValue.where(id: value_ids)).to be_empty
      expect(HousingAttributeApplicability.where(definition_id: definition.id)).to be_empty
      expect(create(:housing_attribute_definition, name: 'MONTHLY RENT').name).to eq('MONTHLY RENT')
      expect(build(:housing_attribute_definition, name: 'monthly rent')).not_to be_valid
    end

    it 'refuses while a row on a deleted unit holds it' do
      unit = create(:unit, building: create(:building))
      create(:housing_attribute, housingable: unit, definition: definition, definition_value: definition.definition_values.first)
      unit.destroy

      expect(definition.destroy).to be(false)
      expect(definition.errors[:base]).to eq(['This attribute is still held by a building, unit (including deleted units) or vacancy submission, so it cannot be deleted.'])
      expect(described_class.find_by(id: definition.id)).to eq(definition)
    end

    it 'refuses while only a vacancy draft holds it as free text' do
      rent = create(:housing_attribute_definition, :free_text)
      create(:vacancy_submission).tap do |vs|
        units = [{ 'housing_attributes' => [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }] }]
        vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
      end

      expect(rent.destroy).to be(false)
      expect(described_class.find_by(id: rent.id)).to eq(rent)
    end
  end

  describe '#text_error' do
    let(:rent) { build(:housing_attribute_definition, :free_text, name: 'Rent') }

    it 'requires text of at most 255 characters on a free-text attribute' do
      expect(rent.text_error('  ')).to eq('Rent needs text')
      expect(rent.text_error('a' * 255)).to be_nil
      expect(rent.text_error("  #{'a' * 255}  ")).to be_nil
      expect(rent.text_error('a' * 256)).to eq('Rent text is too long (maximum is 255 characters)')
    end

    it 'refuses text on list and value-less attributes' do
      expect(build(:housing_attribute_definition, name: 'Laundry').text_error('x')).to eq('Laundry does not take text')
      expect(build(:housing_attribute_definition, :with_values, name: 'Beds').text_error('x')).to eq('Beds does not take text')
      expect(build(:housing_attribute_definition, name: 'Laundry').text_error(nil)).to be_nil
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
      deleted_only = create(:housing_attribute_definition, name: 'Deleted Only', value_type: 'list')
      create(:housing_attribute_definition_value, definition: deleted_only, value: 'Gone').destroy

      expect(described_class.offerable).not_to include(deleted_only)
    end

    it 'keeps value-less definitions and ones with an active value, and drops lists with none' do
      valueless = create(:housing_attribute_definition, name: 'Laundry')
      empty = create(:housing_attribute_definition, name: 'No Choices', value_type: 'list')
      only_retired = create(:housing_attribute_definition, name: 'Retired Only', value_type: 'list')
      create(:housing_attribute_definition_value, definition: only_retired, value: 'Old', active: false)

      text = create(:housing_attribute_definition, :free_text, name: 'Rent')

      expect(described_class.offerable).to contain_exactly(definition, valueless, text)
      expect(empty.offerable_values).to eq([])
    end
  end
end
