###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module HousingAttributeDefinitions
  # Folds one bank definition (or one value of a definition) into another.
  # Housing attribute rows and vacancy draft references are re-pointed, rows
  # that would duplicate one the unit or building already holds are removed,
  # and the source is soft-deleted. Soft-deleted rows are re-pointed too so
  # history stays readable.
  class Merge
    class Error < StandardError; end

    def self.definitions(source:, target:, target_value: nil)
      new.definitions(source: source, target: target, target_value: target_value)
    end

    def self.values(source:, target:)
      new.values(source: source, target: target)
    end

    def self.needs_target_value?(source:, target:)
      !source.has_values? && target.has_values?
    end

    # Rows that would lose their value, and not be removed as duplicates, when a
    # valued source is merged into a value-less target. Soft-deleted rows are
    # moved but not counted.
    def self.values_dropped_count(source:, target:)
      held = held_keys(target.housing_attributes)
      source.housing_attributes.order(:id).count do |row|
        held.add?([row.housingable_type, row.housingable_id, nil])
      end
    end

    def self.held_keys(scope)
      scope.pluck(:housingable_type, :housingable_id, :definition_value_id).to_set
    end

    def definitions(source:, target:, target_value:)
      validate_definitions!(source, target, target_value)
      raise ArgumentError.new('target_value is required') if self.class.needs_target_value?(source: source, target: target) && target_value.nil?

      HousingAttribute.transaction do
        value_map = definition_value_map(source, target, target_value)
        counts = move_rows(
          source.housing_attributes.with_deleted,
          held: self.class.held_keys(target.housing_attributes),
          definition: target,
          value_map: value_map,
        )
        valued_moved = counts.delete(:valued_moved)
        counts[:values_dropped] = source.has_values? && !target.has_values? ? valued_moved : 0
        counts[:drafts_updated] = rewrite_drafts do |pair|
          next pair unless pair['definition_id'] == source.id

          { 'definition_id' => target.id, 'definition_value_id' => value_map[pair['definition_value_id']] }
        end
        source.destroy!
        counts
      end
    end

    def values(source:, target:)
      validate_values!(source, target)

      HousingAttribute.transaction do
        scope = HousingAttribute.with_deleted.where(definition_value_id: source.id)
        held = self.class.held_keys(HousingAttribute.where(definition_value_id: target.id))
        counts = move_rows(scope, held: held, definition: target.definition, value_map: { source.id => target.id })
        counts.delete(:valued_moved)
        counts[:values_dropped] = 0
        counts[:drafts_updated] = rewrite_drafts do |pair|
          pair['definition_value_id'] == source.id ? pair.merge('definition_value_id' => target.id) : pair
        end
        source.destroy!
        counts
      end
    end

    private

    def validate_definitions!(source, target, target_value)
      raise Error.new('The housing attribute cannot be merged into itself.') if source.id == target.id
      raise Error.new('The housing attribute to merge no longer exists.') if source.deleted?
      raise Error.new('Cannot merge into a deleted or inactive housing attribute.') if target.deleted? || !target.active?
      return if target_value.nil?
      raise Error.new("The chosen value does not belong to #{target.name}.") if target_value.definition_id != target.id || target_value.deleted?
      raise Error.new('Cannot give moved rows an inactive value.') unless target_value.active?
    end

    def validate_values!(source, target)
      raise Error.new('A value cannot be merged into itself.') if source.id == target.id
      raise Error.new('Both values must belong to the same housing attribute.') if source.definition_id != target.definition_id
      raise Error.new('The value to merge no longer exists.') if source.deleted?
      raise Error.new('Cannot merge into a deleted or inactive value.') if target.deleted? || !target.active?
    end

    # Maps each source value id to the id that rows and drafts should carry
    # after the merge. nil means the value is dropped.
    def definition_value_map(source, target, target_value)
      return Hash.new(target_value.id) if !source.has_values? && target.has_values?
      return Hash.new(nil) unless target.has_values?

      existing = target.definition_values.index_by { |value| value.value.downcase }
      source.definition_values.order(:sort_order, :id).each_with_object({}) do |value, map|
        match = existing[value.value.downcase] || target.definition_values.create!(value: value.value, sort_order: value.sort_order, active: value.active)
        existing[match.value.downcase] = match
        map[value.id] = match.id
      end
    end

    # Re-points rows one at a time so paper_trail records each change. A live
    # row that the target already holds is removed instead of moved. Counts
    # cover live rows only; soft-deleted rows are re-pointed but not counted.
    def move_rows(scope, held:, definition:, value_map:)
      counts = { rows_moved: 0, rows_deduplicated: 0, valued_moved: 0 }
      scope.order(:id).each do |row|
        new_value_id = value_map[row.definition_value_id]
        if row.deleted_at.nil? && !held.add?([row.housingable_type, row.housingable_id, new_value_id])
          row.destroy!
          counts[:rows_deduplicated] += 1
          next
        end

        counts[:valued_moved] += 1 if row.definition_value_id && row.deleted_at.nil?
        counts[:rows_moved] += 1 if row.deleted_at.nil?
        # Skips validation so a move cannot fail on a row that was already invalid before the merge.
        row.assign_attributes(definition_id: definition.id, definition_value_id: new_value_id)
        row.save!(validate: false)
      end
      counts
    end

    # Yields each draft attribute pair and saves the units whose pairs changed,
    # dropping pairs that become duplicates. Returns the number of drafts saved.
    def rewrite_drafts
      updated = 0
      VacancySubmission.find_each do |submission|
        units = submission.draft_data['units']
        next unless units.is_a?(Array)

        changed = false
        units.each do |unit|
          pairs = unit['housing_attributes']
          next unless pairs.is_a?(Array)

          rewritten = pairs.map { |pair| yield(pair) }.uniq
          next if rewritten == pairs

          unit['housing_attributes'] = rewritten
          changed = true
        end
        next unless changed

        # The rewrite must not fail on rules the draft already broke, such as a target restricted to other sub-programs.
        submission.draft_data = submission.draft_data.merge('units' => units)
        submission.save!(validate: false)
        updated += 1
      end
      updated
    end
  end
end
