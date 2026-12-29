###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

class VacancySubmissionsController < ApplicationController
  # The labels of the form's submit buttons, which the browser posts as params[:commit].
  SAVE_DRAFT = 'Save Draft'
  SUBMIT_VACANCY = 'Submit Vacancy'

  SECTIONS = {
    'route' => ->(sp, _vs) {
      { partial: 'vacancy_submissions/route',
        route: VacancySubmission.derive_route(sp) }
    },
    'requirements' => ->(sp, _vs) {
      { partial: 'requirement_manager/inherited_rules',
        inheritee: sp, show_label: false }
    },
    'required_documents' => ->(sp, vs) {
      { partial: 'vacancy_submissions/required_documents',
        sub_program: sp,
        vacancy_submission: vs }
    },
    'vacancy' => ->(sp, vs) {
      { partial: 'vacancy_submissions/vacancy',
        sub_program: sp,
        vacancy_submission: vs,
        is_voucher: VacancySubmission.derive_is_voucher(sp),
        applicability_context: VacancySubmission.applicability_context(sp),
        held_pairs_by_uid: vs.held_housing_pairs_by_uid(sp.id) }
    },
  }.freeze
  before_action :authenticate_user!
  before_action :require_can_view_opportunities!, only: [:index, :new, :create]
  before_action :require_can_submit_or_review_vacancies!, only: [:show, :destroy]
  before_action :require_can_review_vacancies!, only: [:approve, :return_submission, :archive, :restore]
  before_action :require_can_add_vacancies!, only: [:resubmit, :edit, :update]
  before_action :load_submission, only: [:approve, :return_submission, :resubmit, :archive, :restore, :destroy]
  before_action :load_editable_submission, only: [:edit, :update]
  helper_method :submission_params

  def index
    @vacancy_submissions = visible_submissions
      .filtered(program_id: params[:program_id], status_filter: params[:status])
      .order(updated_at: :desc)
      .page(params[:page]).per(25)

    program_ids = @vacancy_submissions.map(&:program_id).uniq.compact
    @programs_by_id = Program.where(id: program_ids).index_by(&:id)
    @buildings_by_id = VacancySubmission.buildings_by_id(@vacancy_submissions)
    @programs = Program.where(id: visible_submissions.program_ids_in_use).order(:name).pluck(:name, :id)
  end

  def show
    @submission = visible_submissions.includes(user: [:contact, :agency]).find(params[:id])
    @notes = @submission.vacancy_submission_notes.includes(:user).order(created_at: :asc)
    @program = Program.find_by(id: @submission.program_id)
    @sub_program = @program&.sub_programs&.find_by(id: @submission.sub_program_id)
  end

  def new
    @vacancy_submission = VacancySubmission.new
    load_form_data
  end

  def create
    saving_draft = params[:commit] == SAVE_DRAFT
    return not_authorized! if saving_draft && !can_add_vacancies?

    program = allowed_programs.find_by(id: submission_params[:program_id])
    sub_program = program&.sub_programs&.find_by(id: submission_params[:sub_program_id])

    unless program && sub_program
      @vacancy_submission = VacancySubmission.new(
        program_id: submission_params[:program_id],
        sub_program_id: submission_params[:sub_program_id],
      )
      assign_posted_entries(@vacancy_submission)
      @vacancy_submission.errors.add(:program_id, :blank) unless program
      @vacancy_submission.errors.add(:sub_program_id, :blank) unless sub_program
      load_form_data(@vacancy_submission)
      return render :new, status: :unprocessable_entity
    end

    @vacancy_submission = VacancySubmission.new(user: current_user, status: 'draft')
    draft_data = build_draft_data(program: program, sub_program: sub_program)
    saving_draft ? create_draft(draft_data) : create_submission(draft_data)
  rescue ActiveRecord::RecordInvalid
    load_form_data(@vacancy_submission)
    render :new, status: :unprocessable_entity
  end

  def edit
    @program = Program.find_by(id: @submission.program_id)
    @sub_program = @program&.sub_programs&.find_by(id: @submission.sub_program_id)
    load_form_data(@submission)
  end

  # The stored status decides what a save means. The button only chooses whether a draft is
  # submitted, so a returned submission never becomes a draft.
  def update
    program = allowed_programs(@submission).find_by(id: submission_params[:program_id])
    sub_program = allowed_sub_programs(@submission).find_by(id: submission_params[:sub_program_id], program_id: program&.id)

    unless program && sub_program
      @program = Program.find_by(id: @submission.program_id)
      @sub_program = @program&.sub_programs&.find_by(id: @submission.sub_program_id)
      load_form_data(@submission)
      assign_posted_entries(@submission)
      @submission.errors.add(:program_id, :blank) unless program
      @submission.errors.add(:sub_program_id, :blank) unless sub_program
      return render :edit, status: :unprocessable_entity
    end

    @program = program
    @sub_program = sub_program
    if params[:commit] == SUBMIT_VACANCY && @submission.draft?
      submit_draft(program: program, sub_program: sub_program)
    else
      save_changes(program: program, sub_program: sub_program)
    end
  rescue VacancySubmission::InvalidTransition
    refuse_transition('edited')
  rescue ActiveRecord::RecordInvalid
    render_failed_edit
  end

  def sub_program_section
    config = SECTIONS[params[:section]]
    return head :not_found unless config

    stored = params[:vacancy_submission_id].present?
    return not_authorized! unless stored ? can_add_vacancies? || can_review_vacancies? : can_view_opportunities?

    vacancy_submission = if stored
      visible_submissions.find(params[:vacancy_submission_id])
    else
      VacancySubmission.new
    end
    sub_program = allowed_sub_programs(vacancy_submission).find(params[:sub_program_id])
    vacancy_submission.required_document_names = Array(params[:required_document_names]) if documents_posted?(params)
    vacancy_submission.units = units_to_show(params, vacancy_submission) if units_posted?(params)

    locals = config.call(sub_program, vacancy_submission)
    render partial: locals.delete(:partial), locals: locals
  end

  def approve
    return refuse_transition('approved') unless @submission.approvable?

    @submission.approve!(user: current_user)
    redirect_to vacancy_submission_path(@submission), notice: 'Submission approved.'
  rescue VacancySubmission::InvalidTransition
    refuse_transition('approved')
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not approve: #{e.record.errors.full_messages.to_sentence}"
  rescue HousingAttributes::Apply::Invalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not approve: #{e.message}"
  rescue StandardError => e
    Rails.logger.error("VacancySubmission ##{@submission.id} approval failed: #{e.class}: #{e.message}")
    redirect_to vacancy_submission_path(@submission),
                alert: 'Could not approve: an unexpected error occurred and no changes were saved.'
  end

  def return_submission
    return redirect_to vacancy_submission_path(@submission), alert: 'Note is required when returning a submission.' if params[:body].blank?

    return refuse_transition('returned') unless @submission.returnable?

    @submission.return_for_changes!(body: params[:body], user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_changes_requested!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission returned for changes.'
  rescue VacancySubmission::InvalidTransition
    refuse_transition('returned')
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not return submission: #{e.record.errors.full_messages.to_sentence}"
  end

  def resubmit
    return refuse_transition('resubmitted') unless @submission.resubmittable?

    @submission.enforce_required_housing_attributes = true
    @submission.resubmit!(user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_resubmitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission resubmitted for review.'
  rescue VacancySubmission::InvalidTransition
    refuse_transition('resubmitted')
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not resubmit: #{e.record.errors.full_messages.to_sentence}"
  end

  def archive
    reason = params[:reason] if params[:reason].is_a?(String)
    note = @submission.archive!(user: current_user, reason: reason)
    VacancySubmissions::Notifier.new(@submission).notify_archived!(note: note)
    redirect_to vacancy_submission_path(@submission), notice: 'Submission archived.'
  rescue VacancySubmission::InvalidTransition
    refuse_transition('archived')
  rescue VacancySubmission::InvalidReason
    limit = helpers.number_with_delimiter(VacancySubmission::MAX_ARCHIVE_REASON_LENGTH)
    redirect_to vacancy_submission_path(@submission), alert: "The reason must be #{limit} characters or fewer."
  end

  def restore
    @submission.unarchive!(user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_restored!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission restored.'
  rescue VacancySubmission::InvalidTransition
    refuse_transition('restored')
  end

  # The posted state picks the permission to check, and each permission allows only its own
  # statuses, so a stale Discard Draft cannot delete a submitted vacancy.
  def destroy
    return discard_draft if params[:deletion_state] == 'draft'
    return not_authorized! unless can_review_vacancies?

    @submission.delete_submission!(user: current_user, seen_state: params[:deletion_state])
    redirect_after_removal('Submission deleted.')
  rescue VacancySubmission::InvalidTransition
    refuse_transition('deleted')
  end

  private

  def load_submission
    @submission = visible_submissions.find(params[:id])
  end

  def load_editable_submission
    @submission = visible_submissions.find(params[:id])
    refuse_transition('edited') unless @submission.editable?
  end

  def refuse_transition(verb)
    redirect_to vacancy_submission_path(@submission), alert: "This submission cannot be #{verb} in its current state."
  end

  def discard_draft
    return not_authorized! unless can_add_vacancies?

    @submission.discard!(user: current_user)
    redirect_after_removal('Draft discarded.')
  rescue VacancySubmission::InvalidTransition
    refuse_transition('discarded')
  end

  def redirect_after_removal(notice)
    redirect_to (can_view_opportunities? ? vacancy_submissions_path : root_path), notice: notice
  end

  def create_draft(draft_data)
    @vacancy_submission.draft_data = draft_data
    @vacancy_submission.save!
    redirect_to vacancy_submission_path(@vacancy_submission), notice: 'Draft saved.'
  end

  def create_submission(draft_data)
    @vacancy_submission.submit!(user: current_user, draft_data: draft_data)
    VacancySubmissions::Notifier.new(@vacancy_submission).notify_submitted!
    redirect_to vacancy_submissions_path, notice: 'Vacancy submission created.'
  end

  # The outer lock keeps the stored values merged into the posted data current. Mail is queued
  # after it commits.
  def submit_draft(program:, sub_program:)
    @submission.with_edit_lock do
      @submission.submit!(user: current_user, draft_data: merged_draft_data(program: program, sub_program: sub_program))
    end
    VacancySubmissions::Notifier.new(@submission).notify_submitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Vacancy submitted.'
  end

  def save_changes(program:, sub_program:)
    notice = nil
    saved = @submission.with_edit_lock do
      if @submission.draft?
        notice = 'Draft saved.'
        @submission.update(draft_data: merged_draft_data(program: program, sub_program: sub_program))
      else
        notice = 'Submission updated.'
        save_edit(program: program, sub_program: sub_program)
      end
    end
    return render_failed_edit unless saved

    redirect_to vacancy_submission_path(@submission), notice: notice
  end

  def render_failed_edit
    load_form_data(@submission)
    render :edit, status: :unprocessable_entity
  end

  def merged_draft_data(program:, sub_program:)
    @submission.draft_data.merge(build_draft_data(program: program, sub_program: sub_program))
  end

  # Runs under the edit lock, so the stored form data merged here is current.
  def save_edit(program:, sub_program:)
    draft_data = merged_draft_data(program: program, sub_program: sub_program)
    changed_sections = detect_changed_sections(@submission.draft_data, draft_data)

    @submission.enforce_required_housing_attributes = true
    saved = @submission.update(draft_data: draft_data)
    if saved && changed_sections.any?
      @submission.vacancy_submission_notes.create!(
        user: current_user,
        note_type: 'status_change',
        body: "Updated: #{changed_sections.join(', ')}.",
      )
    end
    saved
  end

  def build_draft_data(program:, sub_program:)
    {
      'program_id' => program.id,
      'sub_program_id' => sub_program.id,
      'route' => VacancySubmission.derive_route(sub_program),
      'is_voucher' => VacancySubmission.derive_is_voucher(sub_program),
      'units' => submitted_units(sub_program),
      'required_document_names' => submitted_document_names(sub_program),
      'notes' => submission_params[:notes].to_s.strip.presence,
    }
  end

  # The units and documents sections load after the page, so a save can arrive without one. The
  # stored values then stay, unless they belong to another sub-program.
  def submitted_units(sub_program)
    return @submission.units if keep_stored_section?(units_posted?(submission_params), sub_program)

    normalize_units(submission_params[:units], stored_submission: @submission)
  end

  def submitted_document_names(sub_program)
    return Array(@submission.required_document_names) if keep_stored_section?(documents_posted?(submission_params), sub_program)

    Array(submission_params[:required_document_names])
  end

  def keep_stored_section?(posted, sub_program)
    !posted && @submission.present? && @submission.sub_program_id == sub_program.id
  end

  # A loaded section posts its marker even when the user has emptied it.
  def units_posted?(source)
    source[:units_posted].present? || source[:units].present?
  end

  def documents_posted?(source)
    source[:required_documents_posted].present? || source[:required_document_names].present?
  end

  # Puts the typed notes and loaded sections on the record for a re-render that saves nothing.
  def assign_posted_entries(submission)
    submission.notes = submission_params[:notes]
    submission.units = units_to_show(submission_params, submission) if units_posted?(submission_params)
    submission.required_document_names = Array(submission_params[:required_document_names]) if documents_posted?(submission_params)
  end

  # Posted units for a form that may now show another sub-program. A building that only matches
  # the default the form was rendered with is cleared, so the new sub-program's default is used.
  def units_to_show(source, submission)
    normalize_units(source[:units], stored_submission: submission).each do |unit|
      unit['building_id'] = nil if unit['building_id'].to_s == source[:default_building_id].to_s
    end
  end

  def detect_changed_sections(old_data, new_data)
    sections = []
    sections << 'Program' if old_data['program_id'] != new_data['program_id']
    sections << 'Sub-Program' if old_data['sub_program_id'] != new_data['sub_program_id']
    sections << 'Unit Type' if old_data['is_voucher'] != new_data['is_voucher']
    sections << 'Vacancy' if comparable_units(old_data) != comparable_units(new_data)
    sections << 'Required Documents' if old_data['required_document_names'] != new_data['required_document_names']
    sections << 'Notes' if old_data['notes'] != new_data['notes']
    sections
  end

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

  def visible_submissions
    VacancySubmission.visible_by(current_user)
  end

  # A saved submission keeps its program and sub-program selectable even when
  # the user has no access to that program.
  def allowed_programs(submission = nil)
    programs = Program.visible_or_editable_by(current_user)
    return programs unless submission&.persisted?

    programs.or(Program.where(id: submission.program_id))
  end

  def allowed_sub_programs(submission = nil)
    sub_programs = SubProgram.where(program_id: Program.visible_or_editable_by(current_user).select(:id))
    return sub_programs unless submission&.persisted?

    sub_programs.or(SubProgram.where(id: submission.sub_program_id))
  end

  def require_can_submit_or_review_vacancies!
    not_authorized! unless can_add_vacancies? || can_review_vacancies?
  end

  def submission_params
    params.require(:vacancy_submission).permit(
      :program_id, :sub_program_id, :notes, :units_posted, :default_building_id, :required_documents_posted,
      units: [
        :uid, :name, :building_id, :unit_number,
        :date_ready, :age_limit, :bedrooms, :notes,
        housing_attribute_definition_ids: [],
        housing_attribute_value_ids: [],
        housing_attribute_texts: {},
        accessibility: [],
        media_links: [:url, :label],
        requirements_attributes: [:id, :rule_id, :positive, :variable, :_destroy]
      ],
      required_document_names: []
    )
  end

  # Users without can_assign_requirements keep each unit's stored requirements;
  # whatever requirements they post are ignored.
  def normalize_units(units_params, stored_submission: nil)
    return [] if units_params.blank? || !units_params.respond_to?(:values)

    stored_requirements = stored_submission&.persisted? ? stored_submission.requirements_by_unit_uid : {}
    units_params.values.map do |unit|
      h = unit.respond_to?(:to_unsafe_h) ? unit.to_unsafe_h : unit.to_h
      h['housing_attributes'] = posted_housing_attributes(h)
      h['media_links'] = Array(h['media_links']&.values).reject { |l| l['url'].blank? && l['label'].blank? }
      h['uid'] = h['uid'].presence || SecureRandom.uuid
      posted_requirements = posted_unit_requirements(h)
      # Removed from the hash so a uid posted twice keeps its requirements on one unit only.
      h['requirements'] = can_assign_requirements? ? posted_requirements : stored_requirements.delete(h['uid']) || []
      h
    end
  end

  # The form posts definition and value ids. A unit may instead carry housing_attributes as a
  # numeric-keyed hash of pairs. Both end up as cleaned pairs.
  def posted_housing_attributes(unit_hash)
    definition_ids = unit_hash.delete('housing_attribute_definition_ids')
    value_ids = unit_hash.delete('housing_attribute_value_ids')
    texts = unit_hash.delete('housing_attribute_texts')
    forwarded = unit_hash['housing_attributes']
    if forwarded.present? && definition_ids.nil? && value_ids.nil? && texts.nil?
      pairs = (forwarded.is_a?(Hash) ? forwarded.values : Array(forwarded)).select { |pair| pair.respond_to?(:key?) }
      return VacancySubmission.existing_housing_attribute_pairs(pairs)
    end

    VacancySubmission.normalize_housing_attributes(definition_ids: definition_ids, value_ids: value_ids, texts: texts || {})
  end

  # The form posts requirements_attributes. A unit may instead carry requirements as a
  # numeric-keyed hash.
  def posted_unit_requirements(unit_hash)
    return normalize_requirements(unit_hash.delete('requirements_attributes')) if unit_hash.key?('requirements_attributes')

    reqs = unit_hash['requirements']
    reqs.is_a?(Hash) ? reqs.values : Array(reqs)
  end

  def normalize_requirements(reqs_params)
    return [] if reqs_params.blank?

    reqs_params.values.reject { |r| r['_destroy'].to_s == '1' }.map do |r|
      { 'rule_id' => r['rule_id'].to_s, 'positive' => r['positive'].to_s, 'variable' => r['variable'].to_s }
    end
  end

  def load_form_data(submission = nil)
    @programs = allowed_programs(submission).order(:name).includes(:match_route)
    sub_programs = allowed_sub_programs(submission).open
    sub_programs = sub_programs.or(SubProgram.where(id: submission.sub_program_id)) if submission
    sub_programs_by_program = sub_programs.order(:name).group_by(&:program_id)
    @programs_data = @programs.map do |p|
      {
        id: p.id,
        name: p.name,
        resource_type: nil,
        sub_programs: sub_programs_by_program.fetch(p.id, []).map do |sp|
          {
            id: sp.id,
            name: sp.name.presence || '(unnamed)',
            is_voucher: VacancySubmission.derive_is_voucher(sp),
            program_type: sp.program_type,
          }
        end,
      }
    end
    load_form_sections(submission)
  end

  # These sections hold what the user typed, so the page renders them itself: a save sent
  # before the form's JavaScript requests them still posts those values.
  def load_form_sections(submission)
    @form_sub_program = allowed_sub_programs(submission).find_by(id: submission&.sub_program_id)
    @form_sections = {}
    return unless @form_sub_program

    ['required_documents', 'vacancy'].each do |section|
      locals = SECTIONS[section].call(@form_sub_program, submission)
      @form_sections[section] = { partial: locals.delete(:partial), locals: locals }
    end
  end
end
