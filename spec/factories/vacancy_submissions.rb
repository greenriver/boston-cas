###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

FactoryBot.define do
  factory :vacancy_submission do
    association :user
    status { 'awaiting_approval' }
    submitted_at { Time.current unless status == 'draft' }

    transient do
      the_program     { create(:program) }
      the_sub_program { create(:sub_program, program: the_program, program_type: 'Project-Based', building: create(:building)) }
      is_voucher      { false }
    end

    draft_data do
      data = {
        'program_id' => the_program.id,
        'sub_program_id' => the_sub_program.id,
        'route' => 'PSH Resource',
        'is_voucher' => is_voucher,
      }
      if is_voucher
        data['units'] = [{ 'name' => 'Voucher #1' }]
      else
        data['units'] = [{ 'building_id' => the_sub_program.building_id, 'unit_number' => '1A', 'date_ready' => Date.current.iso8601, 'age_limit' => 'N/A', 'bedrooms' => 'One bedroom' }]
      end
      data
    end

    trait :voucher do
      is_voucher { true }

      transient do
        the_sub_program { create(:sub_program, program: the_program, program_type: 'Tenant-Based') }
      end
    end

    trait :draft do
      status { 'draft' }
    end

    trait :changes_requested do
      status { 'return_changes_requested' }
    end

    trait :active do
      status { 'active' }
    end

    trait :archived do
      status { 'archived' }
      archived_from_status { 'awaiting_approval' }
    end
  end
end
