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
  before_action :require_can_view_some_vacancy_submissions!, only: [:index, :show]
  before_action :require_can_submit_or_review_vacancies!, only: [:destroy]
  before_action :require_can_review_vacancies!, only: [:approve, :return_submission, :archive, :restore]
  before_action :require_can_add_vacancies!, only: [:new, :create, :resubmit, :edit, :update]
  before_action :load_submission, only: [:edit, :update, :approve, :return_submission, :resubmit, :archive, :restore, :destroy]
  # Not rescue_from or a redirect in a before_action: both skip the after_action that logs the
  # refused request.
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
    choices = program_choices
    program = choices.find_program(submission_params[:program_id])
    sub_program = program && choices.find_sub_program(submission_params[:sub_program_id], program: program)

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
    return refuse_transition unless @submission.may?(:edit)

    @program = Program.find_by(id: @submission.program_id)
    @sub_program = @program&.sub_programs&.find_by(id: @submission.sub_program_id)
    load_form_data(@submission)
  end

  # The stored status decides what a save means. The button only chooses whether a draft is
  # submitted, so a returned submission never becomes a draft.
  def update
    return refuse_transition unless @submission.may?(:edit)

    choices = program_choices(@submission)
    program = choices.find_program(submission_params[:program_id])
    sub_program = program && choices.find_sub_program(submission_params[:sub_program_id], program: program)

    unless program && sub_program
      return render_stored_edit do |errors|
        errors.add(:program_id, :blank) unless program
        errors.add(:sub_program_id, :blank) unless sub_program
      end
    end

    @program = program
    @sub_program = sub_program
    if params[:commit] == SUBMIT_VACANCY && @submission.draft?
      submit_draft(sub_program)
    else
      save_changes(sub_program)
    end
  rescue VacancySubmissions::DraftData::SectionNotLoaded
    render_stored_edit do |errors|
      errors.add(:sub_program_id, 'was changed before its units and documents loaded. Nothing was saved. Select it again and wait for them to load.')
    end
  rescue ActiveRecord::RecordInvalid
    load_form_data(@submission)
    render :edit, status: :unprocessable_entity
  end

  def sub_program_section
    config = SECTIONS[params[:section]]
    return head :not_found unless config

    stored = params[:vacancy_submission_id].present?
    return not_authorized! unless can_add_vacancies? || (stored && can_review_vacancies?)

    vacancy_submission = if stored
      visible_submissions.find(params[:vacancy_submission_id])
    else
      VacancySubmission.new
    end
    sub_program = program_choices(vacancy_submission).find_sub_program(params[:sub_program_id])
    raise ActiveRecord::RecordNotFound unless sub_program

    locals = config.call(sub_program, vacancy_submission)
    render partial: locals.delete(:partial), locals: locals
  end

  def approve
    @submission.approve!(user: current_user, seen_version: params[:seen_version])
    notify_approved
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

    @submission.return_for_changes!(body: params[:body], user: current_user, seen_version: params[:seen_version])
    notifier(@submission).notify_changes_requested!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission returned for changes.'
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not return submission: #{e.record.errors.full_messages.to_sentence}"
  end

  def resubmit
    @submission.resubmit!(user: current_user, seen_version: params[:seen_version])
    notifier(@submission).notify_resubmitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Submission resubmitted for review.'
  rescue ActiveRecord::RecordInvalid => e
    redirect_to vacancy_submission_path(@submission), alert: "Could not resubmit: #{e.record.errors.full_messages.to_sentence}"
  end

  def archive
    reason = params[:reason] if params[:reason].is_a?(String)
    note = @submission.archive!(user: current_user, reason: reason)
    notifier(@submission).notify_archived!(note: note)
    redirect_to vacancy_submission_path(@submission), notice: 'Submission archived.'
  rescue VacancySubmission::InvalidReason
    limit = helpers.number_with_delimiter(VacancySubmission::MAX_ARCHIVE_REASON_LENGTH)
    redirect_to vacancy_submission_path(@submission), alert: "The reason must be #{limit} characters or fewer."
  end

  def restore
    @submission.unarchive!(user: current_user)
    notifier(@submission).notify_restored!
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

  # During impersonation the actor is the administrator, so the impersonated user is still emailed.
  def notifier(submission)
    VacancySubmissions::Notifier.new(submission, actor: true_user)
  end

  # The approval has committed, so a failure here must not be reported as a failed approval.
  def notify_approved
    notifier(@submission).notify_approved!
  rescue StandardError => e
    Rails.logger.error("VacancySubmission ##{@submission.id} approval emails failed: #{e.class}")
    Sentry.capture_exception(e)
  end

  def refuse_invalid_transition
    yield
  rescue VacancySubmission::StaleVersion
    path = action_name == 'update' ? edit_vacancy_submission_path(@submission) : vacancy_submission_path(@submission)
    redirect_to path, alert: 'This submission was changed after you opened it. Nothing was saved. Review it and try again.'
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
    redirect_to vacancy_submissions_path, notice: notice
  end

  def create_draft(draft_data)
    @vacancy_submission.save_edit!(user: current_user, draft_data: draft_data)
    redirect_to vacancy_submission_path(@vacancy_submission), notice: 'Draft saved.'
  end

  def create_submission(draft_data)
    @vacancy_submission.submit!(user: current_user, draft_data: draft_data)
    notifier(@vacancy_submission).notify_submitted!
    redirect_to vacancy_submissions_path, notice: 'Vacancy submission created.'
  end

  # Mail is queued after the submit commits.
  def submit_draft(sub_program)
    @submission.submit!(user: current_user, draft_data: posted_draft_data(@submission, sub_program), seen_version: params[:seen_version])
    notifier(@submission).notify_submitted!
    redirect_to vacancy_submission_path(@submission), notice: 'Vacancy submitted.'
  end

  def save_changes(sub_program)
    @submission.save_edit!(user: current_user, draft_data: posted_draft_data(@submission, sub_program), seen_version: params[:seen_version])
    redirect_to vacancy_submission_path(@submission), notice: (@submission.draft? ? 'Draft saved.' : 'Submission updated.')
  end

  def posted_draft_data(submission, sub_program)
    VacancySubmissions::DraftData.new(params: submission_params, submission: submission, sub_program: sub_program, can_assign_requirements: can_assign_requirements?)
  end

  # Shows the edit form with the stored program, units and documents and the typed notes.
  def render_stored_edit
    @program = Program.find_by(id: @submission.program_id)
    @sub_program = @program&.sub_programs&.find_by(id: @submission.sub_program_id)
    load_form_data(@submission)
    assign_posted_entries(@submission)
    yield @submission.errors
    render :edit, status: :unprocessable_entity
  end

  # Puts the typed notes on the record for a re-render that saves nothing.
  def assign_posted_entries(submission)
    submission.notes = submission_params[:notes]
  end

  def visible_submissions
    VacancySubmission.visible_by(current_user)
  end

  # Not memoized: the lists depend on the program and sub-program the submission holds when built.
  def program_choices(submission = nil)
    VacancySubmissions::ProgramChoices.new(user: current_user, submission: submission)
  end

  def require_can_view_some_vacancy_submissions!
    not_authorized! unless current_user.can_view_some_vacancy_submissions?
  end

  def require_can_submit_or_review_vacancies!
    not_authorized! unless can_add_vacancies? || can_review_vacancies?
  end

  def not_authorized!
    return head(:forbidden) if request.xhr?

    super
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
    choices = program_choices(submission)
    @programs = choices.programs
    @programs_data = choices.as_json_data
    load_form_sections(choices, submission)
  end

  # These sections hold what the user typed, so the page renders them itself: a save sent
  # before the form's JavaScript requests them still posts those values.
  def load_form_sections(choices, submission)
    @form_sub_program = choices.find_sub_program(submission&.sub_program_id)
    @form_sections = {}
    return unless @form_sub_program

    ['required_documents', 'vacancy'].each do |section|
      locals = SECTIONS[section].call(@form_sub_program, submission)
      @form_sections[section] = { partial: locals.delete(:partial), locals: locals }
    end
  end
end
