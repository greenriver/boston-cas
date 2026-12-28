###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module HousingAttributeDefinitions
  # Moves free-text housing attributes into the catalog: creates definitions and values,
  # backfills housing_attributes, and rewrites vacancy draft units. Not idempotent: run it once,
  # on a database with no definitions.
  #
  # Reads the legacy name, value and include_value columns directly so it keeps
  # working after the model's legacy helpers are gone.
  class LegacyImport
    SHARED_SPACE_NAMES = ['Kitchen', 'Living Room', 'Bathroom'].freeze
    SHARED_SPACES_GROUP = 'Shared Spaces'
    AMENITIES_GROUP = 'Amenities'
    ATTRIBUTES_GROUP = 'Attributes'
    BLANK_NAME = 'Unnamed attribute'
    UNSPECIFIED_VALUE = 'Unspecified'
    LEGACY_UNIT_KEYS = ['shared_spaces', 'amenities', 'attributes'].freeze

    # The import runs from a migration, possibly against a table older than VacancySubmission,
    # so it must not pick up that model's scopes or constants.
    class Submission < ApplicationRecord
      self.table_name = 'vacancy_submissions'
    end
    QUEUED_STATUSES = ['awaiting_approval', 'return_changes_requested'].freeze
    private_constant :Submission, :QUEUED_STATUSES

    Row = Struct.new(:id, :housingable_type, :housingable_id, :name, :value, :valued, :live, keyword_init: true)

    def initialize(logger: Rails.logger)
      @logger = logger
      @result = {
        definitions_created: 0,
        values_created: 0,
        rows_backfilled: 0,
        rows_deduplicated: 0,
        drafts_rewritten: 0,
        collisions: [],
      }
      @definitions = {} # [lowercase name, valued] => definition
      @groups = {} # lowercase name => group
      @created_groups = []
      @values = {} # [definition id, lowercase value] => definition value
    end

    def call
      base_sort_order = HousingAttributeGroup.maximum(:sort_order).to_i
      HousingAttributeApplicability.memoizing_allowed_values do
        HousingAttribute.transaction do
          import_rows
          ensure_shared_spaces
          rewrite_drafts
          rank_created_groups(base_sort_order)
        end
      end
      log_result
      @result
    end

    private

    def import_rows
      rows = legacy_rows
      groups = rows.group_by { |row| [row.name.downcase, row.valued] }

      targets = {}
      groups.each do |(key, valued), group_rows|
        definition = definition_for_group(key, valued, group_rows, groups)
        group_rows.each { |row| targets[row.id] = [definition.id, value_for_row(definition, row, group_rows)&.id] }
      end

      backfill(rows, targets)
    end

    def legacy_rows
      HousingAttribute.with_deleted.where(definition_id: nil).
        pluck(:id, :housingable_type, :housingable_id, :name, :value, :include_value, :deleted_at).
        map { |columns| build_row(*columns) }
    end

    def build_row(id, type, housingable_id, name, value, include_value, deleted_at) # rubocop:disable Metrics/ParameterLists
      Row.new(
        id: id, housingable_type: type, housingable_id: housingable_id,
        name: name.to_s.squish.presence || BLANK_NAME, value: value.to_s.squish.presence,
        valued: include_value ? true : false, live: deleted_at.nil?
      )
    end

    def definition_for_group(key, valued, group_rows, groups)
      name = spelling(group_rows, &:name)
      if !valued && groups.key?([key, true])
        @result[:collisions] << name
        name = "#{name} (amenity)"
      end
      find_or_create_definition(
        key: key,
        name: name,
        valued: valued,
        group: group_for(valued ? ATTRIBUTES_GROUP : AMENITIES_GROUP),
        active: group_rows.any?(&:live),
      )
    end

    def value_for_row(definition, row, group_rows)
      return unless definition.list?
      return unspecified_value(definition) if row.value.nil?

      value_key = row.value.downcase
      @values[[definition.id, value_key]] ||= begin
        same_value_rows = group_rows.select { |r| r.value&.downcase == value_key }
        find_or_create_value(definition, spelling(same_value_rows, &:value), same_value_rows.any?(&:live))
      end
    end

    # Valued rows with no legacy value land on an active "Unspecified" value.
    def unspecified_value(definition)
      @values[[definition.id, UNSPECIFIED_VALUE.downcase]] ||= find_or_create_value(definition, UNSPECIFIED_VALUE, true)
    end

    # The spelling used on the most rows, with ties going to the lowest id.
    def spelling(rows, &accessor)
      rows.group_by(&accessor).min_by { |_text, same| [-same.size, same.map(&:id).min] }.first
    end

    def find_or_create_definition(key:, name:, valued:, group:, active:)
      @definitions[[key, valued]] ||=
        existing_definition(name, valued) ||
        create_definition(name: name, value_type: valued ? 'list' : 'none', allow_multiple: valued, group: group, active: active)
    end

    def existing_definition(name, valued)
      HousingAttributeDefinition.find_by(['lower(name) = ? AND value_type = ?', name.downcase, valued ? 'list' : 'none'])
    end

    def group_for(name)
      @groups[name.downcase] ||= HousingAttributeGroup.find_by('lower(name) = ?', name.downcase) ||
        HousingAttributeGroup.find_or_create_by_name!(name).tap { |group| @created_groups << group }
    end

    # Orders the groups this run created as they display: lowest live definition sort order, then name.
    def rank_created_groups(base_sort_order)
      lowest = HousingAttributeDefinition.where(group_id: @created_groups.map(&:id)).group(:group_id).minimum(:sort_order)
      @created_groups.sort_by { |group| [lowest.fetch(group.id, Float::INFINITY), group.name.downcase] }.each.with_index(1) do |group, rank|
        group.update!(sort_order: base_sort_order + (rank * 10))
      end
    end

    def create_definition(**attributes)
      @result[:definitions_created] += 1
      HousingAttributeDefinition.create!(**attributes).tap { |definition| definition.sync_applicabilities!(default_applicabilities) }
    end

    def default_applicabilities
      @default_applicabilities ||= HousingAttributeApplicability.default_selections
    end

    def find_or_create_value(definition, text, active)
      existing = definition.definition_values.find_by('lower(value) = ?', text.downcase)
      return existing if existing

      @result[:values_created] += 1
      definition.definition_values.create!(value: text, active: active)
    end

    # Rows that would land on the same (definition, value) for one housingable are
    # collapsed to the lowest-id live row before writing, because the catalog identity
    # index is unique over live rows.
    def backfill(rows, targets)
      duplicate_ids = duplicate_live_row_ids(rows, targets)

      rows.group_by { |row| targets[row.id] }.each do |(definition_id, value_id), same_target|
        ids = same_target.map(&:id)
        deduplicated = ids & duplicate_ids
        update_rows(ids - deduplicated, definition_id, value_id)
        update_rows(deduplicated, definition_id, value_id, deleted_at: Time.current)
      end

      @result[:rows_backfilled] = rows.size
      @result[:rows_deduplicated] = duplicate_ids.size
    end

    def duplicate_live_row_ids(rows, targets)
      rows.select(&:live).group_by { |row| [row.housingable_type, row.housingable_id, *targets[row.id]] }.
        values.flat_map { |same| same.map(&:id).sort.drop(1) }
    end

    def update_rows(ids, definition_id, value_id, **extra)
      return if ids.empty?

      HousingAttribute.with_deleted.where(id: ids).
        update_all(definition_id: definition_id, definition_value_id: value_id, **extra)
    end

    def ensure_shared_spaces
      SHARED_SPACE_NAMES.each do |name|
        definition = @definitions[[name.downcase, false]] || existing_definition(name, false)
        name_taken = definition.nil? && HousingAttributeDefinition.exists?(['lower(name) = ?', name.downcase])
        @result[:collisions] << name if name_taken

        shared_spaces = group_for(SHARED_SPACES_GROUP)
        definition ||= create_definition(name: name_taken ? "#{name} (shared space)" : name, value_type: 'none', group: shared_spaces)
        # Active even when every legacy row is deleted: shared spaces are fixed vacancy form options, not derived from rows.
        definition.update!(group: shared_spaces, active: true) unless definition.group_id == shared_spaces.id && definition.active?
        @definitions[[name.downcase, false]] ||= definition
      end
    end

    def rewrite_drafts
      Submission.find_each do |submission|
        draft = submission.draft_data
        next unless draft.is_a?(Hash) && draft['units'].is_a?(Array)

        voucher = ActiveModel::Type::Boolean.new.cast(draft['is_voucher']) == true
        queued = submission.status.in?(QUEUED_STATUSES)
        units = draft['units'].map { |unit| unit.is_a?(Hash) ? rewrite_unit(unit, voucher: voucher, queued: queued) : unit }
        next if units == draft['units']

        submission.update_column(:draft_data, draft.merge('units' => units))
        @result[:drafts_rewritten] += 1
      end
    end

    def rewrite_unit(unit, voucher:, queued:)
      return unit unless unit.keys.intersect?(LEGACY_UNIT_KEYS)
      return unit.except(*LEGACY_UNIT_KEYS) if voucher

      pairs = Array(unit['housing_attributes'])
      (Array(unit['shared_spaces']) + Array(unit['amenities'])).each do |name|
        definition = draft_definition(name, false)
        pairs << { 'definition_id' => definition.id, 'definition_value_id' => nil } if definition
      end
      draft_attribute_entries(unit['attributes']).each do |entry|
        pair = draft_attribute_pair(entry)
        pairs << pair if pair
      end

      activate(pairs) if queued
      unit.except(*LEGACY_UNIT_KEYS).merge('housing_attributes' => pairs.uniq)
    end

    def activate(pairs)
      [
        HousingAttributeDefinition.where(id: pairs.pluck('definition_id')),
        HousingAttributeDefinitionValue.where(id: pairs.pluck('definition_value_id')),
      ].each { |used| used.where(active: false).find_each { |record| record.update!(active: true) } }
    end

    def draft_attribute_entries(attributes)
      attributes = attributes.values if attributes.is_a?(Hash)
      Array(attributes).grep(Hash)
    end

    def draft_attribute_pair(entry)
      definition = draft_definition(entry['name'], true)
      value_text = entry['value'].to_s.squish
      return unless definition

      value = if value_text.blank?
        unspecified_value(definition)
      else
        @values[[definition.id, value_text.downcase]] ||= find_or_create_value(definition, value_text, true)
      end
      { 'definition_id' => definition.id, 'definition_value_id' => value.id }
    end

    def draft_definition(raw_name, valued)
      name = raw_name.to_s.squish
      return if name.blank?

      key = name.downcase
      @definitions[[key, valued]] ||
        existing_definition(name, valued) ||
        find_or_create_definition(
          key: key,
          name: free_name_for(name, valued),
          valued: valued,
          group: group_for(valued ? ATTRIBUTES_GROUP : AMENITIES_GROUP),
          active: true,
        )
    end

    def free_name_for(name, valued)
      return name unless HousingAttributeDefinition.exists?(['lower(name) = ?', name.downcase])

      valued ? "#{name} (attribute)" : "#{name} (amenity)"
    end

    def log_result
      @logger.info(
        "Housing attribute import: #{@result.except(:collisions).map { |k, v| "#{k}=#{v}" }.join(', ')}, " \
        "collisions=#{@result[:collisions].inspect}",
      )
    end
  end
end
