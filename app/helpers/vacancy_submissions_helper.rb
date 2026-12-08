###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissionsHelper
  STATUS_BADGE_CLASSES = {
    'awaiting_approval' => 'badge-warning',
    'return_changes_requested' => 'badge-danger',
    'active' => 'badge-success',
  }.freeze

  STATUS_DISPLAY = {
    'awaiting_approval' => 'Awaiting Approval',
    'return_changes_requested' => 'Return / Changes Requested',
    'active' => 'Active',
  }.freeze

  def vacancy_submission_status_badge(submission)
    label = STATUS_DISPLAY[submission.status] || submission.status.humanize
    css   = STATUS_BADGE_CLASSES[submission.status] || 'badge-secondary'
    content_tag(:span, label, class: "badge #{css}")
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
      HousingAttributeDefinition.grouped(HousingAttributeDefinition.where(id: kept_ids).includes(:definition_values))
    end
  end

  # [definition, value or nil, text or nil] for each stored pair, using current bank names. Pairs whose
  # definition or value no longer exists are skipped.
  def vacancy_housing_attribute_pairs(unit)
    pairs = Array(unit['housing_attributes'])
    definitions = HousingAttributeDefinition.where(id: pairs.map { |pair| pair['definition_id'] }).index_by(&:id)
    values = HousingAttributeDefinitionValue.where(id: pairs.filter_map { |pair| pair['definition_value_id'] }).index_by(&:id)
    pairs.filter_map do |pair|
      definition = definitions[pair['definition_id']]
      value = values[pair['definition_value_id']]
      next if definition.nil? || (pair['definition_value_id'].present? && value.nil?)

      [definition, value, pair['text_value']]
    end
  end
end
