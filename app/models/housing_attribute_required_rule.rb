###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# One "Required when" rule for a housing attribute on the vacancy form. It fits
# a unit when every non-empty array holds the unit's value and its trigger
# holds. Array values are strings, like applicability values.
class HousingAttributeRequiredRule < ApplicationRecord
  has_paper_trail

  ARRAY_FIELDS = { 'match_route_ids' => 'match_route_id', 'program_types' => 'program_type', 'building_ids' => 'building_id' }.freeze
  NEEDS_VALUE_TYPE_MESSAGE = 'Required when rules need an attribute with a list of values or free text'

  belongs_to :definition, class_name: 'HousingAttributeDefinition', inverse_of: :required_when_rules, optional: false
  belongs_to :trigger_definition, -> { with_deleted }, class_name: 'HousingAttributeDefinition', inverse_of: :triggering_required_rules, optional: true
  belongs_to :trigger_value, class_name: 'HousingAttributeDefinitionValue', optional: true

  validate :definition_takes_rules
  validate :names_a_part
  validate :trigger_definition_is_valid
  validate :trigger_value_is_valid
  validate :array_values_are_known

  # Builds an unsaved rule from a posted row. Only the array keys and the two
  # trigger keys are read; a non-array value for an array key counts as empty.
  def self.from_posted(definition, row)
    attributes = ARRAY_FIELDS.keys.index_with do |key|
      value = row[key]
      value.is_a?(Array) ? value.map(&:to_s).compact_blank.uniq : []
    end
    new(attributes.merge(
          definition: definition,
          trigger_definition_id: row['trigger_definition_id'].presence,
          trigger_value_id: row['trigger_value_id'].presence,
        ))
  end

  def fits_context?(context, ignore: [])
    ARRAY_FIELDS.all? do |attribute, field|
      values = self[attribute]
      ignore.include?(field) || values.empty? || values.include?(context[field].to_s)
    end
  end

  # pairs are draft hashes with string keys definition_id, definition_value_id
  # and text_value.
  def triggered_by?(pairs)
    return true if trigger_definition_id.nil?

    pairs.any? do |pair|
      next false unless pair['definition_id'].to_i == trigger_definition_id

      if trigger_value_id
        pair['definition_value_id'].to_i == trigger_value_id
      else
        trigger_given?(pair)
      end
    end
  end

  def client_rule
    {
      'building_ids' => building_ids,
      'trigger_definition_id' => trigger_definition_id&.to_s,
      'trigger_value_id' => trigger_value_id&.to_s,
    }
  end

  def content_key
    [*ARRAY_FIELDS.keys.map { |attribute| self[attribute].sort }, trigger_definition_id, trigger_value_id]
  end

  # Label of the first array value outside the definition's applicability rows for
  # that field, or nil.
  def outside_applicability_label
    ARRAY_FIELDS.each do |attribute, field|
      allowed = definition.applicabilities.where(field: field).pluck(:value)
      next if allowed.empty?

      outside = self[attribute].find { |value| allowed.exclude?(value) }
      return value_label(field, outside) if outside
    end
    nil
  end

  private

  def trigger_given?(pair)
    trigger = trigger_definition
    if trigger.list?
      pair['definition_value_id'].present?
    elsif trigger.free_text?
      pair['text_value'].to_s.strip.present?
    else
      true
    end
  end

  def value_label(field, value)
    case field
    when 'match_route_id' then MatchRoutes::Base.find_by(id: value)&.title || value
    when 'program_type' then SubProgram.types.find { |type| type[:value] == value }&.fetch(:label) || value
    else Building.find_by(id: value)&.name || value
    end
  end

  def definition_takes_rules
    errors.add(:base, NEEDS_VALUE_TYPE_MESSAGE) unless definition && (definition.list? || definition.free_text?)
  end

  def names_a_part
    return if trigger_definition_id || ARRAY_FIELDS.keys.any? { |attribute| self[attribute].present? }

    errors.add(:base, 'choose at least one match route, program type, building or attribute')
  end

  def id_like?(raw)
    raw.is_a?(Integer) || raw.to_s.match?(/\A\d+\z/)
  end

  def trigger_definition_is_valid
    return if trigger_definition_id.nil?

    if !id_like?(trigger_definition_id_before_type_cast)
      errors.add(:trigger_definition, 'must be an existing attribute')
    elsif trigger_definition_id == definition_id
      errors.add(:trigger_definition, 'must be a different attribute')
    elsif trigger_definition.nil? || trigger_definition.deleted?
      errors.add(:trigger_definition, 'must be an existing attribute')
    end
  end

  def trigger_value_is_valid
    return if trigger_value_id.nil?

    return if id_like?(trigger_value_id_before_type_cast) && trigger_value && trigger_definition&.list? && trigger_value.definition_id == trigger_definition_id

    errors.add(:trigger_value, 'must be a value of the chosen attribute')
  end

  def array_values_are_known
    ARRAY_FIELDS.each do |attribute, field|
      unknown = self[attribute] - HousingAttributeApplicability.allowed_values(field)
      errors.add(attribute, 'has a value that is not valid') if unknown.any?
    end
  end
end
