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
  SINGLE_VALUE_REFUSED_MESSAGE = 'Allow multiple values cannot be turned off while a building, unit (including deleted units) or vacancy submission holds more than one value.'
  HINT_MAX_LENGTH = 500
  VALUE_TYPES = { 'none' => 'No value', 'list' => 'List of values', 'text' => 'Free text' }.freeze

  belongs_to :group, -> { with_deleted }, class_name: 'HousingAttributeGroup', inverse_of: :definitions, optional: false
  has_many :definition_values, class_name: 'HousingAttributeDefinitionValue', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy
  has_many :applicabilities, class_name: 'HousingAttributeApplicability', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy

  has_many :required_when_rules, class_name: 'HousingAttributeRequiredRule', foreign_key: :definition_id, inverse_of: :definition, dependent: :destroy
  has_many :triggering_required_rules, class_name: 'HousingAttributeRequiredRule', foreign_key: :trigger_definition_id, inverse_of: :trigger_definition, dependent: :restrict_with_error

  has_many :housing_attributes, foreign_key: :definition_id, inverse_of: :definition, dependent: :restrict_with_error

  accepts_nested_attributes_for :definition_values, reject_if: ->(attrs) { attrs['id'].blank? && attrs['value'].blank? }

  before_validation { self.allow_multiple = false unless list? }

  normalizes :name, with: lambda(&:squish)
  normalizes :hint, with: ->(hint) { hint.squish.presence }

  validates :name, presence: true
  validates :name, uniqueness: { case_sensitive: false, conditions: -> { where(deleted_at: nil) } }
  validates :hint, length: { maximum: HINT_MAX_LENGTH }
  validates :sort_order, presence: true
  validates :sort_order, numericality: { allow_nil: true, only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 1_000_000 }
  validates :value_type, inclusion: { in: VALUE_TYPES.keys }
  validate :group_is_live, if: :group_id_changed?
  validate :value_type_unchanged, on: :update
  validate :values_only_for_lists
  validate :posted_values_distinct
  validate :holds_single_values, on: :update, if: -> { list? && allow_multiple_changed?(to: false) }

  before_destroy :refuse_when_in_use, prepend: true

  scope :active, -> { where(active: true) }
  scope :offerable, -> { where(value_type: ['none', 'text']).or(where(id: HousingAttributeDefinitionValue.where(active: true).select(:definition_id))) }
  scope :ordered, -> { order(:sort_order, Arel.sql('lower(housing_attribute_definitions.name)')) }

  # Leaves out definitions with no rule at all. The rest pass a field when they have no rule for
  # it or a rule matching the context value. Every field not in ignore must pass.
  def self.applicable_to(context, ignore: [])
    with_rules = all.where(id: HousingAttributeApplicability.select(:definition_id))
    (HousingAttributeApplicability::FIELDS - ignore).reduce(with_rules) do |relation, field|
      rules = HousingAttributeApplicability.where(field: field)
      passing = unscoped.where.not(id: rules.select(:definition_id))
      passing = passing.or(unscoped.where(id: rules.where(value: context[field].to_s).select(:definition_id))) unless context[field].nil?
      relation.where(id: passing.select(:id))
    end
  end

  def self.grouped(relation)
    relation.includes(:group).ordered.to_a.group_by(&:group).sort_by { |group, _| [group.sort_order, group.name.downcase, group.id] }
  end

  # Same grouping and order as .grouped for definitions already loaded, leaving out soft-deleted
  # ones as the default scope does. Groups not yet loaded are loaded in one query.
  def self.grouped_records(definitions)
    definitions = definitions.reject(&:deleted?)
    ActiveRecord::Associations::Preloader.new(records: definitions, associations: :group).call
    definitions.sort_by { |definition| [definition.sort_order, definition.name.downcase, definition.id] }.
      group_by(&:group).sort_by { |group, _| [group.sort_order, group.name.downcase, group.id] }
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
    label = VALUE_TYPES[value_type]
    allow_multiple ? "#{label} (multiple)" : label
  end

  # Returns the message for holding more values than this attribute allows, or nil.
  def value_count_error(value_ids)
    "#{name} takes only one value" if list? && !allow_multiple && value_ids.uniq.size > 1
  end

  # Returns the message for text this attribute cannot hold, or nil.
  def text_error(text)
    return ("#{name} does not take text" if text.present?) unless free_text?

    squished = text.to_s.squish
    return "#{name} needs text" if squished.blank?

    "#{name} text is too long (maximum is #{HousingAttribute::TEXT_MAX_LENGTH} characters)" if squished.length > HousingAttribute::TEXT_MAX_LENGTH
  end

  # Callers should includes(:definition_values) first.
  def offerable_values(held_ids = [])
    definition_values.select { |value| value.active? || held_ids.include?(value.id) }.sort_by { |value| [value.sort_order.to_i, value.value.to_s.downcase] }
  end

  # In-memory version of applicable_to for one definition; callers should
  # includes(:applicabilities) first.
  def applies_to?(context, ignore: [])
    return false if applicabilities.empty?

    (HousingAttributeApplicability::FIELDS - ignore).all? do |field|
      values = applicabilities.select { |row| row.field == field }.map(&:value)
      values.empty? || values.include?(context[field].to_s)
    end
  end

  def building_ids_for_vacancy
    applicabilities.select { |row| row.field == 'building_id' }.map(&:value)
  end

  # Whether a vacancy form shows this attribute for the unit and can ask for a
  # value: active, applicable, and a list has at least one active value.
  def vacancy_checkable?(context, ignore: [])
    active? && applies_to?(context, ignore: ignore) && (!list? || definition_values.any?(&:active?))
  end

  # Callers should includes(:required_when_rules) first.
  def required_for?(context, pairs)
    required_when_rules.any? { |rule| rule.fits_context?(context) && rule.triggered_by?(pairs) }
  end

  # Syncs the Required when rules to the posted rows (hashes with string keys).
  # A posted rule equal to a stored one keeps that row; other stored rules are
  # destroyed through callbacks and new ones created. Raises RecordInvalid with
  # the reason on :base. Read after sync_applicabilities!.
  def sync_required_when_rules!(rules)
    HousingAttributeApplicability.memoizing_allowed_values do
      candidates = build_required_when_rules(rules)
      transaction do
        stored = required_when_rules.reload.to_a
        wanted = candidates.uniq(&:content_key)
        stored.reject { |rule| wanted.any? { |candidate| candidate.content_key == rule.content_key } }.each(&:destroy!)
        kept_keys = stored.map(&:content_key)
        wanted.reject { |candidate| kept_keys.include?(candidate.content_key) }.each(&:save!)
        required_when_rules.reset
      end
    end
  end

  def in_use?
    housing_attributes.exists? || held_by_submitted_vacancy?
  end

  # Replaces the restriction values for each field present in the hash. Fields
  # not in the hash are left alone, fields outside FIELDS are ignored, and
  # blank values are dropped. Removed rows are destroyed through callbacks so
  # paper_trail records them.
  def sync_applicabilities!(selections)
    HousingAttributeApplicability.memoizing_allowed_values do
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
  end

  private

  def build_required_when_rules(rows)
    return [] if rows.blank?

    unless list? || free_text?
      errors.add(:base, HousingAttributeRequiredRule::NEEDS_VALUE_TYPE_MESSAGE)
      raise ActiveRecord::RecordInvalid.new(self)
    end

    rows.each_with_index.map do |row, index|
      rule = HousingAttributeRequiredRule.from_posted(self, row)
      unless rule.valid?
        errors.add(:base, "Required when rule #{index + 1}: #{rule.errors.full_messages.to_sentence}")
        raise ActiveRecord::RecordInvalid.new(self)
      end
      outside = rule.outside_applicability_label
      if outside
        errors.add(:base, "Required when rule #{index + 1}: #{outside} is not in Applicability")
        raise ActiveRecord::RecordInvalid.new(self)
      end
      rule
    end
  end

  def holds_single_values
    multiple_held = housing_attributes.group(:housingable_type, :housingable_id).having('COUNT(*) > 1').exists? ||
      VacancySubmission.holding_multiple_housing_attribute_values(id).exists?
    errors.add(:base, SINGLE_VALUE_REFUSED_MESSAGE) if multiple_held
  end

  def held_by_submitted_vacancy?
    VacancySubmission.holding_housing_attribute_definition(id).exists?
  end

  def values_only_for_lists
    return if list?

    errors.add(:value_type, 'must be List of values for an attribute with values') if definition_values.any? { |value| !value.marked_for_destruction? }
  end

  # Each value's own uniqueness check only compares against saved rows, so values added or renamed
  # in one post are compared with each other here.
  def posted_values_distinct
    posted = association(:definition_values).target.select { |value| !value.marked_for_destruction? && (value.new_record? || value.value_changed?) }
    duplicates = posted.map { |value| value.value.to_s.downcase }.tally.select { |_, count| count > 1 }.keys
    errors.add(:base, "Values repeat: #{duplicates.join(', ')}") if duplicates.any?
  end

  def value_type_unchanged
    errors.add(:value_type, 'cannot be changed. Delete the attribute and create a new one.') if value_type_changed?
  end

  def group_is_live
    errors.add(:group, 'has been deleted') if group&.deleted?
  end

  def refuse_when_in_use
    if in_use?
      errors.add(:base, IN_USE_MESSAGE)
      throw :abort
    end
    return unless triggering_required_rules.exists?

    names = triggering_required_rules.includes(:definition).map { |rule| rule.definition.name }.uniq.join(', ')
    errors.add(:base, "This attribute is used in a Required when rule on #{names}, so it cannot be deleted.")
    throw :abort
  end
end
