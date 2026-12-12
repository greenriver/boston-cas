###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttribute < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  belongs_to :housingable, polymorphic: true

  TEXT_MAX_LENGTH = 255

  belongs_to :definition, -> { with_deleted }, class_name: 'HousingAttributeDefinition', optional: true
  belongs_to :definition_value, class_name: 'HousingAttributeDefinitionValue', optional: true

  scope :with_catalog, -> { includes(:definition, :definition_value) }

  normalizes :text_value, with: ->(text) { text.squish.presence }

  validates :definition, presence: true, on: :create
  validate :definition_value_matches_definition

  def display_name
    definition&.name || name
  end

  def display_value
    definition_value&.value || text_value || (definition ? nil : value)
  end

  private

  def definition_value_matches_definition
    return unless definition

    case definition.value_type
    when 'list'
      if definition_value.nil?
        errors.add(:definition_value, :blank)
      elsif definition_value.definition_id != definition_id
        errors.add(:definition_value, "does not belong to #{definition.name}")
      end
      errors.add(:text_value, :present) if text_value.present?
    when 'text'
      errors.add(:definition_value, :present) if definition_value.present?
      if text_value.blank?
        errors.add(:text_value, :blank)
      elsif text_value.length > TEXT_MAX_LENGTH
        errors.add(:text_value, :too_long, count: TEXT_MAX_LENGTH)
      end
    else
      errors.add(:definition_value, :present) if definition_value.present?
      errors.add(:text_value, :present) if text_value.present?
    end
  end
end
