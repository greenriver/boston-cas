###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeDefinitionValue < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  belongs_to :definition, class_name: 'HousingAttributeDefinition'

  normalizes :value, with: lambda(&:squish)

  validates :value, presence: true
  validates :value, uniqueness: { scope: :definition_id, case_sensitive: false }
  validates :sort_order, presence: true
  validates :sort_order, numericality: { allow_nil: true, only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: HousingAttributeGroup::MAX_SORT_ORDER }

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(:sort_order, Arel.sql('lower(value)')) }
end
