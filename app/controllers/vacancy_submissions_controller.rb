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

  # How each action names itself when the submission's state refuses it.
  REFUSED_VERBS = {
    'approve' => 'approved',
    'return_submission' => 'returned',
    'resubmit' => 'resubmitted',
    'archive' => 'archived',
    'restore' => 'restored',
    'edit' => 'edited',
    'update' => 'edited',
    'destroy' => 'deleted',
  }.freeze

  before_action :authenticate_user!
  before_action :require_can_view_opportunities!, only: [:index, :new, :create]
  before_action :require_can_submit_or_review_vacancies!, only: [:show, :destroy]
  before_action :require_can_review_vacancies!, only: [:approve, :return_submission, :archive, :restore]
  before_action :require_can_add_vacancies!, only: [:resubmit, :edit, :update]
  before_action :load_submission, only: [:approve, :return_submission, :resubmit, :archive, :restore, :destroy]
  before_action :load_editable_submission, only: [:edit, :update]
  # Not rescue_from, which would skip the after_action that logs the refused request.
  around_action :refuse_invalid_transition, only: [:approve, :return_submission, :resubmit, :archive, :restore, :update, :destroy]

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
    draft_data = posted_draft_data(@vacancy_submission, sub_program)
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
      submit_draft(sub_program)
    else
      save_changes(sub_program)
    end
  rescue ActiveRecord::RecordInvalid
    load_form_data(@submission)
    render :edit, status: :unprocessable_entity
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
    locals = config.call(sub_program, vacancy_submission)
    render partial: locals.delete(:partial), locals: locals
  end

  def approve
    @submission.approve!(user: current_user)
    redirect_to vacancy_submission_path(@submission), notice: 'Submission approved.'
  rescue VacancySubmission::InvalidTransition
    # Ahead of rescue StandardError, which would report an unexpected error.
    raise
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

    @submission.return_for_changes!(body: params[:body], user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_changes_requested!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission returned for changes.'
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not return submission: #{e.record.errors.full_messages.to_sentence}"
  end

  def resubmit
    @submission.resubmit!(user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_resubmitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission resubmitted for review.'
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not resubmit: #{e.record.errors.full_messages.to_sentence}"
  end

  def archive
    reason = params[:reason] if params[:reason].is_a?(String)
    note = @submission.archive!(user: current_user, reason: reason)
    VacancySubmissions::Notifier.new(@submission).notify_archived!(note: note)
    redirect_to vacancy_submission_path(@submission), notice: 'Submission archived.'
  rescue VacancySubmission::InvalidReason
    limit = helpers.number_with_delimiter(VacancySubmission::MAX_ARCHIVE_REASON_LENGTH)
    redirect_to vacancy_submission_path(@submission), alert: "The reason must be #{limit} characters or fewer."
  end

  def restore
    @submission.unarchive!(user: current_user)
    VacancySubmissions::Notifier.new(@submission).notify_restored!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission restored.'
  end

  # The posted state picks the permission to check, and each permission allows only its own
  # statuses, so a stale Discard Draft cannot delete a submitted vacancy.
  def destroy
    return discard_draft if params[:deletion_state] == 'draft'
    return not_authorized! unless can_review_vacancies?

    @submission.delete_submission!(user: current_user, seen_state: params[:deletion_state])
    redirect_after_removal('Submission deleted.')
  end

  private

  def load_submission
    @submission = visible_submissions.find(params[:id])
  end

  def load_editable_submission
    @submission = visible_submissions.find(params[:id])
    refuse_transition unless @submission.may?(:edit)
  end

  def refuse_invalid_transition
    yield
  rescue VacancySubmission::InvalidTransition
    refuse_transition
  end

  def refuse_transition
    discarding = action_name == 'destroy' && params[:deletion_state] == 'draft'
    verb = discarding ? 'discarded' : REFUSED_VERBS.fetch(action_name)
    redirect_to vacancy_submission_path(@submission), alert: "This submission cannot be #{verb} in its current state."
  end

  def discard_draft
    return not_authorized! unless can_add_vacancies?

    @submission.discard!(user: current_user)
    redirect_after_removal('Draft discarded.')
  end

  def redirect_after_removal(notice)
    redirect_to (can_view_opportunities? ? vacancy_submissions_path : root_path), notice: notice
  end

  def create_draft(draft_data)
    @vacancy_submission.save_edit!(user: current_user, draft_data: draft_data)
    redirect_to vacancy_submission_path(@vacancy_submission), notice: 'Draft saved.'
  end

  def create_submission(draft_data)
    @vacancy_submission.submit!(user: current_user, draft_data: draft_data)
    VacancySubmissions::Notifier.new(@vacancy_submission).notify_submitted!
    redirect_to vacancy_submissions_path, notice: 'Vacancy submission created.'
  end

  # Mail is queued after the submit commits.
  def submit_draft(sub_program)
    @submission.submit!(user: current_user, draft_data: posted_draft_data(@submission, sub_program))
    VacancySubmissions::Notifier.new(@submission).notify_submitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Vacancy submitted.'
  end

  def save_changes(sub_program)
    @submission.save_edit!(user: current_user, draft_data: posted_draft_data(@submission, sub_program))
    redirect_to vacancy_submission_path(@submission), notice: (@submission.draft? ? 'Draft saved.' : 'Submission updated.')
  end

  def posted_draft_data(submission, sub_program)
    VacancySubmissions::DraftData.new(params: submission_params, submission: submission, sub_program: sub_program, can_assign_requirements: can_assign_requirements?)
  end

  # Puts the typed notes on the record for a re-render that saves nothing.
  def assign_posted_entries(submission)
    submission.notes = submission_params[:notes]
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
      :program_id, :sub_program_id, :notes, :units_posted, :required_documents_posted,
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
