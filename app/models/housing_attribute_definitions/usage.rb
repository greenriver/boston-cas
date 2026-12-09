###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module HousingAttributeDefinitions
  # The buildings, units and vacancy submissions using one housing attribute.
  # A record holding several values of the attribute is one record.
  class Usage
    Entry = Struct.new(:type, :record, :values, :texts, :buildings, keyword_init: true)

    TYPES = ['Building', 'Unit', 'VacancySubmission'].freeze
    MODELS = { 'Building' => Building, 'Unit' => Unit }.freeze

    def self.counts
      totals = Hash.new(0)
      MODELS.each do |type, model|
        HousingAttribute.where(housingable_type: type, housingable_id: model.select(:id)).group(:definition_id).distinct.count(:housingable_id).each do |definition_id, count|
          totals[definition_id] += count
        end
      end
      VacancySubmission.housing_attribute_definition_counts.each { |definition_id, count| totals[definition_id] += count }
      totals
    end

    def initialize(definition)
      @definition = definition
    end

    def entries(page: 1, per: 50)
      stubs = ordered_stubs
      page_stubs = Kaminari.paginate_array(stubs).page(page).per(per).to_a
      Kaminari.paginate_array(build_entries(page_stubs), total_count: stubs.size).page(page).per(per)
    end

    private

    def held_ids(type)
      HousingAttribute.where(definition_id: @definition.id, housingable_type: type).select(:housingable_id)
    end

    def ordered_stubs
      stubs = MODELS.flat_map do |type, model|
        model.where(id: held_ids(type)).pluck(:id, :name).map { |id, name| [type, id, name.to_s.downcase] }
      end
      stubs += VacancySubmission.holding_housing_attribute_definition(@definition.id).pluck(:id).map { |id| ['VacancySubmission', id, ''] }
      stubs.sort_by { |type, id, name| [TYPES.index(type), name, id] }
    end

    def build_entries(page_stubs)
      ids_by_type = page_stubs.group_by(&:first).transform_values { |stubs| stubs.map(&:second) }
      records = {
        'Building' => load_records(Building, ids_by_type['Building']),
        'Unit' => load_records(Unit.includes(:building), ids_by_type['Unit']),
        'VacancySubmission' => load_records(VacancySubmission, ids_by_type['VacancySubmission']),
      }
      held = {
        'Building' => attribute_values('Building', ids_by_type['Building']),
        'Unit' => attribute_values('Unit', ids_by_type['Unit']),
        'VacancySubmission' => submission_values(records['VacancySubmission'].values),
      }
      submission_buildings = buildings_by_submission(records['VacancySubmission'].values)
      page_stubs.map do |type, id, _|
        held_here = held[type].fetch(id, [])
        Entry.new(
          type: type,
          record: records[type].fetch(id),
          values: @definition.free_text? ? [] : held_here,
          texts: @definition.free_text? ? held_here : [],
          buildings: type == 'VacancySubmission' ? submission_buildings.fetch(id, []) : [],
        )
      end
    end

    def load_records(relation, ids)
      return {} if ids.blank?

      relation.where(id: ids).index_by(&:id)
    end

    def attribute_values(type, ids)
      return {} if ids.blank?
      return attribute_texts(type, ids) if @definition.free_text?

      HousingAttribute.where(definition_id: @definition.id, housingable_type: type, housingable_id: ids).
        includes(:definition_value).group_by(&:housingable_id).
        transform_values { |rows| sort_values(rows.filter_map(&:definition_value)) }
    end

    def attribute_texts(type, ids)
      HousingAttribute.where(definition_id: @definition.id, housingable_type: type, housingable_id: ids).
        pluck(:housingable_id, :text_value).group_by(&:first).
        transform_values { |rows| sort_texts(rows.map(&:last)) }
    end

    def submission_values(submissions)
      pairs_by_id = submissions.to_h { |submission| [submission.id, held_pairs(submission)] }
      return pairs_by_id.transform_values { |pairs| sort_texts(pairs.map { |pair| pair['text_value'] }) } if @definition.free_text?

      value_ids = pairs_by_id.values.flatten.filter_map { |pair| pair['definition_value_id'] }
      by_id = value_ids.empty? ? {} : HousingAttributeDefinitionValue.where(id: value_ids).index_by(&:id)
      pairs_by_id.transform_values do |pairs|
        sort_values(pairs.filter_map { |pair| by_id[pair['definition_value_id'].to_i] if pair['definition_value_id'] })
      end
    end

    def held_pairs(submission)
      holding_units(submission).flat_map { |unit| unit_pairs(unit) }
    end

    def unit_pairs(unit)
      pairs = unit['housing_attributes']
      pairs.is_a?(Array) ? pairs.select { |pair| pair.is_a?(Hash) && pair['definition_id'].to_i == @definition.id } : []
    end

    def holding_units(submission)
      units = submission.draft_data['units']
      return [] unless units.is_a?(Array)

      units.select { |unit| unit.is_a?(Hash) && unit_pairs(unit).any? }
    end

    def buildings_by_submission(submissions)
      ids_by_submission = submissions.to_h { |submission| [submission.id, holding_units(submission).filter_map { |unit| unit['building_id'].presence&.to_i }.uniq] }
      all_ids = ids_by_submission.values.flatten.uniq
      return {} if all_ids.empty?

      by_id = Building.where(id: all_ids).index_by(&:id)
      ids_by_submission.transform_values { |ids| ids.filter_map { |id| by_id[id] }.sort_by { |building| [building.name.to_s.downcase, building.id] } }
    end

    def sort_texts(texts)
      texts.map(&:to_s).reject(&:empty?).uniq.sort_by { |text| [text.downcase, text] }
    end

    def sort_values(values)
      values.uniq.sort_by { |value| [value.sort_order.to_i, value.value.downcase, value.id] }
    end
  end
end
