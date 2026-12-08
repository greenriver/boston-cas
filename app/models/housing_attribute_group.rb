###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeGroup < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  has_many :definitions, class_name: 'HousingAttributeDefinition', foreign_key: :group_id, inverse_of: :group, dependent: :restrict_with_error

  normalizes :name, with: lambda(&:strip)

  validates :name, presence: true, uniqueness: { case_sensitive: false, conditions: -> { where(deleted_at: nil) } }
  validates :sort_order, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 1_000_000 }

  scope :ordered, -> { order(:sort_order, Arel.sql('lower(housing_attribute_groups.name)'), :id) }

  def self.next_sort_order
    maximum(:sort_order).to_i + 10
  end

  def self.find_or_create_by_name!(name)
    name = name.to_s.strip
    find_by('lower(name) = ?', name.downcase) || create!(name: name, sort_order: next_sort_order)
  end
end
