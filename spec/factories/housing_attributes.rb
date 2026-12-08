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
  end
end
