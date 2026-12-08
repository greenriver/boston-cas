###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeDefinition < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  has_many :definition_values, class_name: 'HousingAttributeDefinitionValue', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy
  has_many :applicabilities, class_name: 'HousingAttributeApplicability', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy

  has_many :housing_attributes, foreign_key: :definition_id, inverse_of: :definition, dependent: :restrict_with_error

  accepts_nested_attributes_for :definition_values

  validates :name, presence: true
  validates :name, uniqueness: { case_sensitive: false }
  validates :group_name, presence: true
  validate :values_locked_while_in_use, on: :update

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(:sort_order, Arel.sql('lower(housing_attribute_definitions.name)')) }

  # Keeps definitions with no rule for a field, or with a rule matching the
  # context value for that field. Every field must pass.
  def self.applicable_to(context)
    HousingAttributeApplicability::FIELDS.reduce(all) do |relation, field|
      rules = HousingAttributeApplicability.where(field: field)
      passing = unscoped.where.not(id: rules.select(:definition_id))
      passing = passing.or(unscoped.where(id: rules.where(value: context[field].to_s).select(:definition_id))) unless context[field].nil?
      relation.where(id: passing.select(:id))
    end
  end

  def self.grouped(relation)
    relation.ordered.to_a.group_by(&:group_name).sort_by do |group_name, definitions|
      [definitions.map(&:sort_order).min, group_name.downcase]
    end
  end

  def in_use?
    housing_attributes.exists?
  end

  private

  def values_locked_while_in_use
    errors.add(:has_values, 'cannot change while the attribute is in use') if has_values_changed? && in_use?
  end
end
