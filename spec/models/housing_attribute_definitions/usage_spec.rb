###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinitions::Usage do
  let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
  let(:other) { create(:housing_attribute_definition, name: 'Laundry') }
  let(:one) { definition.definition_values.find_by!(value: 'One') }
  let(:two) { definition.definition_values.find_by!(value: 'Two') }
  let(:building) { create(:building, name: 'Maple Court') }
  let(:unit) { create(:unit, name: 'A1', building: building) }

  def draft_with(definition_pairs)
    create(:vacancy_submission).tap do |vs|
      units = [{ 'name' => 'Voucher 1' }, { 'housing_attributes' => definition_pairs }]
      vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
    end
  end

  def query_count
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield }
    count
  end

  it 'lists a unit holding two values once, with both values and its building' do
    create(:housing_attribute, housingable: unit, definition: definition, definition_value: one)
    create(:housing_attribute, housingable: unit, definition: definition, definition_value: two)

    entries = described_class.new(definition).entries

    expect(entries.map(&:record)).to eq([unit])
    expect(entries.first.values).to eq([one, two])
    expect(entries.first.record.building).to eq(building)
  end

  it 'lists the free text each record holds' do
    rent = create(:housing_attribute_definition, :free_text, name: 'Rent')
    create(:housing_attribute, housingable: building, definition: rent, text_value: '$900')
    create(:housing_attribute, housingable: unit, definition: rent, text_value: '$1,200')
    submission = draft_with([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,500' }])

    entries = described_class.new(rent).entries

    expect(entries.map { [_1.record, _1.texts, _1.values] }).to eq([[building, ['$900'], []], [unit, ['$1,200'], []], [submission, ['$1,500'], []]])
  end

  it 'leaves out soft-deleted units, soft-deleted rows and other definitions' do
    deleted_unit = create(:unit, name: 'Gone', building: building)
    create(:housing_attribute, housingable: deleted_unit, definition: definition, definition_value: one)
    deleted_unit.destroy
    create(:housing_attribute, housingable: unit, definition: definition, definition_value: one).destroy
    create(:housing_attribute, housingable: building, definition: other)

    usage = described_class.new(definition)

    expect(usage.entries).to be_empty
    expect(described_class.counts).to eq(other.id => 1)
  end

  it 'lists vacancy submissions whose draft units hold the definition, with the held values' do
    holding = draft_with([{ 'definition_id' => definition.id, 'definition_value_id' => two.id }])
    draft_with([{ 'definition_id' => other.id, 'definition_value_id' => nil }])

    entries = described_class.new(definition).entries

    expect(entries.map(&:record)).to eq([holding])
    expect(entries.first.values).to eq([two])
  end

  it 'counts the same records in .counts as the per-definition lists, a submission with two pairs once' do
    create(:housing_attribute, housingable: unit, definition: definition, definition_value: one)
    create(:housing_attribute, housingable: unit, definition: definition, definition_value: two)
    create(:housing_attribute, housingable: building, definition: definition, definition_value: one)
    create(:housing_attribute, housingable: building, definition: other)
    draft_with([
                 { 'definition_id' => definition.id, 'definition_value_id' => one.id },
                 { 'definition_id' => definition.id, 'definition_value_id' => two.id },
               ])

    expect(described_class.counts).to eq(definition.id => 3, other.id => 1)
    expect(described_class.new(definition).entries.total_count).to eq(3)
    expect(described_class.new(other).entries.total_count).to eq(1)
  end

  it 'orders one list by type then name and pages it' do
    zed = create(:unit, name: 'zed', building: building)
    submission = draft_with([{ 'definition_id' => definition.id, 'definition_value_id' => one.id }])
    [zed, unit, building].each { |housingable| create(:housing_attribute, housingable: housingable, definition: definition, definition_value: one) }

    usage = described_class.new(definition)

    expect(usage.entries.map(&:record)).to eq([building, unit, zed, submission])
    expect(usage.entries(page: 2, per: 3).map(&:record)).to eq([submission])
    expect(usage.entries(page: 1, per: 3).total_count).to eq(4)
  end

  it 'runs the same number of queries for one record of each type as for several' do
    add_records = lambda do |name|
      b = create(:building, name: "B #{name}")
      u = create(:unit, name: "U #{name}", building: b)
      [b, u].each { |housingable| create(:housing_attribute, housingable: housingable, definition: definition, definition_value: one) }
      draft_with([{ 'definition_id' => definition.id, 'definition_value_id' => two.id }])
    end
    add_records.call('first')
    load_entries = -> { described_class.new(definition).entries.to_a.each { |entry| entry.record.building if entry.type == 'Unit' } }
    baseline = query_count(&load_entries)

    add_records.call('second')
    add_records.call('third')

    expect(query_count(&load_entries)).to eq(baseline)
  end

  it 'runs the same number of queries for one free-text record of each type as for several' do
    rent = create(:housing_attribute_definition, :free_text, name: 'Rent')
    add_records = lambda do |name|
      b = create(:building, name: "B #{name}")
      u = create(:unit, name: "U #{name}", building: b)
      [b, u].each { |housingable| create(:housing_attribute, housingable: housingable, definition: rent, text_value: "$#{name}") }
      draft_with([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => "$#{name}" }])
    end
    add_records.call('first')
    load_entries = -> { described_class.new(rent).entries.to_a.each { |entry| entry.record.building if entry.type == 'Unit' } }
    baseline = query_count(&load_entries)

    add_records.call('second')
    add_records.call('third')

    expect(query_count(&load_entries)).to eq(baseline)
  end
end
