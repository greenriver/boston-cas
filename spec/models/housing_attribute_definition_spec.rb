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

  describe 'validations' do
    it 'rejects a case-insensitive duplicate name' do
      create(:housing_attribute_definition, name: 'Laundry')
      dup = build(:housing_attribute_definition, name: 'laundry')
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to include('has already been taken')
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
end
