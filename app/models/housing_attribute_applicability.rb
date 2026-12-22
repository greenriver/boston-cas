###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeApplicability < ApplicationRecord
  has_paper_trail

  FIELDS = ['match_route_id', 'program_type', 'building_id'].freeze

  belongs_to :definition, class_name: 'HousingAttributeDefinition'

  validates :field, inclusion: { in: FIELDS }
  validates :value, presence: true
  validate :value_is_known, if: -> { FIELDS.include?(field) && value.present? }

  # Valid values for a field, as strings. Inside memoizing_allowed_values the
  # lists are loaded once per field.
  def self.allowed_values(field)
    cache = Thread.current[:housing_attribute_allowed_values]
    return cache[field] ||= load_allowed_values(field) if cache

    load_allowed_values(field)
  end

  # What a new definition applies to until an admin chooses otherwise, in the form
  # HousingAttributeDefinition#sync_applicabilities! takes.
  def self.default_selections
    { 'match_route_id' => MatchRoutes::Base.active.pluck(:id).map(&:to_s) }
  end

  def self.memoizing_allowed_values
    return yield if Thread.current[:housing_attribute_allowed_values]

    Thread.current[:housing_attribute_allowed_values] = {}
    begin
      yield
    ensure
      Thread.current[:housing_attribute_allowed_values] = nil
    end
  end

  def self.load_allowed_values(field)
    case field
    when 'match_route_id' then MatchRoutes::Base.pluck(:id).map(&:to_s)
    when 'program_type' then SubProgram.types.map { |type| type[:value] }
    when 'building_id' then Building.pluck(:id).map(&:to_s)
    else []
    end
  end
  private_class_method :load_allowed_values

  private def value_is_known
    errors.add(:value, 'is not a valid value for this field') unless self.class.allowed_values(field).include?(value.to_s)
  end
end
