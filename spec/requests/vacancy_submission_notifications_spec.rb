###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Vacancy submission emails from review actions', type: :request do
  include ActiveJob::TestHelper

  # The app's Delayed Job adapter cannot list queued jobs in a spec.
  around do |example|
    original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    example.run
  ensure
    ActiveJob::Base.queue_adapter = original_adapter
  end

  def user_with(**permissions)
    create(:user).tap { |u| u.roles << create(:role, **permissions) }
  end

  let(:program) { create(:program) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: create(:building)) }
  let(:submitter) { user_with(can_add_vacancies: true) }
  let(:submission) { create(:vacancy_submission, user: submitter, the_program: program, the_sub_program: sub_program) }
  let(:reviewer) { do_contact(user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true, can_view_assigned_vacancy_submissions: true)) }

  def do_contact(user)
    SubProgramContact.create!(sub_program: sub_program, contact: user.contact, do: true)
    user
  end

  def queued
    enqueued_jobs.map do |job|
      _mailer, action, _delivery, options = ActiveJob::Arguments.deserialize(job[:args])
      [action.to_sym, options[:args][1].id]
    end
  end

  describe 'approving' do
    before { sign_in reviewer }

    it 'emails the submitter and not the reviewer who approved' do
      post approve_vacancy_submission_path(submission)

      expect(queued).to contain_exactly([:approved, submitter.id])
      expect(flash[:notice]).to eq('Submission approved.')
    end

    it 'keeps the approval and reports it when the emails fail' do
      error = RuntimeError.new('private@example.com')
      allow(SubProgramContact).to receive(:development_officers).and_raise(error)
      errors = []
      allow(Rails.logger).to receive(:error) { |message| errors << message }
      expect(Sentry).to receive(:capture_exception).with(error)

      post approve_vacancy_submission_path(submission)

      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:notice]).to eq('Submission approved.')
      expect(flash[:alert]).to be_nil
      expect(submission.reload.status).to eq('active')
      expect(errors).to contain_exactly(a_string_including("##{submission.id} ", 'RuntimeError'))
      expect(errors.first).not_to include('private@example.com')
    end

    it 'sends nothing when the approval is refused' do
      submission.update_columns(status: 'return_changes_requested')

      post approve_vacancy_submission_path(submission)

      expect(queued).to be_empty
    end
  end

  it 'emails only the submitter when a reviewer who is a Development Officer returns the submission' do
    sign_in reviewer

    post return_submission_vacancy_submission_path(submission), params: { body: 'Fix the unit number.' }

    expect(queued).to contain_exactly([:changes_requested, submitter.id])
  end

  it 'keeps a submitted vacancy and reports it created when the reviewers cannot be looked up' do
    creator = user_with(can_add_vacancies: true, can_view_programs: true)
    unit = { uid: 'u1', building_id: sub_program.building_id.to_s, unit_number: '1A', date_ready: Date.current.iso8601, age_limit: 'N/A', bedrooms: 'One bedroom' }
    allow(User).to receive(:vacancy_reviewers).and_raise(RuntimeError)
    sign_in creator

    post vacancy_submissions_path, params: {
      commit: 'Submit Vacancy',
      vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id, units: { '0' => unit } },
    }

    expect(response).to redirect_to(vacancy_submissions_path)
    expect(flash[:notice]).to eq('Vacancy submission created.')
    expect(VacancySubmission.where(user: creator).pluck(:status)).to eq(['awaiting_approval'])
  end

  # The person acting is the signed-in admin, not the user they impersonate.
  it 'emails the impersonated user and not the administrator acting as them' do
    admin = do_contact(user_with(can_edit_users: true, can_become_other_users: true, can_view_assigned_vacancy_submissions: true))
    sign_in admin
    post impersonate_admin_user_path(reviewer), params: { become_id: reviewer.id }

    post approve_vacancy_submission_path(submission)

    expect(queued).to contain_exactly([:approved, submitter.id], [:development_officer_approved, reviewer.id])
  end
end
