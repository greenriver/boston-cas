###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

FactoryBot.define do
  factory :housing_attribute_required_rule do
    association :definition, factory: [:housing_attribute_definition, :free_text]
    match_route_ids { [] }
    program_types { [] }
    building_ids { [] }
  end
end
