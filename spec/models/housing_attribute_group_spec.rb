###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeGroup do
  it 'defaults to below Unit Details' do
    group = create(:housing_attribute_group).reload

    expect([group.vacancy_placement, group.vacancy_placement_label]).to eq(['below_details', 'Below Unit Details'])
    expect(create(:housing_attribute_group, vacancy_placement: 'above_details').vacancy_placement_label).to eq('Above Unit Details')
  end

  it 'rejects an unknown placement' do
    group = build(:housing_attribute_group, vacancy_placement: 'sideways')

    expect(group).not_to be_valid
    expect(group.errors[:vacancy_placement]).to include('is not included in the list')
  end

  it 'rejects a live duplicate name ignoring case and spaces, and allows the name of a deleted group' do
    old = create(:housing_attribute_group, name: 'Amenities')
    duplicate = build(:housing_attribute_group, name: ' amenities ')
    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:name]).to include('has already been taken')

    old.destroy
    expect(create(:housing_attribute_group, name: 'amenities').name).to eq('amenities')
  end

  it 'treats runs of inner spaces in a name as one space' do
    group = create(:housing_attribute_group, name: 'Shared  Spaces')

    expect(group.name).to eq('Shared Spaces')
    expect(described_class.find_or_create_by_name!('shared   spaces')).to eq(group)
  end

  it 'requires an integer sort order' do
    expect(build(:housing_attribute_group, sort_order: nil).tap(&:valid?).errors[:sort_order]).to eq(["can't be blank"])
    expect(build(:housing_attribute_group, sort_order: 'abc').tap(&:valid?).errors[:sort_order]).to eq(['is not a number'])
    expect(build(:housing_attribute_group, sort_order: 1.5).tap(&:valid?).errors[:sort_order]).to include('must be an integer')
  end

  it 'rejects a sort order outside 0..1,000,000 instead of raising a range error on save' do
    too_big = build(:housing_attribute_group, sort_order: 3_000_000_000)
    expect(too_big.save).to be(false)
    expect(too_big.errors[:sort_order]).to include('must be less than or equal to 1000000')
    expect(build(:housing_attribute_group, sort_order: 1_000_000)).to be_valid
  end

  it 'refuses to delete a group with a live definition and deletes it once that definition is deleted' do
    group = create(:housing_attribute_group)
    definition = create(:housing_attribute_definition, group: group)

    expect(group.destroy).to be(false)
    expect(described_class.find_by(id: group.id)).to eq(group)

    definition.destroy!
    expect(group.reload.destroy).to be_truthy
    expect(described_class.find_by(id: group.id)).to be_nil
    expect(definition.reload.group).to eq(group)
  end

  it 'finds a live group by name ignoring case and spaces, and creates a missing one after the last sort order' do
    existing = create(:housing_attribute_group, name: 'Shared Spaces', sort_order: 30)
    create(:housing_attribute_group, name: 'Gone', sort_order: 90).destroy

    expect(described_class.find_or_create_by_name!('  shared spaces ')).to eq(existing)
    created = described_class.find_or_create_by_name!('Gone')
    expect([created.name, created.sort_order]).to eq(['Gone', 40])
  end

  it 'caps the next sort order at the maximum a group can hold' do
    create(:housing_attribute_group, sort_order: described_class::MAX_SORT_ORDER - 5)

    expect(described_class.next_sort_order).to eq(described_class::MAX_SORT_ORDER)
    expect(described_class.find_or_create_by_name!('Last')).to be_valid
  end
end
