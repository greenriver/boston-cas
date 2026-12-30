###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissions
  # The draft_data a posted vacancy form saves over a submission's stored values.
  class DraftData
    # The sub-program changed, and a section holding stored entries was not posted.
    class SectionNotLoaded < StandardError; end

    # params are the permitted form params.
    def initialize(params:, submission:, sub_program:, can_assign_requirements:)
      @params = params
      @submission = submission
      @sub_program = sub_program
      @can_assign_requirements = can_assign_requirements
    end

    # Reads the stored values on each call, so call it once, under the row lock.
    def to_h
      submission.draft_data.merge(
        'program_id' => sub_program.program_id,
        'sub_program_id' => sub_program.id,
        'route' => VacancySubmission.derive_route(sub_program),
        'is_voucher' => VacancySubmission.derive_is_voucher(sub_program),
        'units' => units,
        'required_document_names' => required_document_names,
        'notes' => params[:notes].to_s.strip.presence,
      )
    end

    private

    attr_reader :params, :submission, :sub_program, :can_assign_requirements

    def units
      return submission.units if keep_stored_section?(:units_posted, :units)

      posted_units
    end

    def required_document_names
      return Array(submission.required_document_names) if keep_stored_section?(:required_documents_posted, :required_document_names)

      Array(params[:required_document_names])
    end

    # The units and documents sections load after the page, so a save can arrive without one. The
    # stored values then stay, unless they belong to another sub-program. A loaded section posts
    # its marker even when the user has emptied it.
    def keep_stored_section?(marker, key)
      return false if params[marker].present? || params[key].present?
      return true if submission.sub_program_id == sub_program.id
      raise SectionNotLoaded if submission.public_send(key).present?

      false
    end

    # Users without can_assign_requirements keep each unit's stored requirements;
    # whatever requirements they post are ignored.
    def posted_units
      return [] if params[:units].blank? || !params[:units].respond_to?(:values)

      stored_requirements = submission.persisted? ? submission.requirements_by_unit_uid : {}
      params[:units].values.map do |unit|
        h = unit.to_h
        h['housing_attributes'] = posted_housing_attributes(h)
        h['media_links'] = Array(h['media_links']&.values).reject { |l| l['url'].blank? && l['label'].blank? }
        h['uid'] = h['uid'].presence || SecureRandom.uuid
        posted_requirements = normalize_requirements(h.delete('requirements_attributes'))
        # Removed from the hash so a uid posted twice keeps its requirements on one unit only.
        h['requirements'] = can_assign_requirements ? posted_requirements : stored_requirements.delete(h['uid']) || []
        h
      end
    end

    # Replaces the posted definition ids, value ids and texts with the pairs a unit stores.
    def posted_housing_attributes(unit_hash)
      definition_ids = unit_hash.delete('housing_attribute_definition_ids')
      value_ids = unit_hash.delete('housing_attribute_value_ids')
      texts = unit_hash.delete('housing_attribute_texts')

      VacancySubmission.normalize_housing_attributes(definition_ids: definition_ids, value_ids: value_ids, texts: texts || {})
    end

    def normalize_requirements(reqs_params)
      return [] if reqs_params.blank?

      reqs_params.values.reject { |r| r['_destroy'].to_s == '1' }.map do |r|
        { 'rule_id' => r['rule_id'].to_s, 'positive' => r['positive'].to_s, 'variable' => r['variable'].to_s }
      end
    end
  end
end
