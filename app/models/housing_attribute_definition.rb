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

  accepts_nested_attributes_for :definition_values, reject_if: ->(attrs) { attrs['id'].blank? && attrs['value'].blank? }

  validates :name, presence: true
  validates :name, uniqueness: { case_sensitive: false }
  validates :group_name, presence: true
  validate :values_locked_while_in_use, on: :update
  validate :values_only_when_has_values

  scope :active, -> { where(active: true) }
  scope :offerable, -> { where(has_values: false).or(where(id: HousingAttributeDefinitionValue.where(active: true).select(:definition_id))) }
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

  # Callers should includes(:definition_values) first.
  def offerable_values(held_ids = [])
    definition_values.select { |value| value.active? || held_ids.include?(value.id) }.sort_by { |value| [value.sort_order.to_i, value.value.to_s.downcase] }
  end

  def in_use?
    housing_attributes.exists? || in_vacancy_drafts?
  end

  # Replaces the restriction values for each field present in the hash. Fields
  # not in the hash are left alone, fields outside FIELDS are ignored, and
  # blank values are dropped. Removed rows are destroyed through callbacks so
  # paper_trail records them.
  def sync_applicabilities!(selections)
    transaction do
      HousingAttributeApplicability::FIELDS.each do |field|
        next unless selections.key?(field)

        wanted = Array(selections[field]).map(&:to_s).compact_blank.uniq
        existing = applicabilities.where(field: field).to_a
        existing.reject { |row| wanted.include?(row.value) }.each(&:destroy!)
        (wanted - existing.map(&:value)).each { |value| applicabilities.create!(field: field, value: value) }
      end
    end
  end

  private

  def in_vacancy_drafts?
    VacancySubmission.holding_housing_attribute_definition(id).exists?
  end

  def values_only_when_has_values
    return if has_values?

    errors.add(:has_values, 'must be on for an attribute with values') if definition_values.any? { |value| !value.marked_for_destruction? }
  end

  def values_locked_while_in_use
    errors.add(:has_values, 'cannot change while the attribute is in use') if has_values_changed? && in_use?
  end
end
