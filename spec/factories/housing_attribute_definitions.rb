###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

FactoryBot.define do
  factory :housing_attribute_definition do
    sequence(:name) { |n| "Attribute #{n}" }
    association :group, factory: :housing_attribute_group
    sort_order { 0 }
    value_type { 'none' }
    active { true }

    trait :with_values do
      value_type { 'list' }
      after(:create) do |definition|
        create(:housing_attribute_definition_value, definition: definition, value: 'One', sort_order: 1)
        create(:housing_attribute_definition_value, definition: definition, value: 'Two', sort_order: 2)
      end
    end

    trait :free_text do
      value_type { 'text' }
    end

    trait :inactive do
      active { false }
    end
  end

  factory :housing_attribute_group do
    sequence(:name) { |n| "Group #{n}" }
    sort_order { 0 }
  end

  factory :housing_attribute_definition_value do
    association :definition, factory: :housing_attribute_definition
    sequence(:value) { |n| "Value #{n}" }
    sort_order { 0 }
    active { true }
  end

  factory :housing_attribute_applicability do
    association :definition, factory: :housing_attribute_definition
    field { 'program_type' }
    value { 'Project-Based' }
  end
end
