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

  belongs_to :definition, class_name: 'HousingAttributeDefinition', optional: true
  belongs_to :definition_value, class_name: 'HousingAttributeDefinitionValue', optional: true

  scope :with_bank, -> { includes(:definition, :definition_value) }

  validates :definition, presence: true, on: :create
  validate :definition_value_matches_definition

  def display_name
    definition&.name || name
  end

  def display_value
    definition_value&.value || (definition ? nil : value)
  end

  private

  def definition_value_matches_definition
    return unless definition

    if definition.has_values?
      if definition_value.nil?
        errors.add(:definition_value, :blank)
      elsif definition_value.definition_id != definition_id
        errors.add(:definition_value, "does not belong to #{definition.name}")
      end
    elsif definition_value.present?
      errors.add(:definition_value, :present)
    end
  end
end
