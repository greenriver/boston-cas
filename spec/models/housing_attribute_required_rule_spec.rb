###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeRequiredRule, type: :model do
  let!(:route) { create(:default_route) }
  let!(:other_route) { create(:route_four) }
  let!(:amount) { create(:housing_attribute_definition, :free_text, name: 'Rental Amount') }
  let!(:subsidy) { create(:housing_attribute_definition, name: 'Subsidy', value_type: 'list') }
  let!(:none_value) { create(:housing_attribute_definition_value, definition: subsidy, value: 'None') }
  let!(:section_eight) { create(:housing_attribute_definition_value, definition: subsidy, value: 'Section 8') }
  let!(:notes) { create(:housing_attribute_definition, :free_text, name: 'Notes') }
  let!(:flag) { create(:housing_attribute_definition, name: 'Flag') }

  def pair(definition, value: nil, text: nil)
    { 'definition_id' => definition.id, 'definition_value_id' => value&.id, 'text_value' => text }
  end

  describe '#fits_context?' do
    it 'requires every non-empty array to contain the context value' do
      rule = build(:housing_attribute_required_rule, match_route_ids: [route.id.to_s], program_types: ['Project-Based'], building_ids: ['5'])
      context = { 'match_route_id' => route.id.to_s, 'program_type' => 'Project-Based', 'building_id' => '5' }

      expect(rule.fits_context?(context)).to be(true)
      expect(rule.fits_context?(context.merge('match_route_id' => other_route.id.to_s))).to be(false)
      expect(rule.fits_context?(context.merge('program_type' => 'Tenant-Based'))).to be(false)
      expect(rule.fits_context?(context.merge('building_id' => '6'))).to be(false)
    end

    it 'matches any value for an empty array' do
      rule = build(:housing_attribute_required_rule, program_types: ['Project-Based'])

      expect(rule.fits_context?({ 'match_route_id' => '99', 'program_type' => 'Project-Based', 'building_id' => '7' })).to be(true)
    end

    it 'skips ignored fields' do
      rule = build(:housing_attribute_required_rule, building_ids: ['5'])
      context = { 'building_id' => '6' }

      expect(rule.fits_context?(context)).to be(false)
      expect(rule.fits_context?(context, ignore: ['building_id'])).to be(true)
    end

    it 'compares an integer context value with the stored string' do
      rule = build(:housing_attribute_required_rule, building_ids: ['5'])

      expect(rule.fits_context?({ 'building_id' => 5 })).to be(true)
      expect(rule.fits_context?({ 'building_id' => 6 })).to be(false)
    end

    it 'does not match a restricted array when the context value is missing' do
      expect(build(:housing_attribute_required_rule, building_ids: ['5']).fits_context?({ 'building_id' => nil })).to be(false)
    end
  end

  describe '#triggered_by?' do
    it 'is true with no trigger, whatever the pairs' do
      expect(build(:housing_attribute_required_rule).triggered_by?([])).to be(true)
    end

    context 'with a trigger attribute and no trigger value' do
      let(:rule) { build(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy) }

      it 'is true for any chosen list value' do
        expect(rule.triggered_by?([pair(subsidy, value: section_eight)])).to be(true)
      end

      it 'is false for a pair of another attribute and for no pairs' do
        expect(rule.triggered_by?([pair(notes, text: 'x')])).to be(false)
        expect(rule.triggered_by?([])).to be(false)
      end

      it 'is true for a value-less pair and for a text pair on the trigger' do
        expect(build(:housing_attribute_required_rule, definition: amount, trigger_definition: flag).triggered_by?([pair(flag)])).to be(true)
        expect(build(:housing_attribute_required_rule, definition: amount, trigger_definition: notes).triggered_by?([pair(notes, text: 'hi')])).to be(true)
      end

      it 'is false for a blank text pair on a text trigger' do
        expect(build(:housing_attribute_required_rule, definition: amount, trigger_definition: notes).triggered_by?([pair(notes, text: '  ')])).to be(false)
      end

      it 'is false for a list pair with no value chosen' do
        expect(rule.triggered_by?([pair(subsidy)])).to be(false)
      end
    end

    context 'with a trigger value' do
      let(:rule) { build(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value: none_value) }

      it 'is true only for that value' do
        expect(rule.triggered_by?([pair(subsidy, value: none_value)])).to be(true)
        expect(rule.triggered_by?([pair(subsidy, value: section_eight)])).to be(false)
      end

      it 'compares ids given as strings' do
        expect(rule.triggered_by?([{ 'definition_id' => subsidy.id.to_s, 'definition_value_id' => none_value.id.to_s, 'text_value' => nil }])).to be(true)
      end
    end
  end

  describe 'validations' do
    it 'accepts a rule with one part set' do
      expect(build(:housing_attribute_required_rule, program_types: ['Project-Based'])).to be_valid
    end

    it 'rejects a trigger equal to the definition' do
      rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition: amount)

      expect(rule).not_to be_valid
      expect(rule.errors[:trigger_definition]).to eq(['must be a different attribute'])
    end

    it 'rejects a trigger value of another attribute' do
      other = create(:housing_attribute_definition_value, definition: create(:housing_attribute_definition, value_type: 'list'))
      rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value: other)

      expect(rule).not_to be_valid
      expect(rule.errors[:trigger_value]).to eq(['must be a value of the chosen attribute'])
    end

    it 'rejects a trigger value when the trigger is not a list' do
      value = create(:housing_attribute_definition_value, definition: subsidy)
      rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition: flag, trigger_value: value)

      expect(rule).not_to be_valid
      expect(rule.errors[:trigger_value]).to eq(['must be a value of the chosen attribute'])
    end

    it 'rejects a trigger that is missing or deleted' do
      deleted = create(:housing_attribute_definition)
      deleted.destroy!

      [999_999_999, deleted.id].each do |id|
        rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition_id: id)
        expect(rule).not_to be_valid
        expect(rule.errors[:trigger_definition]).to eq(['must be an existing attribute'])
      end
    end

    it 'rejects a trigger definition id that is not all digits' do
      ['abc', "#{subsidy.id}abc"].each do |raw|
        rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition_id: raw)

        expect(rule).not_to be_valid, "expected #{raw.inspect} to be rejected"
        expect(rule.errors[:trigger_definition]).to eq(['must be an existing attribute'])
      end
    end

    it 'rejects a trigger value id that is not all digits' do
      value = create(:housing_attribute_definition_value, definition: subsidy)
      ["#{value.id}abc", " #{value.id}"].each do |raw|
        rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value_id: raw)

        expect(rule).not_to be_valid, "expected #{raw.inspect} to be rejected"
        expect(rule.errors[:trigger_value]).to eq(['must be a value of the chosen attribute'])
      end
    end

    it 'rejects a trigger value id that does not exist' do
      rule = build(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value_id: 999_999_999)

      expect(rule).not_to be_valid
      expect(rule.errors[:trigger_value]).to eq(['must be a value of the chosen attribute'])
    end

    it 'rejects unknown route, program type and building ids on the array attribute' do
      expect(build(:housing_attribute_required_rule, match_route_ids: ['999999999']).tap(&:valid?).errors[:match_route_ids]).to eq(['has a value that is not valid'])
      expect(build(:housing_attribute_required_rule, program_types: ['Nope']).tap(&:valid?).errors[:program_types]).to eq(['has a value that is not valid'])
      expect(build(:housing_attribute_required_rule, building_ids: ['999999999']).tap(&:valid?).errors[:building_ids]).to eq(['has a value that is not valid'])
    end

    it 'accepts a real building id' do
      building = create(:building)

      expect(build(:housing_attribute_required_rule, building_ids: [building.id.to_s])).to be_valid
    end

    it 'rejects a rule on a value-less attribute' do
      rule = build(:housing_attribute_required_rule, definition: flag, program_types: ['Project-Based'])

      expect(rule).not_to be_valid
      expect(rule.errors[:base]).to eq(['Required when rules need an attribute with a list of values or free text'])
    end
  end

  describe '#client_rule' do
    it 'returns string ids and nil for no trigger' do
      building = create(:building)
      rule = create(:housing_attribute_required_rule, definition: amount, building_ids: [building.id.to_s], trigger_definition: subsidy, trigger_value: none_value)

      expect(rule.client_rule).to eq('building_ids' => [building.id.to_s], 'trigger_definition_id' => subsidy.id.to_s, 'trigger_value_id' => none_value.id.to_s)
      expect(build(:housing_attribute_required_rule, program_types: ['Project-Based']).client_rule).to eq('building_ids' => [], 'trigger_definition_id' => nil, 'trigger_value_id' => nil)
    end
  end
end
