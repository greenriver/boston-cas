###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Archiving, restoring and deleting vacancy submissions', type: :request do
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

  let(:reviewer) { user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true, can_view_programs: true, can_view_opportunities: true) }
  let(:submitter) { user_with(can_add_vacancies: true, can_view_opportunities: true) }
  let(:program) { create(:program, name: 'Sunset Housing') }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: create(:building)) }

  def submission_with(*traits, **attributes)
    create(:vacancy_submission, *traits, user: submitter, the_program: program, the_sub_program: sub_program, **attributes)
  end

  let!(:submission) { submission_with }

  def stored(record = submission)
    VacancySubmission.with_deleted.find(record.id).attributes
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def form_for(path)
    page.at_css("form[action='#{path}']")
  end

  # The delete form and the edit and update forms share a path; only the delete form posts _method=delete.
  def delete_form(record = submission)
    page.css("form[action='#{vacancy_submission_path(record)}']").find { |form| form.at_css("input[name='_method'][value='delete']") }
  end

  context 'when a reviewer is signed in' do
    before { sign_in reviewer }

    it 'archives with the reason and queues one email to the submitter' do
      expect do
        post archive_vacancy_submission_path(submission), params: { reason: 'Filled elsewhere.' }
      end.to have_enqueued_mail(VacancySubmissionsMailer, :archived).once.with(submission, submitter, an_instance_of(VacancySubmissionNote))

      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:notice]).to eq('Submission archived.')
      expect(submission.reload.status).to eq('archived')
      expect(submission.vacancy_submission_notes.sole.body).to eq('Archived. Filled elsewhere.')
    end

    it 'restores and queues one email to the submitter' do
      archived = submission_with(:archived)

      expect do
        post restore_vacancy_submission_path(archived)
      end.to have_enqueued_mail(VacancySubmissionsMailer, :restored).once.with(archived, submitter, 'Awaiting Approval')

      expect(response).to redirect_to(vacancy_submission_path(archived))
      expect(flash[:notice]).to eq('Submission restored.')
      expect(archived.reload.status).to eq('awaiting_approval')
    end

    it 'deletes without queuing an email and returns to the list' do
      expect do
        delete vacancy_submission_path(submission), params: { deletion_state: 'not_approved' }
      end.not_to have_enqueued_job

      expect(response).to redirect_to(vacancy_submissions_path)
      expect(flash[:notice]).to eq('Submission deleted.')
      expect(VacancySubmission.with_deleted.find(submission.id)).to be_deleted
    end

    it 'sends no second email for a repeated archive' do
      post archive_vacancy_submission_path(submission)

      expect do
        post archive_vacancy_submission_path(submission)
      end.not_to have_enqueued_job

      expect(flash[:alert]).to eq('This submission cannot be archived in its current state.')
    end

    describe 'the activity log' do
      let(:reviewer) { user_with(can_review_vacancies: true, can_add_vacancies: true, can_view_all_vacancy_submissions: true, can_view_programs: true) }

      {
        'archive' => ['archived', ->(record) { post archive_vacancy_submission_path(record) }],
        'edit' => ['edited', ->(record) { get edit_vacancy_submission_path(record) }],
        'update' => ['edited', ->(record) { patch vacancy_submission_path(record), params: { vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id } } }],
      }.each do |action, (verb, request)|
        it "records a refused #{action}" do
          archived = submission_with(:archived)
          logged = ActivityLog.where(controller_name: 'vacancy_submissions', action_name: action, item_id: archived.id, user_id: reviewer.id)

          expect { instance_exec(archived, &request) }.to change(logged, :count).by(1)
          expect(flash[:alert]).to eq("This submission cannot be #{verb} in its current state.")
        end
      end
    end

    it 'refuses an update with no program as a status refusal, not a form error' do
      archived = submission_with(:archived)
      reviewer.roles << create(:role, can_add_vacancies: true)

      patch vacancy_submission_path(archived), params: { vacancy_submission: { program_id: '', sub_program_id: '' } }

      expect(response).to redirect_to(vacancy_submission_path(archived))
      expect(flash[:alert]).to eq('This submission cannot be edited in its current state.')
    end

    it 'sends no email for a restore of a submission that is not archived' do
      expect do
        post restore_vacancy_submission_path(submission)
      end.not_to have_enqueued_job

      expect(flash[:alert]).to eq('This submission cannot be restored in its current state.')
      expect(submission.reload.status).to eq('awaiting_approval')
    end

    it 'deletes nothing when posted as not approved after the submission was approved' do
      approved = submission_with(:active)
      before = stored(approved)

      delete vacancy_submission_path(approved), params: { deletion_state: 'not_approved' }

      expect(response).to redirect_to(vacancy_submission_path(approved))
      expect(flash[:alert]).to eq('This submission cannot be deleted in its current state.')
      expect(stored(approved)).to eq(before)
    end

    [nil, 'bogus'].each do |state|
      it "deletes nothing when deletion_state is #{state.inspect}" do
        before = stored

        delete vacancy_submission_path(submission), params: { deletion_state: state }.compact

        expect(flash[:alert]).to eq('This submission cannot be deleted in its current state.')
        expect(stored).to eq(before)
      end
    end

    it 'archives with no reason when the reason is posted as a hash' do
      expect do
        post archive_vacancy_submission_path(submission), params: { reason: { text: 'Filled' } }
      end.to have_enqueued_mail(VacancySubmissionsMailer, :archived).once

      expect(submission.reload.status).to eq('archived')
      expect(submission.vacancy_submission_notes.sole.body).to eq('Archived.')
    end

    it 'refuses an over-length reason and queues no email' do
      before = stored

      expect do
        post archive_vacancy_submission_path(submission), params: { reason: 'a' * (VacancySubmission::MAX_ARCHIVE_REASON_LENGTH + 1) }
      end.not_to have_enqueued_job

      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to eq('The reason must be 2,000 characters or fewer.')
      expect(stored).to eq(before)
    end

    it 'leaves deleted submissions out of every filter and returns a 404 for their pages' do
      kept = submission_with
      archived = submission_with(:archived)
      submission.delete_submission!(user: reviewer, seen_state: 'not_approved')
      archived.delete_submission!(user: reviewer, seen_state: 'not_approved')

      [nil, 'queue', 'all', *VacancySubmission::STATUSES].each do |filter|
        get vacancy_submissions_path, params: { status: filter }.compact

        links = page.css('tbody a').map { |a| a['href'] }
        expected = filter.in?([nil, 'queue', 'all', 'awaiting_approval']) ? [vacancy_submission_path(kept)] : []
        expect(links).to eq(expected), "status filter #{filter.inspect} listed #{links}"
      end

      [submission, archived].each do |deleted|
        get vacancy_submission_path(deleted)
        expect(response).to have_http_status(:not_found)
      end
    end

    it 'offers All Except Archived and one Archived status filter' do
      get vacancy_submissions_path

      options = page.css('select#status option').map { |o| [o['value'], o.text] }
      expect(options).to eq(
        [
          ['queue', 'Queue (Awaiting + Changes Requested)'],
          ['all', 'All Except Archived'],
          ['draft', 'Draft'],
          ['awaiting_approval', 'Awaiting Approval'],
          ['return_changes_requested', 'Return / Changes Requested'],
          ['active', 'Active'],
          ['archived', 'Archived'],
        ],
      )
    end

    it 'offers Archive and Delete, not Restore, on a submitted submission' do
      get vacancy_submission_path(submission)

      expect(form_for(archive_vacancy_submission_path(submission)).at_css('textarea[name=reason]')['maxlength']).to eq('2000')
      expect(page.at_css('#archive-modal .modal-body').text.squish).to include(
        'The submitter will be emailed.',
        'The submission can be restored.',
        "Don't include client details in the reason.",
        'Anyone who can view this submission can read the reason.',
      )
      expect(delete_form).to be_present
      expect(form_for(restore_vacancy_submission_path(submission))).to be_nil
    end

    it 'offers Restore and Delete, not Archive, on an archived submission' do
      archived = submission_with(:archived)

      get vacancy_submission_path(archived)

      expect(page.at_css('h1 + span.badge').text).to eq('Archived')
      expect(form_for(restore_vacancy_submission_path(archived))).to be_present
      expect(page.text.squish).to include('Restoring emails the submitter.')
      expect(delete_form(archived)).to be_present
      expect(form_for(archive_vacancy_submission_path(archived))).to be_nil
      expect(page.at_css('#archive-modal')).to be_nil
    end

    it 'offers no Restore for an archived submission with no status to return to' do
      archived = submission_with(:archived, archived_from_status: nil)

      get vacancy_submission_path(archived)

      expect(form_for(restore_vacancy_submission_path(archived))).to be_nil
      expect(delete_form(archived)).to be_present
    end

    not_approved_warning = 'This submission has not been approved. Deleting it removes the submission and everything entered in it. No vacancy will be created. This can\'t be undone here.'
    approved_warning = 'This submission was approved, and its vouchers and any units already exist. Deleting it does not remove them. It only removes the record of where they came from. This can\'t be undone here.'

    [
      ['awaiting approval', { status: 'awaiting_approval' }, 'not_approved', not_approved_warning],
      ['returned for changes', { status: 'return_changes_requested' }, 'not_approved', not_approved_warning],
      ['active', { status: 'active' }, 'approved', approved_warning],
      ['archived before approval', { status: 'archived', archived_from_status: 'return_changes_requested' }, 'not_approved', not_approved_warning],
      ['archived after approval', { status: 'archived', archived_from_status: 'active' }, 'approved', approved_warning],
    ].each do |description, attributes, state, warning|
      it "warns and posts the #{state} state for a submission #{description}" do
        record = submission_with(**attributes)

        get vacancy_submission_path(record)

        expect(page.at_css('#delete-modal .modal-body').text.squish).to eq(warning)
        expect(delete_form(record).at_css('input[name=deletion_state]')['value']).to eq(state)
      end
    end

    context 'when the submission is archived' do
      let(:reviewer) { user_with(can_review_vacancies: true, can_add_vacancies: true, can_view_all_vacancy_submissions: true, can_view_programs: true) }
      let!(:submission) { submission_with(:archived, archived_from_status: 'return_changes_requested') }

      {
        'approve' => -> { post approve_vacancy_submission_path(submission) },
        'return' => -> { post return_submission_vacancy_submission_path(submission), params: { body: 'Fix it' } },
        'edit' => -> { get edit_vacancy_submission_path(submission) },
        'update' => -> { patch vacancy_submission_path(submission), params: { vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id, notes: 'Changed' } } },
        'resubmit' => -> { post resubmit_vacancy_submission_path(submission) },
      }.each do |action, request|
        it "refuses #{action}" do
          before = stored

          expect { instance_exec(&request) }.not_to have_enqueued_job

          expect(response).to redirect_to(vacancy_submission_path(submission))
          expect(flash[:alert]).to match(/cannot be \w+ in its current state/)
          expect(stored).to eq(before)
        end
      end
    end

    context 'when the program or sub-program has been deleted' do
      let(:reviewer) { user_with(can_review_vacancies: true, can_add_vacancies: true, can_view_all_vacancy_submissions: true, can_view_programs: true, can_edit_programs: true, can_view_opportunities: true) }

      [:program, :sub_program].each do |deleted|
        context "with a deleted #{deleted}" do
          before { send(deleted).destroy }

          it 'opens the submission' do
            get vacancy_submission_path(submission)

            expect(response).to have_http_status(:ok)
            expect(form_for(archive_vacancy_submission_path(submission))).to be_present
          end

          it 'archives and deletes the submission' do
            post archive_vacancy_submission_path(submission)
            expect(submission.reload.status).to eq('archived')

            delete vacancy_submission_path(submission), params: { deletion_state: 'not_approved' }
            expect(VacancySubmission.with_deleted.find(submission.id)).to be_deleted
          end

          it 'opens the edit page of a returned submission' do
            returned = submission_with(:changes_requested)

            get edit_vacancy_submission_path(returned)

            expect(response).to have_http_status(:ok)
            expect(page.at_css('form#vacancy_submission_form')).to be_present
          end

          it 'lists the submission' do
            get vacancy_submissions_path

            link = page.at_css("tbody a[href='#{vacancy_submission_path(submission)}']")
            expect(link.text).to eq(deleted == :program ? '—' : 'Sunset Housing')
          end
        end
      end
    end

    describe 'version history' do
      around do |example|
        PaperTrail.enabled = true
        example.run
      ensure
        PaperTrail.enabled = false
      end

      def whodunnits
        submission.versions.reload.map(&:whodunnit)
      end

      def archive_restore_and_delete
        post archive_vacancy_submission_path(submission)
        post restore_vacancy_submission_path(submission)
        delete vacancy_submission_path(submission), params: { deletion_state: 'not_approved' }
      end

      it 'records the reviewer for archive, restore and delete' do
        expect { archive_restore_and_delete }.to change { whodunnits.size }.by(3)

        expect(whodunnits.last(3)).to eq([reviewer.id.to_s] * 3)
      end

      it 'records both users while impersonating' do
        admin = user_with(can_edit_users: true, can_become_other_users: true)
        sign_in admin
        post impersonate_admin_user_path(reviewer), params: { become_id: reviewer.id }

        expect { archive_restore_and_delete }.to change { whodunnits.size }.by(3)

        expect(whodunnits.last(3)).to eq(["#{admin.id} as #{reviewer.id}"] * 3)
      end
    end
  end

  context 'when the reviewer cannot view opportunities' do
    before { sign_in user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true, can_view_programs: true) }

    it 'returns to the list with the notice after a delete' do
      delete vacancy_submission_path(submission), params: { deletion_state: 'not_approved' }

      expect(response).to redirect_to(vacancy_submissions_path)
      expect(flash[:notice]).to eq('Submission deleted.')
      expect(VacancySubmission.with_deleted.find(submission.id)).to be_deleted
    end
  end

  actions = {
    'archive' => ['awaiting_approval', ->(record) { post archive_vacancy_submission_path(record) }],
    'restore' => ['archived', ->(record) { post restore_vacancy_submission_path(record) }],
    'delete' => ['awaiting_approval', ->(record) { delete vacancy_submission_path(record), params: { deletion_state: 'not_approved' } }],
  }

  actions.each do |action, (status, request)|
    describe action do
      let!(:submission) { submission_with(status: status, archived_from_status: ('awaiting_approval' if status == 'archived')) }

      it 'is refused to a signed-out visitor' do
        before = stored

        expect { instance_exec(submission, &request) }.not_to have_enqueued_job

        expect(response).to redirect_to(new_user_session_path)
        expect(stored).to eq(before)
      end

      it 'is refused to the submitter' do
        sign_in submitter
        before = stored

        expect { instance_exec(submission, &request) }.not_to have_enqueued_job

        expect(response).to redirect_to(root_path)
        expect(stored).to eq(before)
      end

      it 'returns a 404 to a reviewer who cannot see the submission' do
        sign_in user_with(can_review_vacancies: true)
        before = stored

        expect { instance_exec(submission, &request) }.not_to have_enqueued_job

        expect(response).to have_http_status(:not_found)
        expect(stored).to eq(before)
      end
    end
  end

  it 'shows the submitter no archive, restore or delete controls' do
    sign_in submitter
    archived = submission_with(:archived)

    [submission, archived].each do |record|
      get vacancy_submission_path(record)

      expect(response).to have_http_status(:ok)
      expect(form_for(archive_vacancy_submission_path(record))).to be_nil
      expect(form_for(restore_vacancy_submission_path(record))).to be_nil
      expect(delete_form(record)).to be_nil
      expect(page.css('#archive-modal, #delete-modal')).to be_empty
    end
  end
end
