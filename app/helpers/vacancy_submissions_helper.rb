###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissionsHelper
  STATUS_BADGE_CLASSES = {
    'draft' => 'badge-info',
    'awaiting_approval' => 'badge-warning',
    'return_changes_requested' => 'badge-danger',
    'active' => 'badge-success',
    'archived' => 'badge-secondary',
  }.freeze

  STATUS_DISPLAY = VacancySubmission::STATUS_LABELS

  def vacancy_submission_status_badge(submission)
    css = STATUS_BADGE_CLASSES[submission.status] || 'badge-secondary'
    content_tag(:span, submission.status_display, class: "badge #{css}")
  end

  # Options for the unit's building select2 dropdown. The visible label is
  # "Name (street address)" so type-ahead matches on either the name or the
  # street; each option carries the name and full address as data attributes so
  # the picked building's details can be shown below the dropdown. Memoized so
  # rendering many unit rows only queries buildings once per request.
  def vacancy_building_select_options(selected_id)
    @_vacancy_building_options ||= Building.order(:name).map do |building|
      label = building.address.present? ? "#{building.name} (#{building.address})" : building.name
      [
        label,
        building.id,
        { data: { name: building.name, address: building.building_address.join(', ') } },
      ]
    end
    options_for_select(@_vacancy_building_options, selected_id&.to_i)
  end

  # Definitions offered for one unit, grouped: the applicable active ones plus any the unit's
  # draft already held. A definition with values but none to offer is left out, so no empty
  # select or group heading renders. Memoized per id set and held values so rows with no held
  # pairs share one query.
  def vacancy_unit_housing_definitions(applicable_definitions, held_pairs)
    ids = (applicable_definitions.map(&:id) + held_pairs.map { |pair| pair['definition_id'] }).uniq.sort
    held_value_ids = held_pairs.filter_map { |pair| pair['definition_value_id'] }.sort
    @_vacancy_housing_definitions ||= {}
    @_vacancy_housing_definitions[[ids, held_value_ids]] ||= begin
      loaded = HousingAttributeDefinition.where(id: ids).includes(:definition_values)
      kept_ids = loaded.reject { |definition| definition.list? && definition.offerable_values(held_value_ids).empty? }.map(&:id)
      HousingAttributeDefinition.grouped(HousingAttributeDefinition.where(id: kept_ids).includes(:definition_values, :applicabilities, :required_when_rules))
    end
  end

  # Required-when rules the browser evaluates for one field. Building is left to the browser, which
  # knows the unit's selected building, so the definition's own building restriction travels with each
  # rule as its building_ids. Attributes that are retired, not applicable or a list with no active
  # value are never required, so they send none.
  def vacancy_required_rules(definition, context)
    return [] unless definition.vacancy_checkable?(context, ignore: ['building_id'])

    own = definition.building_ids_for_vacancy
    definition.required_when_rules.filter_map do |rule|
      next unless rule.fits_context?(context, ignore: ['building_id'])

      ids = rule.building_ids
      effective = vacancy_effective_building_ids(own, ids)
      next if own.any? && ids.any? && effective.empty?

      rule.client_rule.merge('building_ids' => effective)
    end
  end

  # Unsaved requirements to display for an age limit. Unlike approval, a rule that is not in the
  # database is left out, so the page still renders.
  def vacancy_age_limit_requirements(age_limit)
    VacancySubmission.age_limit_rules(age_limit).filter_map do |age_rule|
      rule = vacancy_age_limit_rules_by_type[age_rule[:rule_class].name]
      Requirement.new(rule: rule, positive: age_rule[:positive]) if rule
    end
  end

  def vacancy_age_limit_rules_by_type
    @_vacancy_age_limit_rules_by_type ||= begin
      options = VacancySubmission::AGE_LIMIT_OPTIONS.merge(VacancySubmission::LEGACY_AGE_LIMIT_OPTIONS)
      Rule.where(type: options.values.flatten.map { |age_rule| age_rule[:rule_class].name }).index_by(&:type)
    end
  end

  # An empty list means no restriction on either side.
  def vacancy_effective_building_ids(own, ids)
    return ids if own.empty?
    return own if ids.empty?

    ids & own
  end

  # Context for one unit card: the unit's own building, else the sub-program default.
  def vacancy_unit_context(applicability_context, unit, default_building_id)
    building_id = unit['building_id'].presence || default_building_id
    applicability_context.merge('building_id' => building_id&.to_s)
  end

  # [definition, value or nil, text or nil] for each stored pair, using current catalog names. Pairs whose
  # definition or value no longer exists are skipped. lookup is VacancySubmission.housing_attribute_lookup
  # over every unit on the page.
  def vacancy_housing_attribute_pairs(unit, lookup)
    Array(unit['housing_attributes']).filter_map do |pair|
      definition = lookup[:definitions][pair['definition_id']]
      value = lookup[:values][pair['definition_value_id']]
      next if definition.nil? || (pair['definition_value_id'].present? && value.nil?)

      [definition, value, pair['text_value']]
    end
  end
end
