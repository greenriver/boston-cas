###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

FactoryBot.define do
  factory :housing_attribute do
    association :definition, factory: :housing_attribute_definition

    trait :valued do
      association :definition, factory: [:housing_attribute_definition, :with_values]
      definition_value { definition.definition_values.first }
    end

    # Legacy free-text rows, kept until the views that read them are replaced.
    trait :with_value do
      definition { nil }
      name { 'Furniture' }
      value { 'Furnished' }
      include_value { true }
    end

    trait :without_value do
      definition { nil }
      name { 'Dishwasher' }
      value { nil }
      include_value { false }
    end
  end
end
