###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributeDefinition < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  IN_USE_MESSAGE = 'This attribute is still held by a building, unit (including deleted units) or vacancy submission, so it cannot be deleted.'
  VALUE_TYPES = { 'none' => 'No value', 'list' => 'List of values', 'text' => 'Free text' }.freeze

  belongs_to :group, -> { with_deleted }, class_name: 'HousingAttributeGroup', inverse_of: :definitions, optional: false
  has_many :definition_values, class_name: 'HousingAttributeDefinitionValue', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy
  has_many :applicabilities, class_name: 'HousingAttributeApplicability', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy

  has_many :housing_attributes, foreign_key: :definition_id, inverse_of: :definition, dependent: :restrict_with_error

  accepts_nested_attributes_for :definition_values, reject_if: ->(attrs) { attrs['id'].blank? && attrs['value'].blank? }

  validates :name, presence: true
  validates :name, uniqueness: { case_sensitive: false, conditions: -> { where(deleted_at: nil) } }
  validates :sort_order, presence: true
  validates :sort_order, numericality: { allow_nil: true, only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 1_000_000 }
  validates :value_type, inclusion: { in: VALUE_TYPES.keys }
  validate :group_is_live, if: :group_id_changed?
  validate :value_type_unchanged, on: :update
  validate :values_only_for_lists

  before_destroy :refuse_when_in_use, prepend: true

  scope :active, -> { where(active: true) }
  scope :offerable, -> { where(value_type: ['none', 'text']).or(where(id: HousingAttributeDefinitionValue.where(active: true).select(:definition_id))) }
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
    relation.includes(:group).ordered.to_a.group_by(&:group).sort_by { |group, _| [group.sort_order, group.name.downcase, group.id] }
  end

  def no_value?
    value_type == 'none'
  end

  def list?
    value_type == 'list'
  end

  def free_text?
    value_type == 'text'
  end

  def value_type_label
    VALUE_TYPES[value_type]
  end

  # Returns the message for text this attribute cannot hold, or nil.
  def text_error(text)
    return ("#{name} does not take text" if text.present?) unless free_text?

    stripped = text.to_s.strip
    return "#{name} needs text" if stripped.blank?

    "#{name} text is too long (maximum is #{HousingAttribute::TEXT_MAX_LENGTH} characters)" if stripped.length > HousingAttribute::TEXT_MAX_LENGTH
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

  def values_only_for_lists
    return if list?

    errors.add(:value_type, 'must be List of values for an attribute with values') if definition_values.any? { |value| !value.marked_for_destruction? }
  end

  def value_type_unchanged
    errors.add(:value_type, 'cannot be changed. Delete the attribute and create a new one.') if value_type_changed?
  end

  def group_is_live
    errors.add(:group, 'has been deleted') if group&.deleted?
  end

  def refuse_when_in_use
    return unless in_use?

    errors.add(:base, IN_USE_MESSAGE)
    throw :abort
  end
end
