###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissions
  # The parts of the vacancy form that differ between two draft_data hashes.
  class DraftChanges
    def initialize(before, after)
      @before = before
      @after = after
    end

    def sections
      sections = []
      sections << 'Program' if before['program_id'] != after['program_id']
      sections << 'Sub-Program' if before['sub_program_id'] != after['sub_program_id']
      sections << 'Unit Type' if before['is_voucher'] != after['is_voucher']
      sections << 'Vacancy' if comparable_units(before) != comparable_units(after)
      sections << 'Required Documents' if before['required_document_names'] != after['required_document_names']
      sections << 'Notes' if before['notes'] != after['notes']
      sections
    end

    private

    attr_reader :before, :after

    # The form posts housing attribute pairs in catalog display order, which changes when an admin
    # re-sorts groups, attributes or values, so pair order is not part of a unit's contents.
    # Voucher units are compared without housing attributes because saving drops them.
    def comparable_units(data)
      Array(data['units']).map do |unit|
        next unit unless unit.is_a?(Hash)
        next unit.except('housing_attributes') if data['is_voucher']

        unit.merge('housing_attributes' => Array(unit['housing_attributes']).sort_by { |pair| [pair['definition_id'].to_i, pair['definition_value_id'].to_i, pair['text_value'].to_s] })
      end
    end
  end
end
