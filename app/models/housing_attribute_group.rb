###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeGroup < ApplicationRecord
  MAX_SORT_ORDER = 1_000_000
  VACANCY_PLACEMENTS = { 'above_details' => 'Above Unit Details', 'below_details' => 'Below Unit Details' }.freeze

  acts_as_paranoid
  has_paper_trail

  has_many :definitions, class_name: 'HousingAttributeDefinition', foreign_key: :group_id, inverse_of: :group, dependent: :restrict_with_error

  normalizes :name, with: lambda(&:squish)

  validates :name, presence: true, uniqueness: { case_sensitive: false, conditions: -> { where(deleted_at: nil) } }
  validates :sort_order, presence: true
  validates :vacancy_placement, inclusion: { in: VACANCY_PLACEMENTS.keys }
  validates :sort_order, numericality: { allow_nil: true, only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: MAX_SORT_ORDER }

  scope :ordered, -> { order(:sort_order, Arel.sql('lower(housing_attribute_groups.name)'), :id) }

  def vacancy_placement_label
    VACANCY_PLACEMENTS[vacancy_placement]
  end

  def self.next_sort_order
    [maximum(:sort_order).to_i + 10, MAX_SORT_ORDER].min
  end

  def self.find_or_create_by_name!(name)
    name = name.to_s.squish
    find_by('lower(name) = ?', name.downcase) || create!(name: name, sort_order: next_sort_order)
  end
end
