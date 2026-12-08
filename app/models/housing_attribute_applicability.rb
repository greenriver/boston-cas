###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeApplicability < ApplicationRecord
  has_paper_trail

  FIELDS = ['match_route_id', 'program_type'].freeze

  belongs_to :definition, class_name: 'HousingAttributeDefinition'

  validates :field, inclusion: { in: FIELDS }
  validates :value, presence: true
  validate :value_is_known, if: -> { FIELDS.include?(field) && value.present? }

  private def value_is_known
    allowed = case field
    when 'match_route_id' then MatchRoutes::Base.pluck(:id).map(&:to_s)
    when 'program_type' then SubProgram.types.map { |type| type[:value] }
    end
    errors.add(:value, 'is not a valid value for this field') unless allowed.include?(value.to_s)
  end
end
