###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinition, type: :model do
  def count_building_selects(&block)
    selects = 0
    counter = ->(*, payload) { selects += 1 if payload[:sql].match?(/SELECT "buildings"\."id" FROM "buildings"/) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    selects
  end

  describe '.applicable_to' do
    let!(:route_three) { create(:default_route) }
    let!(:route_four) { create(:route_four) }

    let!(:everywhere) { create(:housing_attribute_definition, :applies_everywhere, name: 'Everywhere') }
    let!(:nowhere) { create(:housing_attribute_definition, name: 'Nothing chosen') }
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

    it 'leaves out a definition with nothing chosen, even when every field is ignored' do
      context = { 'match_route_id' => route_three.id.to_s, 'program_type' => 'Project-Based' }

      expect(described_class.applicable_to(context)).not_to include(nowhere)
      expect(described_class.applicable_to(context, ignore: HousingAttributeApplicability::FIELDS)).to contain_exactly(everywhere, only_route_three, project_based, route_three_or_four_tenant)
    end

    it 'returns definitions whose chosen fields all match' do
      result = described_class.applicable_to({ 'match_route_id' => route_four.id.to_s, 'program_type' => 'Tenant-Based' })
      expect(result).to contain_exactly(everywhere, route_three_or_four_tenant)
    end

    it 'excludes a definition when only one of its restricted fields matches' do
      result = described_class.applicable_to({ 'match_route_id' => route_three.id.to_s, 'program_type' => 'Project-Based' })
      expect(result).to contain_exactly(everywhere, only_route_three, project_based)
    end

    it 'treats a missing context value as not matching a restricted field' do
      result = described_class.applicable_to({ 'match_route_id' => nil, 'program_type' => 'Project-Based' })
      expect(result).to contain_exactly(everywhere, project_based)
    end
  end

  describe 'building applicability' do
    let!(:route) { create(:default_route) }
    let!(:building_one) { create(:building) }
    let!(:building_two) { create(:building) }
    let!(:one_building) { create(:housing_attribute_definition, name: 'Only b1') }
    let!(:anywhere) { create(:housing_attribute_definition, :applies_everywhere, name: 'Anywhere') }
    let(:context) { { 'match_route_id' => route.id.to_s, 'program_type' => 'Project-Based' } }

    before do
      create(:housing_attribute_applicability, definition: one_building, field: 'building_id', value: building_one.id.to_s)
    end

    describe '.applicable_to' do
      it 'excludes a building-restricted definition when the context has no building' do
        expect(described_class.applicable_to(context)).to contain_exactly(anywhere)
      end

      it 'keeps it when building_id is ignored' do
        expect(described_class.applicable_to(context, ignore: ['building_id'])).to contain_exactly(one_building, anywhere)
      end

      it 'keeps it for its building and drops it for another' do
        expect(described_class.applicable_to(context.merge('building_id' => building_one.id.to_s))).to contain_exactly(one_building, anywhere)
        expect(described_class.applicable_to(context.merge('building_id' => building_two.id.to_s))).to contain_exactly(anywhere)
      end

      it 'still filters the fields that are not ignored' do
        anywhere.sync_applicabilities!('program_type' => ['Tenant-Based'])

        expect(described_class.applicable_to(context, ignore: ['building_id'])).to contain_exactly(one_building)
      end
    end

    describe '#applies_to?' do
      it 'is false when nothing is chosen, even when every field is ignored' do
        nothing_chosen = create(:housing_attribute_definition)

        expect(nothing_chosen.applies_to?(context)).to be(false)
        expect(nothing_chosen.applies_to?(context, ignore: HousingAttributeApplicability::FIELDS)).to be(false)
      end

      it 'checks the building in memory' do
        definition = described_class.includes(:applicabilities).find(one_building.id)

        expect(definition.applies_to?(context.merge('building_id' => building_one.id))).to be(true)
        expect(definition.applies_to?(context.merge('building_id' => building_two.id))).to be(false)
        expect(definition.applies_to?(context.merge('building_id' => building_two.id), ignore: ['building_id'])).to be(true)
        expect(described_class.includes(:applicabilities).find(anywhere.id).applies_to?(context.merge('building_id' => building_two.id))).to be(true)
      end

      it 'fails a restricted field when the context value is missing' do
        expect(one_building.applies_to?(context)).to be(false)
      end
    end

    describe '#building_ids_for_vacancy' do
      it 'lists the building restriction values, empty for any building' do
        create(:housing_attribute_applicability, definition: one_building, field: 'building_id', value: building_two.id.to_s)
        create(:housing_attribute_applicability, definition: one_building, field: 'program_type', value: 'Project-Based')

        expect(one_building.reload.building_ids_for_vacancy).to contain_exactly(building_one.id.to_s, building_two.id.to_s)
        expect(anywhere.building_ids_for_vacancy).to eq([])
      end
    end

    describe '#sync_applicabilities!' do
      it 'loads the building ids once however many buildings are synced' do
        buildings = create_list(:building, 3)
        building_selects = count_building_selects do
          anywhere.sync_applicabilities!('building_id' => buildings.map { |building| building.id.to_s })
        end

        expect(anywhere.applicabilities.where(field: 'building_id').pluck(:value)).to match_array(buildings.map { |building| building.id.to_s })
        expect(building_selects).to eq(1)
      end
    end
  end

  describe '#vacancy_checkable?' do
    let(:context) { { 'match_route_id' => '1', 'program_type' => 'Project-Based' } }

    it 'is false for a retired definition' do
      expect(create(:housing_attribute_definition, :inactive, :applies_everywhere).vacancy_checkable?(context)).to be(false)
    end

    it 'is false for a list whose values are all retired' do
      list = create(:housing_attribute_definition, :with_values, :applies_everywhere)
      list.definition_values.update_all(active: false)

      expect(list.reload.vacancy_checkable?(context)).to be(false)
    end

    it 'is true for an active list with one active value' do
      list = create(:housing_attribute_definition, :with_values, :applies_everywhere)
      list.definition_values.where(value: 'Two').update_all(active: false)

      expect(list.reload.vacancy_checkable?(context)).to be(true)
    end

    it 'is true for an active free-text or value-less definition' do
      expect(create(:housing_attribute_definition, :free_text, :applies_everywhere).vacancy_checkable?(context)).to be(true)
      expect(create(:housing_attribute_definition, :applies_everywhere).vacancy_checkable?(context)).to be(true)
    end

    it 'is false when the context does not fit' do
      definition = create(:housing_attribute_definition)
      create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Tenant-Based')

      expect(definition.reload.vacancy_checkable?(context)).to be(false)
    end
  end

  describe 'required-when rules' do
    let!(:hsa) { create(:default_route) }
    let!(:other_route) { create(:route_four) }
    let!(:subsidy) { create(:housing_attribute_definition, name: 'Rental Subsidy Type', value_type: 'list') }
    let!(:none_value) { create(:housing_attribute_definition_value, definition: subsidy, value: 'None') }
    let!(:section_eight) { create(:housing_attribute_definition_value, definition: subsidy, value: 'Section 8') }
    let!(:amount) { create(:housing_attribute_definition, :free_text, name: 'Rental Amount') }
    let(:context) { { 'match_route_id' => hsa.id.to_s, 'program_type' => 'Project-Based', 'building_id' => '1' } }

    def pair(definition, value: nil, text: nil)
      { 'definition_id' => definition.id, 'definition_value_id' => value&.id, 'text_value' => text }
    end

    describe '#required_for?' do
      before { create(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value: none_value) }

      it 'is true when the trigger value is chosen and false for another value or no pairs' do
        expect(amount.reload.required_for?(context, [pair(subsidy, value: none_value)])).to be(true)
        expect(amount.required_for?(context, [pair(subsidy, value: section_eight)])).to be(false)
        expect(amount.required_for?(context, [])).to be(false)
      end

      it 'still triggers on a retired trigger value the unit holds' do
        none_value.update!(active: false)

        expect(amount.reload.required_for?(context, [pair(subsidy, value: none_value)])).to be(true)
      end

      it 'is true for a route-only rule on that route and false on another' do
        create(:housing_attribute_required_rule, definition: amount, match_route_ids: [hsa.id.to_s])
        other_context = context.merge('match_route_id' => other_route.id.to_s)

        expect(amount.reload.required_for?(context, [])).to be(true)
        expect(amount.required_for?(other_context, [])).to be(false)
      end
    end

    describe '#sync_required_when_rules!' do
      let(:stored) do
        [
          create(:housing_attribute_required_rule, definition: amount, match_route_ids: [hsa.id.to_s]),
          create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based']),
        ]
      end

      def row(overrides = {})
        { 'match_route_ids' => [], 'program_types' => [], 'building_ids' => [], 'trigger_definition_id' => '', 'trigger_value_id' => '' }.merge(overrides)
      end

      it 'keeps a matching rule, destroys the dropped one and creates the new one, recording versions' do
        first, second = stored
        PaperTrail.enabled = true
        PaperTrail.request(enabled: true) do
          expect do
            amount.sync_required_when_rules!([row('match_route_ids' => [hsa.id.to_s, '']), row('program_types' => ['Tenant-Based'])])
          end.to change { PaperTrail::Version.where(item_type: 'HousingAttributeRequiredRule', event: 'destroy').count }.by(1)
            .and change { PaperTrail::Version.where(item_type: 'HousingAttributeRequiredRule', event: 'create').count }.by(1)
        end

        rules = amount.required_when_rules.reload
        expect(rules.map(&:id)).to include(first.id)
        expect(rules.map(&:id)).not_to include(second.id)
        expect(rules.map(&:program_types)).to contain_exactly([], ['Tenant-Based'])
      ensure
        PaperTrail.enabled = false
      end

      it 'matches by content regardless of array order' do
        rule = create(:housing_attribute_required_rule, definition: amount, match_route_ids: [hsa.id.to_s, other_route.id.to_s])

        amount.sync_required_when_rules!([row('match_route_ids' => [other_route.id.to_s, hsa.id.to_s])])

        expect(amount.required_when_rules.pluck(:id)).to eq([rule.id])
      end

      it 'stores the trigger ids as integers' do
        amount.sync_required_when_rules!([row('trigger_definition_id' => subsidy.id.to_s, 'trigger_value_id' => none_value.id.to_s)])

        rule = amount.required_when_rules.reload.first
        expect([rule.trigger_definition_id, rule.trigger_value_id]).to eq([subsidy.id, none_value.id])
      end

      it 'treats a non-array value for an array key as empty and ignores other keys' do
        amount.sync_required_when_rules!([row('match_route_ids' => { 'x' => '1' }, 'program_types' => ['Tenant-Based'], 'definition_id' => '999')])

        rule = amount.required_when_rules.reload.first
        expect([rule.match_route_ids, rule.program_types, rule.definition_id]).to eq([[], ['Tenant-Based'], amount.id])
      end

      it 'rejects a rule that reaches outside Applicability and leaves the rows unchanged' do
        create(:housing_attribute_applicability, definition: amount, field: 'match_route_id', value: hsa.id.to_s)
        stored

        expect { amount.sync_required_when_rules!([row('match_route_ids' => [other_route.id.to_s])]) }.to raise_error(ActiveRecord::RecordInvalid)

        expect(amount.errors[:base]).to eq(["Required when rule 1: #{other_route.title} is not in Applicability"])
        expect(amount.required_when_rules.reload.map(&:id)).to match_array(stored.map(&:id))
      end

      it 'replaces a rule whose only change is its trigger value' do
        rule = create(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy, trigger_value: none_value)

        amount.sync_required_when_rules!([row('trigger_definition_id' => subsidy.id.to_s, 'trigger_value_id' => section_eight.id.to_s)])

        rules = amount.required_when_rules.reload
        expect(rules.map(&:id)).not_to include(rule.id)
        expect(rules.map(&:trigger_value_id)).to eq([section_eight.id])
      end

      it 'replaces a rule whose only change is its trigger attribute' do
        other_trigger = create(:housing_attribute_definition, :free_text, name: 'Other Trigger')
        rule = create(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy)

        amount.sync_required_when_rules!([row('trigger_definition_id' => other_trigger.id.to_s)])

        rules = amount.required_when_rules.reload
        expect(rules.map(&:id)).not_to include(rule.id)
        expect(rules.map(&:trigger_definition_id)).to eq([other_trigger.id])
      end

      it 'accepts a building created after an earlier sync on the same thread' do
        first = create(:building)
        amount.sync_required_when_rules!([row('building_ids' => [first.id.to_s])])
        second = create(:building)

        amount.sync_required_when_rules!([row('building_ids' => [second.id.to_s])])

        expect(amount.required_when_rules.reload.map(&:building_ids)).to eq([[second.id.to_s]])
      end

      it 'names the program type label when a rule reaches outside Applicability' do
        create(:housing_attribute_applicability, definition: amount, field: 'program_type', value: 'Project-Based')

        expect { amount.sync_required_when_rules!([row('program_types' => ['Sponsor-Based'])]) }.to raise_error(ActiveRecord::RecordInvalid)

        expect(amount.errors[:base]).to eq(['Required when rule 1: Sponsor-Based (mobile) is not in Applicability'])
      end

      it 'rejects rules on a value-less attribute' do
        plain = create(:housing_attribute_definition)

        expect { plain.sync_required_when_rules!([row('program_types' => ['Project-Based'])]) }.to raise_error(ActiveRecord::RecordInvalid)

        expect(plain.errors[:base]).to eq(['Required when rules need an attribute with a list of values or free text'])
        expect(plain.required_when_rules).to be_empty
      end

      it 'rejects a rule with every part empty and numbers it by position' do
        expect { amount.sync_required_when_rules!([row('program_types' => ['Project-Based']), row]) }.to raise_error(ActiveRecord::RecordInvalid)

        expect(amount.errors[:base]).to eq(['Required when rule 2: choose at least one match route, program type, building or attribute'])
        expect(amount.required_when_rules.reload).to be_empty
      end

      it 'loads the building ids once however many rules name buildings' do
        buildings = create_list(:building, 3)
        amount.sync_applicabilities!('building_id' => buildings.map { |building| building.id.to_s })
        building_selects = count_building_selects do
          amount.sync_required_when_rules!(buildings.map { |building| row('building_ids' => [building.id.to_s]) })
        end

        expect(amount.required_when_rules.reload.map(&:building_ids)).to match_array(buildings.map { |building| [building.id.to_s] })
        expect(building_selects).to eq(1)
      end

      it 'allows a rule inside Applicability' do
        create(:housing_attribute_applicability, definition: amount, field: 'match_route_id', value: hsa.id.to_s)

        amount.sync_required_when_rules!([row('match_route_ids' => [hsa.id.to_s])])

        expect(amount.required_when_rules.reload.map(&:match_route_ids)).to eq([[hsa.id.to_s]])
      end
    end

    describe '#destroy' do
      it 'refuses while a rule uses the attribute as its trigger' do
        rule = create(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy)

        expect(subsidy.destroy).to be(false)
        expect(subsidy.errors[:base]).to eq(['This attribute is used in a Required when rule on Rental Amount, so it cannot be deleted.'])
        expect(HousingAttributeRequiredRule.find_by(id: rule.id)).to eq(rule)
        expect(described_class.find_by(id: subsidy.id)).to eq(subsidy)
      end

      it 'destroys its own rules' do
        create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based'])

        expect { amount.destroy }.to change(HousingAttributeRequiredRule, :count).by(-1)
      end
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

  describe '.grouped_records' do
    it 'orders loaded definitions as .grouped does, drops deleted ones and loads groups in one query' do
      funding = create(:housing_attribute_group, name: 'Funding', sort_order: 20)
      amenities = create(:housing_attribute_group, name: 'amenities', sort_order: 10)
      zed = create(:housing_attribute_group, name: 'Zed', sort_order: 20)
      b = create(:housing_attribute_definition, name: 'B', group: amenities, sort_order: 5)
      a = create(:housing_attribute_definition, name: 'a', group: amenities, sort_order: 5)
      first = create(:housing_attribute_definition, name: 'Z first', group: amenities, sort_order: 1)
      f = create(:housing_attribute_definition, name: 'F', group: funding, sort_order: 0)
      z = create(:housing_attribute_definition, name: 'Z', group: zed, sort_order: 0)
      deleted = create(:housing_attribute_definition, name: 'Deleted', group: amenities).tap(&:destroy)
      loaded = described_class.where(id: [z, b, f, a, first]).to_a.reverse + [deleted]

      group_selects = 0
      counter = ->(*, payload) { group_selects += 1 if payload[:sql].match?(/FROM "housing_attribute_groups"/) }
      grouped = ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { described_class.grouped_records(loaded) }

      expect(grouped).to eq([[amenities, [first, a, b]], [funding, [f]], [zed, [z]]])
      expect(group_selects).to eq(1)
    end
  end

  describe '#in_use?' do
    let(:definition) { create(:housing_attribute_definition) }

    def submission_with(units)
      create(:vacancy_submission).tap { |vs| vs.update_column(:draft_data, vs.draft_data.merge('units' => units)) }
    end

    it 'is false when no housing attribute row or submitted vacancy holds the definition' do
      submission_with([{ 'housing_attributes' => [{ 'definition_id' => definition.id + 1 }] }, { 'name' => 'Voucher 1' }])
      expect(definition).not_to be_in_use
    end

    it 'is true when a unit on a submitted vacancy holds the definition' do
      submission_with([{ 'name' => 'Voucher 1' }, { 'housing_attributes' => [{ 'definition_id' => definition.id, 'definition_value_id' => nil }] }])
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

    it 'refuses while only a submitted vacancy holds it as free text' do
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

  describe 'values posted together' do
    let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Pets') }

    it 'rejects new values that differ only by case and saves none of them' do
      saved = definition.update(definition_values_attributes: [{ value: 'Cat' }, { value: 'cat' }])

      expect(saved).to be(false)
      expect(definition.errors[:base]).to eq(['Values repeat: cat'])
      expect(definition.definition_values.reload.map(&:value)).to contain_exactly('One', 'Two')
    end

    it 'saves distinct values' do
      expect(definition.update(definition_values_attributes: [{ value: 'Cat' }, { value: 'Dog' }])).to be(true)
      expect(definition.definition_values.reload.map(&:value)).to contain_exactly('One', 'Two', 'Cat', 'Dog')
    end
  end

  describe '#name' do
    it 'squishes whitespace, so a padded copy of a live name is rejected' do
      create(:housing_attribute_definition, name: 'Pets')
      padded = build(:housing_attribute_definition, name: " Pets\n ")

      expect(padded).not_to be_valid
      expect(padded.name).to eq('Pets')
      expect(padded.errors[:name]).to eq(['has already been taken'])
    end
  end

  describe '#hint' do
    it 'stores a whitespace-only hint as nil' do
      expect(create(:housing_attribute_definition, hint: "  \n ").reload.hint).to be_nil
    end

    it 'squishes whitespace to a single line' do
      expect(create(:housing_attribute_definition, hint: "  Describe\r\n it  ").reload.hint).to eq('Describe it')
    end

    it 'rejects a hint over 500 characters and accepts one of exactly 500' do
      too_long = build(:housing_attribute_definition, hint: 'a' * 501)

      expect(too_long).not_to be_valid
      expect(too_long.errors[:hint]).to eq(['is too long (maximum is 500 characters)'])
      expect(build(:housing_attribute_definition, hint: 'a' * 500)).to be_valid
    end
  end

  describe 'allow_multiple' do
    let(:heating) { create(:housing_attribute_definition, :with_values, :allow_multiple, name: 'Heating') }
    let(:values) { heating.definition_values.order(:sort_order).to_a }
    let(:message) { 'Allow multiple values cannot be turned off while a building, unit (including deleted units) or vacancy submission holds more than one value.' }

    def submission_holding(*unit_values)
      submission = create(:vacancy_submission)
      units = unit_values.each_with_index.map do |held, index|
        submission.units.first.merge('uid' => "u#{index}", 'housing_attributes' => held.map { |value| { 'definition_id' => heating.id, 'definition_value_id' => value.id } })
      end
      submission.update_column(:draft_data, submission.draft_data.merge('units' => units))
    end

    it 'defaults to off' do
      expect(create(:housing_attribute_definition, :with_values).allow_multiple).to be(false)
    end

    it 'is cleared on types that take no list of values' do
      expect(create(:housing_attribute_definition, :free_text, :allow_multiple).reload.allow_multiple).to be(false)
      expect(create(:housing_attribute_definition, :allow_multiple).reload.allow_multiple).to be(false)
    end

    it 'cannot be turned off while one unit holds two values' do
      unit = create(:unit, building: create(:building))
      values.each { |value| create(:housing_attribute, housingable: unit, definition: heating, definition_value: value) }

      expect(heating.update(allow_multiple: false)).to be(false)
      expect(heating.errors[:base]).to eq([message])
      expect(heating.reload.allow_multiple).to be(true)
    end

    it 'cannot be turned off while one vacancy unit holds two values' do
      submission_holding(values)

      expect(heating.update(allow_multiple: false)).to be(false)
      expect(heating.errors[:base]).to eq([message])
    end

    it 'can be turned off when each record and vacancy unit holds one value' do
      building = create(:building)
      unit = create(:unit, building: building)
      create(:housing_attribute, housingable: building, definition: heating, definition_value: values.first)
      create(:housing_attribute, housingable: unit, definition: heating, definition_value: values.second)
      submission_holding([values.first], [values.second])

      expect(heating.update(allow_multiple: false)).to be(true)
      expect(heating.reload.allow_multiple).to be(false)
    end

    it 'names multiple-value lists in the type label' do
      expect(heating.value_type_label).to eq('List of values (multiple)')
      expect(create(:housing_attribute_definition, :with_values).value_type_label).to eq('List of values')
    end
  end
end
