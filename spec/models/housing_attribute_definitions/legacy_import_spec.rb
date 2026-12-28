###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinitions::LegacyImport do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }

  # The test schema has definition_id NOT NULL (20261209000002). Relax it inside the example's
  # transaction so legacy rows can exist; Postgres rolls the DDL back with the example.
  before { ActiveRecord::Base.connection.change_column_null(:housing_attributes, :definition_id, true) }

  def legacy(attrs)
    row = HousingAttribute.new(attrs)
    row.save!(validate: false)
    row
  end

  it 'collapses case and whitespace variants into one definition named by the most-used spelling' do
    a = legacy(housingable: unit, name: 'Laundry', include_value: false)
    b = legacy(housingable: building, name: 'Laundry', include_value: false)
    c = legacy(housingable: create(:unit, building: building), name: ' laundry ', include_value: false)

    described_class.new.call

    definition = HousingAttributeDefinition.find_by!(name: 'Laundry')
    expect([definition.group.name, definition.value_type]).to eq(['Amenities', 'none'])
    expect([a, b, c].map { |r| r.reload.definition_id }).to all(eq(definition.id))
    expect(HousingAttributeDefinition.where('lower(name) = ?', 'laundry').count).to eq(1)
  end

  it 'collapses runs of inner whitespace in legacy names and values, on rows and in drafts' do
    second_unit = create(:unit, building: building)
    washer = legacy(housingable: unit, name: 'Washer Dryer', include_value: false)
    washer_spaced = legacy(housingable: second_unit, name: 'Washer  Dryer', include_value: false)
    gas = legacy(housingable: unit, name: 'Utilities', value: 'Gas Heat', include_value: true)
    gas_spaced = legacy(housingable: second_unit, name: 'Utilities', value: 'Gas  Heat', include_value: true)
    submission = create(:vacancy_submission)
    draft_unit = { 'uid' => 'u1', 'amenities' => ['Washer   Dryer'], 'attributes' => [{ 'name' => 'Utilities', 'value' => "Gas \t Heat" }] }
    submission.update_column(:draft_data, submission.draft_data.merge('units' => [draft_unit]))

    described_class.new.call

    washer_dryer = HousingAttributeDefinition.find_by!(name: 'Washer Dryer')
    utilities = HousingAttributeDefinition.find_by!(name: 'Utilities')
    gas_heat = utilities.definition_values.find_by!(value: 'Gas Heat')
    expect(HousingAttributeDefinition.where('lower(name) LIKE ?', 'washer%').count).to eq(1)
    expect(utilities.definition_values.pluck(:value)).to eq(['Gas Heat'])
    expect([washer, washer_spaced].map { |row| row.reload.definition_id }).to all(eq(washer_dryer.id))
    expect([gas, gas_spaced].map { |row| row.reload.definition_value_id }).to all(eq(gas_heat.id))
    expect(submission.reload.draft_data['units'].first['housing_attributes']).to contain_exactly(
      { 'definition_id' => washer_dryer.id, 'definition_value_id' => nil },
      { 'definition_id' => utilities.id, 'definition_value_id' => gas_heat.id },
    )
  end

  it 'creates one value per distinct value and keeps several values on one unit' do
    heat = legacy(housingable: unit, name: 'Utilities', value: 'Heat', include_value: true)
    elec = legacy(housingable: unit, name: 'Utilities', value: 'Electric', include_value: true)

    described_class.new.call

    definition = HousingAttributeDefinition.find_by!(name: 'Utilities')
    expect(definition.definition_values.pluck(:value)).to contain_exactly('Heat', 'Electric')
    expect([heat.reload.definition_value.value, elec.reload.definition_value.value]).to eq(['Heat', 'Electric'])
    expect(definition.allow_multiple).to be(true)
  end

  it 'applies every definition it creates to the active match routes only' do
    active_routes = [create(:default_route), create(:route_four)]
    create(:provider_route, active: false)
    legacy(housingable: unit, name: 'Utilities', value: 'Heat', include_value: true)
    legacy(housingable: unit, name: 'Laundry', include_value: false)
    legacy(housingable: unit, name: 'Sauna', include_value: false).destroy
    submission = create(:vacancy_submission)
    draft_unit = { 'uid' => 'u1', 'amenities' => ['Dishwasher'] }
    submission.update_column(:draft_data, submission.draft_data.merge('units' => [draft_unit]))
    active_route_ids = MatchRoutes::Base.active.pluck(:id).map(&:to_s)

    described_class.new.call

    applicabilities = HousingAttributeDefinition.includes(:applicabilities).to_h { |definition| [definition.name, definition.applicabilities.map { |row| [row.field, row.value] }] }
    expect(active_route_ids).to include(*active_routes.map { |route| route.id.to_s })
    expect(applicabilities.keys).to contain_exactly('Utilities', 'Laundry', 'Sauna', 'Dishwasher', 'Kitchen', 'Living Room', 'Bathroom')
    expect(applicabilities.values).to all(match_array(active_route_ids.map { |id| ['match_route_id', id] }))
  end

  it 'renames the value-less side of a name used both ways and reports it' do
    legacy(housingable: unit, name: 'Parking', value: 'Garage', include_value: true)
    flag = legacy(housingable: building, name: 'Parking', include_value: false)

    result = described_class.new.call

    expect(flag.reload.definition.name).to eq('Parking (amenity)')
    expect(result[:collisions]).to eq(['Parking'])
  end

  it 'gives soft-deleted rows with no live match an inactive definition' do
    gone = legacy(housingable: unit, name: 'Sauna', include_value: false)
    gone.destroy

    described_class.new.call

    definition = HousingAttribute.with_deleted.find(gone.id).definition
    expect([definition.name, definition.active]).to eq(['Sauna', false])
  end

  it 'moves shared-space names into the Shared Spaces group and creates missing ones' do
    legacy(housingable: unit, name: 'Kitchen', include_value: false)

    described_class.new.call

    expect(HousingAttributeDefinition.joins(:group).where(housing_attribute_groups: { name: 'Shared Spaces' }).pluck(:name)).to contain_exactly('Kitchen', 'Living Room', 'Bathroom')
  end

  it 'moves a differently-cased legacy value-less shared space into Shared Spaces without a second definition' do
    row = legacy(housingable: unit, name: 'kitchen', include_value: false)

    described_class.new.call

    kitchens = HousingAttributeDefinition.where('lower(name) = ?', 'kitchen')
    expect(kitchens.count).to eq(1)
    expect([kitchens.first.group.name, row.reload.definition_id]).to eq(['Shared Spaces', kitchens.first.id])
  end

  it 'leaves a valued Kitchen outside Shared Spaces and reports the collision' do
    row = legacy(housingable: unit, name: 'Kitchen', value: 'Galley', include_value: true)

    result = described_class.new.call

    kitchen = HousingAttributeDefinition.find_by!(name: 'Kitchen')
    expect([kitchen.value_type, kitchen.group.name]).to eq(['list', 'Attributes'])
    expect(row.reload.definition_value.value).to eq('Galley')
    expect(HousingAttributeDefinition.where('lower(name) = ?', 'kitchen').count).to eq(1)
    expect(result[:collisions]).to eq(['Kitchen'])
  end

  it 'offers a shared space under its own name when a valued attribute holds the plain name' do
    legacy(housingable: unit, name: 'Kitchen', value: 'Galley', include_value: true)
    submission = create(:vacancy_submission)
    submission.update_column(:draft_data, submission.draft_data.merge('units' => [{ 'uid' => 'u1', 'shared_spaces' => ['Kitchen'] }]))

    described_class.new.call

    shared = HousingAttributeDefinition.find_by!(name: 'Kitchen (shared space)')
    expect([shared.value_type, shared.group.name, shared.active]).to eq(['none', 'Shared Spaces', true])
    expect(submission.reload.draft_data['units'].first['housing_attributes']).to eq([{ 'definition_id' => shared.id, 'definition_value_id' => nil }])
  end

  it 'keeps a shared space offered when all of its legacy rows are deleted' do
    row = legacy(housingable: unit, name: 'Kitchen', include_value: false, deleted_at: Time.current)

    described_class.new.call

    kitchen = HousingAttributeDefinition.find_by!(name: 'Kitchen')
    expect([kitchen.group.name, kitchen.active?]).to eq(['Shared Spaces', true])
    expect(HousingAttribute.with_deleted.find(row.id).definition_id).to eq(kitchen.id)
  end

  it 'files imported attributes under an existing group whose name differs only in case' do
    amenities = create(:housing_attribute_group, name: 'amenities')
    legacy(housingable: unit, name: 'Dishwasher', include_value: false)

    described_class.new.call

    expect(HousingAttributeDefinition.find_by!(name: 'Dishwasher').group).to eq(amenities)
    expect(HousingAttributeGroup.where('lower(name) = ?', 'amenities').count).to eq(1)
  end

  it 'ranks the groups it creates in display order, after existing groups' do
    create(:housing_attribute_group, name: 'Existing', sort_order: 50)
    legacy(housingable: unit, name: 'Monthly Rent', value: '1200', include_value: true)

    described_class.new.call

    expect(HousingAttributeGroup.ordered.pluck(:name, :sort_order)).to eq([['Existing', 50], ['Attributes', 60], ['Shared Spaces', 70]])
  end

  it 'imports a group mixing a live and a soft-deleted row as active' do
    legacy(housingable: unit, name: 'Elevator', include_value: false)
    gone = legacy(housingable: building, name: 'Elevator', include_value: false)
    gone.destroy

    described_class.new.call

    expect(HousingAttributeDefinition.find_by!(name: 'Elevator').active).to be(true)
  end

  it 'puts valued rows with a blank or nil value on an active Unspecified value' do
    blank = legacy(housingable: unit, name: 'Utilities', value: '', include_value: true)
    missing = legacy(housingable: building, name: 'Utilities', value: nil, include_value: true)
    gone = legacy(housingable: create(:unit, building: building), name: 'Utilities', value: nil, include_value: true)
    gone.destroy

    described_class.new.call

    definition = HousingAttributeDefinition.find_by!(name: 'Utilities')
    unspecified = definition.definition_values.where(value: 'Unspecified')
    expect(unspecified.count).to eq(1)
    expect(unspecified.first.active).to be(true)
    expect([blank, missing, gone].map { |r| HousingAttribute.with_deleted.find(r.id).definition_value_id }).to all(eq(unspecified.first.id))
    expect(
      HousingAttribute.with_deleted.joins(:definition).
        where(definition_value_id: nil, housing_attribute_definitions: { value_type: 'list' }),
    ).to be_empty
  end

  it 'rewrites draft units into definition ids and removes the legacy keys' do
    submission = create(:vacancy_submission)
    legacy_unit = {
      'uid' => 'u1', 'shared_spaces' => ['Kitchen'], 'amenities' => ['Laundry'],
      'attributes' => [{ 'name' => 'Utilities', 'value' => 'Heat' }, { 'name' => '', 'value' => '' }]
    }
    submission.update_column(:draft_data, submission.draft_data.merge('units' => [legacy_unit]))

    described_class.new.call

    unit_hash = submission.reload.draft_data['units'].first
    utilities = HousingAttributeDefinition.find_by!(name: 'Utilities')
    expect(unit_hash['housing_attributes']).to contain_exactly(
      { 'definition_id' => HousingAttributeDefinition.find_by!(name: 'Kitchen').id, 'definition_value_id' => nil },
      { 'definition_id' => HousingAttributeDefinition.find_by!(name: 'Laundry').id, 'definition_value_id' => nil },
      { 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.find_by!(value: 'Heat').id },
    )
    expect(unit_hash.keys).not_to include('shared_spaces', 'amenities', 'attributes')
  end

  it 'keeps a draft attribute that has a name and no value as Unspecified' do
    submission = create(:vacancy_submission)
    submission.update_column(:draft_data, submission.draft_data.merge('units' => [{ 'uid' => 'u1', 'attributes' => [{ 'name' => 'Furnished', 'value' => ' ' }] }]))

    described_class.new.call

    furnished = HousingAttributeDefinition.find_by!(name: 'Furnished')
    unspecified = furnished.definition_values.sole
    expect([unspecified.value, unspecified.active]).to eq(['Unspecified', true])
    expect(submission.reload.draft_data['units'].first['housing_attributes']).to eq([{ 'definition_id' => furnished.id, 'definition_value_id' => unspecified.id }])
  end

  {
    'awaiting_approval' => true,
    'return_changes_requested' => true,
    'active' => false,
  }.each do |status, active|
    it "leaves attributes whose rows are all deleted #{active ? 'active' : 'inactive'} when a draft with status #{status} uses them" do
      legacy(housingable: unit, name: 'Sauna', include_value: false).destroy
      legacy(housingable: unit, name: 'Utilities', value: 'Heat', include_value: true).destroy
      submission = create(:vacancy_submission)
      draft_unit = { 'uid' => 'u1', 'amenities' => ['Sauna'], 'attributes' => [{ 'name' => 'Utilities', 'value' => 'Heat' }] }
      submission.update_columns(status: status, draft_data: submission.draft_data.merge('units' => [draft_unit]))

      described_class.new.call

      utilities = HousingAttributeDefinition.find_by!(name: 'Utilities')
      expect([HousingAttributeDefinition.find_by!(name: 'Sauna'), utilities, utilities.definition_values.sole].map(&:active)).to all(be(active))
    end
  end

  # The import runs from a migration that can be applied against a vacancy_submissions table
  # older than the model, so the model's scopes and constants must not reach it.
  it 'rewrites every draft regardless of the VacancySubmission default scope and queue statuses' do
    amenities = { 'awaiting_approval' => 'Sauna', 'return_changes_requested' => 'Gym', 'active' => 'Pool' }
    submissions = amenities.map do |status, name|
      legacy(housingable: unit, name: name, include_value: false).destroy
      submission = create(:vacancy_submission)
      draft_unit = { 'uid' => 'u1', 'amenities' => [name] }
      submission.update_columns(status: status, draft_data: submission.draft_data.merge('units' => [draft_unit]))
      submission
    end
    stub_const('VacancySubmission::REVIEW_QUEUE_STATUSES', [])
    original_default_scopes = VacancySubmission.default_scopes

    begin
      VacancySubmission.send(:default_scope) { none }
      described_class.new.call
    ensure
      VacancySubmission.default_scopes = original_default_scopes
    end

    definitions = amenities.values.map { |name| HousingAttributeDefinition.find_by!(name: name) }
    expect(submissions.map { |s| s.reload.draft_data['units'].first['housing_attributes'] }).to eq(
      definitions.map { |d| [{ 'definition_id' => d.id, 'definition_value_id' => nil }] },
    )
    expect(definitions.map(&:active)).to eq([true, true, false])
  end

  it 'strips the legacy keys from a voucher draft and writes no housing_attributes' do
    submission = create(:vacancy_submission)
    legacy_unit = { 'uid' => 'v1', 'name' => 'V-1', 'shared_spaces' => ['Kitchen'], 'attributes' => [{ 'name' => 'Utilities', 'value' => 'Heat' }] }
    submission.update_column(:draft_data, submission.draft_data.merge('is_voucher' => true, 'units' => [legacy_unit]))

    described_class.new.call

    expect(submission.reload.draft_data['units']).to eq([{ 'uid' => 'v1', 'name' => 'V-1' }])
  end

  it 'creates nothing on a second run' do
    legacy(housingable: unit, name: 'Utilities', value: 'Heat', include_value: true)
    described_class.new.call

    expect { described_class.new.call }.not_to(change { [HousingAttributeDefinition.count, HousingAttributeDefinitionValue.count] })
  end

  it 'soft-deletes a duplicate when one unit holds two spellings of the same name' do
    first = legacy(housingable: unit, name: 'Laundry', include_value: false)
    second = legacy(housingable: unit, name: 'laundry ', include_value: false)

    result = described_class.new.call

    expect(result[:rows_deduplicated]).to eq(1)
    expect(HousingAttribute.where(housingable: unit).pluck(:id)).to eq([first.id])
    expect(HousingAttribute.only_deleted.pluck(:id)).to eq([second.id])
    expect(second.reload.definition_id).to eq(first.reload.definition_id)
  end
end
