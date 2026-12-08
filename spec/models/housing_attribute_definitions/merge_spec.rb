###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinitions::Merge do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }

  def definition_with_values(name, *values)
    create(:housing_attribute_definition, name: name, has_values: true).tap do |definition|
      values.each_with_index { |value, index| create(:housing_attribute_definition_value, definition: definition, value: value, sort_order: index) }
    end
  end

  def draft_pairs(submission)
    submission.reload.draft_data['units'].map { |draft_unit| draft_unit['housing_attributes'] }
  end

  describe '.definitions' do
    let(:laundry) { create(:housing_attribute_definition, name: 'Laundry') }
    let(:washer) { create(:housing_attribute_definition, name: 'Washer') }

    it 'moves rows and removes the duplicate when the unit already holds the target' do
      other_unit = create(:unit, building: building)
      create(:housing_attribute, housingable: unit, definition: laundry)
      create(:housing_attribute, housingable: unit, definition: washer)
      create(:housing_attribute, housingable: other_unit, definition: washer)

      result = described_class.definitions(source: washer, target: laundry)

      expect(result).to eq(rows_moved: 1, rows_deduplicated: 1, drafts_updated: 0, values_dropped: 0)
      expect(HousingAttribute.where(housingable: unit).pluck(:definition_id)).to eq([laundry.id])
      expect(HousingAttribute.where(housingable: other_unit).pluck(:definition_id)).to eq([laundry.id])
      expect(HousingAttribute.where(definition_id: washer.id)).to be_empty
      expect(HousingAttributeDefinition.find_by(id: washer.id)).to be_nil
      expect(HousingAttributeDefinition.with_deleted.find(washer.id)).to be_deleted
    end

    it 'moves soft-deleted rows so history stays attached to the target, without counting them' do
      other_unit = create(:unit, building: building)
      live = create(:housing_attribute, housingable: unit, definition: washer)
      removed = create(:housing_attribute, housingable: other_unit, definition: washer)
      removed.destroy

      result = described_class.definitions(source: washer, target: laundry)

      expect(result).to eq(rows_moved: 1, rows_deduplicated: 0, drafts_updated: 0, values_dropped: 0)
      expect(HousingAttribute.with_deleted.find(removed.id).definition_id).to eq(laundry.id)
      expect(live.reload.definition_id).to eq(laundry.id)
    end

    it 'assigns the chosen value when merging a value-less source into a valued target' do
      bedrooms = definition_with_values('Bedrooms', 'One', 'Two')
      two = bedrooms.definition_values.find_by!(value: 'Two')
      row = create(:housing_attribute, housingable: unit, definition: washer)

      result = described_class.definitions(source: washer, target: bedrooms, target_value: two)

      expect(result).to include(rows_moved: 1, rows_deduplicated: 0, values_dropped: 0)
      expect(row.reload).to have_attributes(definition_id: bedrooms.id, definition_value_id: two.id)
    end

    it 'raises without a target value for value-less into valued' do
      bedrooms = definition_with_values('Bedrooms', 'One')
      row = create(:housing_attribute, housingable: unit, definition: washer)

      expect { described_class.definitions(source: washer, target: bedrooms) }.to raise_error(ArgumentError, /target_value/)
      expect(row.reload.definition_id).to eq(washer.id)
      expect(washer.reload).not_to be_deleted
    end

    it 'maps values by case-insensitive text and creates the ones the target lacks' do
      old = definition_with_values('Old Beds', 'one', 'Three')
      current = definition_with_values('Beds', 'One', 'Two')
      one_row = create(:housing_attribute, housingable: unit, definition: old, definition_value: old.definition_values.find_by!(value: 'one'))
      three_row = create(:housing_attribute, housingable: create(:unit, building: building), definition: old, definition_value: old.definition_values.find_by!(value: 'Three'))

      described_class.definitions(source: old, target: current)

      expect(current.definition_values.pluck(:value)).to contain_exactly('One', 'Two', 'Three')
      expect(one_row.reload.definition_value.value).to eq('One')
      expect(three_row.reload).to have_attributes(definition_id: current.id)
      expect(three_row.definition_value).to have_attributes(value: 'Three', definition_id: current.id)
    end

    it 'drops values and reports how many when merging valued into value-less' do
      sized = definition_with_values('Sized', 'Small', 'Large')
      plain = create(:housing_attribute_definition, name: 'Plain')
      units = create_list(:unit, 3, building: building)
      units.each { |u| create(:housing_attribute, housingable: u, definition: sized, definition_value: sized.definition_values.first) }
      create(:housing_attribute, housingable: units.first, definition: plain)

      result = described_class.definitions(source: sized, target: plain)

      expect(result).to eq(rows_moved: 2, rows_deduplicated: 1, drafts_updated: 0, values_dropped: 2)
      expect(HousingAttribute.where(definition_id: plain.id).pluck(:definition_value_id)).to eq([nil, nil, nil])
    end

    it 'moves soft-deleted valued rows without counting them as dropped' do
      sized = definition_with_values('Sized', 'Small')
      plain = create(:housing_attribute_definition, name: 'Plain')
      live, gone = create_list(:unit, 2, building: building).map do |unit|
        create(:housing_attribute, housingable: unit, definition: sized, definition_value: sized.definition_values.first)
      end
      gone.destroy

      result = described_class.definitions(source: sized, target: plain)

      expect(result).to include(rows_moved: 1, values_dropped: 1)
      expect(HousingAttribute.with_deleted.find(gone.id)).to have_attributes(definition_id: plain.id, definition_value_id: nil)
      expect(live.reload.definition_id).to eq(plain.id)
    end

    it 'rewrites draft references' do
      submission = create(:vacancy_submission)
      submission.draft_data['units'][0]['housing_attributes'] = [
        { 'definition_id' => washer.id, 'definition_value_id' => nil },
        { 'definition_id' => laundry.id, 'definition_value_id' => nil },
      ]
      submission.save!
      untouched = create(:housing_attribute_definition, name: 'Untouched')
      other = create(:vacancy_submission)
      other.draft_data['units'][0]['housing_attributes'] = [{ 'definition_id' => untouched.id, 'definition_value_id' => nil }]
      other.save!

      result = described_class.definitions(source: washer, target: laundry)

      expect(result[:drafts_updated]).to eq(1)
      expect(draft_pairs(submission)).to eq([[{ 'definition_id' => laundry.id, 'definition_value_id' => nil }]])
      expect(draft_pairs(other)).to eq([[{ 'definition_id' => untouched.id, 'definition_value_id' => nil }]])
    end

    it 'rewrites draft pairs that carry a value, mapping each to the target value' do
      old = definition_with_values('Old Beds', 'one', 'Three')
      current = definition_with_values('Beds', 'One', 'Two')
      submission = create(:vacancy_submission)
      submission.draft_data['units'][0]['housing_attributes'] = old.definition_values.map { |value| { 'definition_id' => old.id, 'definition_value_id' => value.id } }
      submission.save!

      described_class.definitions(source: old, target: current)

      expect(draft_pairs(submission)).to eq(
        [[
          { 'definition_id' => current.id, 'definition_value_id' => current.definition_values.find_by!(value: 'One').id },
          { 'definition_id' => current.id, 'definition_value_id' => current.definition_values.find_by!(value: 'Three').id },
        ]],
      )
    end

    it 'rewrites a draft even when the target does not apply to its sub-program' do
      submission = create(:vacancy_submission)
      submission.draft_data['units'][0]['housing_attributes'] = [{ 'definition_id' => washer.id, 'definition_value_id' => nil }]
      submission.save!
      create(:housing_attribute_applicability, definition: laundry, field: 'program_type', value: 'Tenant-Based')

      result = described_class.definitions(source: washer, target: laundry)

      expect(result[:drafts_updated]).to eq(1)
      expect(draft_pairs(submission)).to eq([[{ 'definition_id' => laundry.id, 'definition_value_id' => nil }]])
      expect(HousingAttributeDefinition.find_by(id: washer.id)).to be_nil
    end

    it 'moves rows with a blank value on a valued source and records a version for each' do
      source = definition_with_values('Old Sized', 'Small')
      target = definition_with_values('Sized', 'Small')
      live = create(:housing_attribute, housingable: unit, definition: source, definition_value: source.definition_values.first)
      removed = create(:housing_attribute, housingable: create(:unit, building: building), definition: source, definition_value: source.definition_values.first)
      [live, removed].each { |row| row.update_column(:definition_value_id, nil) }
      removed.destroy

      PaperTrail.enabled = true
      PaperTrail.request(enabled: true) { described_class.definitions(source: source, target: target) }

      [live, removed].each do |row|
        expect(HousingAttribute.with_deleted.find(row.id)).to have_attributes(definition_id: target.id, definition_value_id: nil)
        expect(PaperTrail::Version.where(item_type: 'HousingAttribute', item_id: row.id, event: 'update').count).to eq(1)
      end
    ensure
      PaperTrail.enabled = false
    end

    it 'does not bring back a value that was merged away before the definition merge' do
      source = definition_with_values('Old Sized', 'Small', 'Sm')
      target = definition_with_values('Sized', 'Small')
      sm_value = source.definition_values.find_by!(value: 'Sm')
      small_value = source.definition_values.find_by!(value: 'Small')
      merged_row = create(:housing_attribute, housingable: unit, definition: source, definition_value: sm_value)
      small_row = create(:housing_attribute, housingable: create(:unit, building: building), definition: source, definition_value: small_value)
      described_class.values(source: sm_value, target: small_value)

      described_class.definitions(source: source, target: target)

      target_small = target.definition_values.find_by!(value: 'Small')
      expect(HousingAttributeDefinitionValue.with_deleted.where(definition_id: target.id, value: 'Sm')).to be_empty
      expect(target.definition_values.pluck(:value)).to eq(['Small'])
      expect(small_row.reload.definition_value_id).to eq(target_small.id)
      expect(merged_row.reload.definition_value_id).to eq(target_small.id)
    end

    it 'records a version with the merging user on each moved row and rewritten draft' do
      row = create(:housing_attribute, housingable: unit, definition: washer)
      submission = create(:vacancy_submission)
      submission.draft_data['units'][0]['housing_attributes'] = [{ 'definition_id' => washer.id, 'definition_value_id' => nil }]
      submission.save!

      PaperTrail.enabled = true
      PaperTrail.request(enabled: true, whodunnit: '4242') do
        described_class.definitions(source: washer, target: laundry)
      end

      row_version = PaperTrail::Version.where(item_type: 'HousingAttribute', item_id: row.id, event: 'update').last
      draft_version = PaperTrail::Version.where(item_type: 'VacancySubmission', item_id: submission.id, event: 'update').last
      expect(row_version.whodunnit).to eq('4242')
      expect(draft_version.whodunnit).to eq('4242')
    ensure
      PaperTrail.enabled = false
    end

    it 'refuses to merge a definition into itself' do
      row = create(:housing_attribute, housingable: unit, definition: laundry)

      expect { described_class.definitions(source: laundry, target: laundry) }.to raise_error(described_class::Error, /itself/)
      expect(row.reload.definition_id).to eq(laundry.id)
      expect(laundry.reload).not_to be_deleted
    end

    it 'refuses to merge into a retired target' do
      retired = create(:housing_attribute_definition, :inactive, name: 'Retired')
      row = create(:housing_attribute, housingable: unit, definition: washer)

      expect { described_class.definitions(source: washer, target: retired) }.to raise_error(described_class::Error, /inactive/)
      expect(row.reload.definition_id).to eq(washer.id)
    end

    it 'refuses to merge into a deleted target' do
      gone = create(:housing_attribute_definition, name: 'Gone')
      gone.destroy
      row = create(:housing_attribute, housingable: unit, definition: washer)

      expect { described_class.definitions(source: washer, target: gone) }.to raise_error(described_class::Error, /deleted/)
      expect(row.reload.definition_id).to eq(washer.id)
    end

    it 'refuses a target value from another definition' do
      bedrooms = definition_with_values('Bedrooms', 'One')
      elsewhere = definition_with_values('Elsewhere', 'Stray')
      row = create(:housing_attribute, housingable: unit, definition: washer)

      expect do
        described_class.definitions(source: washer, target: bedrooms, target_value: elsewhere.definition_values.first)
      end.to raise_error(described_class::Error, /does not belong/)
      expect(row.reload.definition_id).to eq(washer.id)
    end

    it 'leaves everything unchanged when a row fails mid-merge' do
      moved = create(:housing_attribute, housingable: unit, definition: washer)
      create(:housing_attribute, housingable: create(:unit, building: building), definition: washer)
      allow_any_instance_of(HousingAttribute).to receive(:save!).and_wrap_original do |original, *args, **kwargs|
        raise ActiveRecord::RecordInvalid if original.receiver.id != moved.id

        original.call(*args, **kwargs)
      end

      expect { described_class.definitions(source: washer, target: laundry) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(HousingAttribute.where(definition_id: washer.id).count).to eq(2)
      expect(washer.reload).not_to be_deleted
    end
  end

  describe '.values' do
    let(:sizes) { definition_with_values('Sizes', 'Small', 'Medium', 'Large') }
    let(:small) { sizes.definition_values.find_by!(value: 'Small') }
    let(:medium) { sizes.definition_values.find_by!(value: 'Medium') }

    it 'merges one value into another on the same definition' do
      other_unit = create(:unit, building: building)
      create(:housing_attribute, housingable: unit, definition: sizes, definition_value: small)
      create(:housing_attribute, housingable: unit, definition: sizes, definition_value: medium)
      moved = create(:housing_attribute, housingable: other_unit, definition: sizes, definition_value: small)
      submission = create(:vacancy_submission)
      submission.draft_data['units'][0]['housing_attributes'] = [
        { 'definition_id' => sizes.id, 'definition_value_id' => small.id },
        { 'definition_id' => sizes.id, 'definition_value_id' => medium.id },
      ]
      submission.save!

      result = described_class.values(source: small, target: medium)

      expect(result).to eq(rows_moved: 1, rows_deduplicated: 1, drafts_updated: 1, values_dropped: 0)
      expect(moved.reload.definition_value_id).to eq(medium.id)
      expect(HousingAttribute.where(housingable: unit).pluck(:definition_value_id)).to eq([medium.id])
      expect(draft_pairs(submission)).to eq([[{ 'definition_id' => sizes.id, 'definition_value_id' => medium.id }]])
      expect(HousingAttributeDefinitionValue.find_by(id: small.id)).to be_nil
      expect(sizes.reload).not_to be_deleted
    end

    it 're-points a soft-deleted row to the target value without counting it as moved' do
      live = create(:housing_attribute, housingable: unit, definition: sizes, definition_value: small)
      removed = create(:housing_attribute, housingable: create(:unit, building: building), definition: sizes, definition_value: small)
      removed.destroy

      result = described_class.values(source: small, target: medium)

      expect(result).to eq(rows_moved: 1, rows_deduplicated: 0, drafts_updated: 0, values_dropped: 0)
      expect(live.reload.definition_value_id).to eq(medium.id)
      expect(HousingAttribute.with_deleted.find(removed.id).definition_value_id).to eq(medium.id)
    end

    it 'refuses values from different definitions' do
      stray = definition_with_values('Other', 'Stray').definition_values.first

      expect { described_class.values(source: small, target: stray) }.to raise_error(described_class::Error, /same housing attribute/)
      expect(small.reload).not_to be_deleted
    end

    it 'refuses to merge into an inactive value' do
      medium.update!(active: false)

      expect { described_class.values(source: small, target: medium) }.to raise_error(described_class::Error, /inactive/)
    end

    it 'refuses to merge a value into itself' do
      expect { described_class.values(source: small, target: small) }.to raise_error(described_class::Error, /itself/)
    end
  end

  describe '.values_dropped_count' do
    it 'counts rows that would lose their value, excluding those removed as duplicates' do
      sized = definition_with_values('Sized', 'Small')
      plain = create(:housing_attribute_definition, name: 'Plain')
      units = create_list(:unit, 3, building: building)
      units.each { |u| create(:housing_attribute, housingable: u, definition: sized, definition_value: sized.definition_values.first) }
      create(:housing_attribute, housingable: units.first, definition: plain)

      expect(described_class.values_dropped_count(source: sized, target: plain)).to eq(2)
    end

    it 'does not count soft-deleted rows' do
      sized = definition_with_values('Sized', 'Small')
      plain = create(:housing_attribute_definition, name: 'Plain')
      live, gone = create_list(:unit, 2, building: building).map do |unit|
        create(:housing_attribute, housingable: unit, definition: sized, definition_value: sized.definition_values.first)
      end
      gone.destroy

      expect(described_class.values_dropped_count(source: sized, target: plain)).to eq(1)
      expect(live.reload).to have_attributes(definition_id: sized.id, definition_value_id: sized.definition_values.first.id)
    end
  end
end
