###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module HousingAttributes
  # Syncs the housing attribute rows a unit or building holds for one catalog definition.
  class Apply
    class Invalid < StandardError; end

    attr_reader :errors

    def self.remove(housingable:, definition:)
      housingable.housing_attributes.where(definition_id: definition.id).destroy_all
    end

    def initialize(housingable:, definition:, value_ids: [], text_value: nil, enforce_active: true)
      @housingable = housingable
      @definition = definition
      @value_ids = Array(value_ids).compact_blank.map(&:to_i).uniq
      @text_value = text_value.to_s.squish
      @enforce_active = enforce_active
      @errors = []
    end

    def call
      @errors = []
      validate
      return false if errors.any?

      sync_once_retrying_duplicates
      true
    rescue ActiveRecord::RecordInvalid => e
      @errors = [e.message]
      false
    rescue ActiveRecord::RecordNotUnique
      @errors = ["#{definition.name} could not be saved. Please try again."]
      false
    end

    def call!
      call || raise(Invalid.new("#{definition.name}: #{errors.to_sentence}"))
    end

    private

    attr_reader :housingable, :definition, :value_ids, :text_value

    # A concurrent add of the same row rolls this transaction back; the retry sees
    # the committed row and only adds what is still missing. requires_new makes each
    # attempt a savepoint so the retry also works inside a caller's open transaction.
    def sync_once_retrying_duplicates
      HousingAttribute.transaction(requires_new: true) { sync }
    rescue ActiveRecord::RecordNotUnique
      HousingAttribute.transaction(requires_new: true) { sync }
    end

    def held
      housingable.housing_attributes.where(definition_id: definition.id)
    end

    def held_value_ids
      held.pluck(:definition_value_id)
    end

    def validate
      @errors << "#{definition.name} is retired" if @enforce_active && !definition.active? && !held.exists?
      text_error = definition.text_error(text_value)
      @errors << text_error if text_error
      definition.list? ? validate_values : validate_valueless
    end

    def validate_valueless
      @errors << "#{definition.name} does not take values" if value_ids.any?
    end

    def validate_values
      return @errors << 'Choose at least one value' if value_ids.empty?

      count_error = definition.value_count_error(value_ids)
      return @errors << count_error if count_error

      values = definition.definition_values.where(id: value_ids).to_a
      return @errors << "Value does not belong to #{definition.name}" if values.size != value_ids.size
      return unless @enforce_active

      already_held = held_value_ids
      values.each do |value|
        @errors << "#{value.value} is retired" if !value.active? && already_held.exclude?(value.id)
      end
    end

    def sync
      return sync_text if definition.free_text?
      return sync_valueless unless definition.list?

      held.where.not(definition_value_id: value_ids).destroy_all
      (value_ids - held_value_ids).each do |id|
        housingable.housing_attributes.create!(definition: definition, definition_value_id: id)
      end
    end

    def sync_text
      row = held.first
      return housingable.housing_attributes.create!(definition: definition, text_value: text_value) unless row

      row.update!(text_value: text_value) if row.text_value != text_value
    end

    def sync_valueless
      return if held.exists?

      housingable.housing_attributes.create!(definition: definition, include_value: false)
    end
  end
end
