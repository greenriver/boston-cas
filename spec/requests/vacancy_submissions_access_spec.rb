###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Vacancy submission access by role', type: :request do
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

  let(:building) { create(:building) }
  let(:program) { create(:program) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:unit) { { uid: 'u1', building_id: building.id.to_s, unit_number: '1A', date_ready: Date.current.iso8601, age_limit: 'N/A', bedrooms: 'One bedroom' } }

  # Submitted by someone at another agency than the signed-in user.
  def submission(*traits, **attributes)
    create(:vacancy_submission, *traits, the_program: program, the_sub_program: sub_program, **attributes)
  end

  def make_do_contact(user)
    SubProgramContact.create!(sub_program: sub_program, contact: user.contact, do: true)
  end

  def form_params(commit, notes: 'Posted')
    { commit: commit, vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id, units: { '0' => unit }, units_posted: '1', notes: notes } }
  end

  def stored_state
    VacancySubmission.with_deleted.order(:id).map(&:attributes)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  # Every control on the show page that acts on the submission.
  def action_controls(record)
    path = vacancy_submission_path(record)
    page.css("form[action^='#{path}'], a[href='#{edit_vacancy_submission_path(record)}'], #return-modal, #discard-modal, #archive-modal, #delete-modal")
  end

  def section_path(record = nil)
    sub_program_section_vacancy_submissions_path({ section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: record&.id }.compact)
  end

  new_submission_requests = {
    'the new form' => -> { get new_vacancy_submission_path },
    'a submit of a new vacancy' => -> { post vacancy_submissions_path, params: form_params('Submit Vacancy') },
    'a draft of a new vacancy' => -> { post vacancy_submissions_path, params: form_params('Save Draft') },
    'a section for a new vacancy' => -> { post section_path },
  }

  edit_requests = {
    'the edit form' => ->(record) { get edit_vacancy_submission_path(record) },
    'an update' => ->(record) { patch vacancy_submission_path(record), params: form_params('Save Changes') },
    'a resubmit' => ->(record) { post resubmit_vacancy_submission_path(record) },
  }

  review_requests = {
    'an approval' => ['awaiting_approval', ->(record) { post approve_vacancy_submission_path(record) }],
    'a return' => ['awaiting_approval', ->(record) { post return_submission_vacancy_submission_path(record), params: { body: 'Fix it' } }],
    'an archive' => ['awaiting_approval', ->(record) { post archive_vacancy_submission_path(record) }],
    'a restore' => ['archived', ->(record) { post restore_vacancy_submission_path(record) }],
    'a delete' => ['awaiting_approval', ->(record) { delete vacancy_submission_path(record), params: { deletion_state: 'not_approved' } }],
  }

  discard_request = ->(record) { delete vacancy_submission_path(record), params: { deletion_state: 'draft' } }

  # A submission in the given status, with the archive column an archived one needs.
  define_method(:submission_in) do |status, **attributes|
    submission(status: status, archived_from_status: ('awaiting_approval' if status == 'archived'), **attributes)
  end

  def expect_refused(request, record = nil)
    before = stored_state

    expect { instance_exec(*[record].compact, &request) }.not_to have_enqueued_job

    expect(response).to redirect_to(root_path)
    expect(stored_state).to eq(before)
  end

  {
    'view all' => :can_view_all_vacancy_submissions,
    'assigned as the DO contact' => :can_view_assigned_vacancy_submissions,
  }.each do |description, permission|
    context "with only #{description}" do
      let(:user) { user_with(permission => true) }

      before do
        make_do_contact(user)
        sign_in user
      end

      it 'lists the submission and offers no New Vacancy button' do
        record = submission

        get vacancy_submissions_path

        expect(page.at_css("a[href='#{vacancy_submission_path(record)}']")).to be_present
        expect(page.at_css("a[href='#{new_vacancy_submission_path}']")).to be_nil
      end

      ['awaiting_approval', 'return_changes_requested', 'active', 'archived'].each do |status|
        it "shows a submission #{status} with no action controls" do
          record = submission_in(status)

          get vacancy_submission_path(record)

          expect(response).to have_http_status(:ok)
          expect(action_controls(record)).to be_empty
        end
      end

      it 'shows their own draft with no action controls' do
        record = submission(:draft, user: user)

        get vacancy_submission_path(record)

        expect(response).to have_http_status(:ok)
        expect(action_controls(record)).to be_empty
      end

      new_submission_requests.each do |name, request|
        it "refuses #{name}" do
          expect_refused(request)
        end
      end

      edit_requests.each do |name, request|
        it "refuses #{name}" do
          expect_refused(request, submission(:changes_requested))
        end
      end

      review_requests.each do |name, (status, request)|
        it "refuses #{name}" do
          expect_refused(request, submission_in(status))
        end
      end

      it 'refuses a discard of their own draft' do
        expect_refused(discard_request, submission(:draft, user: user))
      end

      it 'refuses a section for the stored submission, with a 403 to a script' do
        record = submission

        post section_path(record)
        expect(response).to redirect_to(root_path)

        post section_path(record), xhr: true
        expect(response).to have_http_status(:forbidden)
        expect(response.body).to be_empty
      end
    end
  end

  context 'with none of the four permissions' do
    let(:user) { user_with(can_view_programs: true, can_edit_programs: true, can_view_opportunities: true) }

    before do
      make_do_contact(user)
      sign_in user
    end

    it 'refuses the list' do
      get vacancy_submissions_path

      expect(response).to redirect_to(root_path)
    end

    it 'refuses the page of their own submission' do
      get vacancy_submission_path(submission(user: user))

      expect(response).to redirect_to(root_path)
    end

    new_submission_requests.each do |name, request|
      it "refuses #{name}" do
        expect_refused(request)
      end
    end
  end

  context 'with only add vacancies' do
    let(:user) { user_with(can_add_vacancies: true) }
    let(:colleague) { create(:user, agency: user.agency) }

    before { sign_in user }

    it 'opens the list with a New Vacancy button, a colleague submission and the new form' do
      record = submission(user: colleague)

      get vacancy_submissions_path
      expect(page.at_css("a[href='#{new_vacancy_submission_path}']")).to be_present

      get vacancy_submission_path(record)
      expect(response).to have_http_status(:ok)

      get new_vacancy_submission_path
      expect(page.css('form input[type=submit]').map { |button| button['value'] }).to include('Save Draft', 'Submit Vacancy')
    end

    it 'serves a section for a new vacancy in a program the user can view' do
      user.roles << create(:role, can_view_programs: true)

      post section_path

      expect(response).to have_http_status(:ok)
    end

    review_requests.each do |name, (status, request)|
      it "refuses #{name}" do
        expect_refused(request, submission_in(status, user: colleague))
      end
    end
  end

  context 'with only review vacancies' do
    let(:user) { user_with(can_review_vacancies: true) }
    let(:colleague) { create(:user, agency: user.agency) }

    before { sign_in user }

    it 'opens the list without a New Vacancy button, and offers Approve on a colleague submission' do
      record = submission(user: colleague)

      get vacancy_submissions_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("a[href='#{new_vacancy_submission_path}']")).to be_nil

      get vacancy_submission_path(record)
      expect(action_controls(record).map { |control| control['action'] }).to include(approve_vacancy_submission_path(record))
    end

    new_submission_requests.each do |name, request|
      it "refuses #{name}" do
        expect_refused(request)
      end
    end

    edit_requests.each do |name, request|
      it "refuses #{name}" do
        expect_refused(request, submission(:changes_requested, user: colleague))
      end
    end
  end

  # Role permissions decide the actions, including on a submission seen only as its DO contact.
  context 'as the DO contact with review vacancies' do
    let(:user) { user_with(can_view_assigned_vacancy_submissions: true, can_review_vacancies: true) }

    before do
      make_do_contact(user)
      sign_in user
    end

    it "returns another agency's submission for changes" do
      record = submission

      post return_submission_vacancy_submission_path(record), params: { body: 'Fix it' }

      expect(record.reload.status).to eq('return_changes_requested')
    end
  end

  context 'as the DO contact with add vacancies' do
    let(:user) { user_with(can_view_assigned_vacancy_submissions: true, can_add_vacancies: true) }

    before do
      make_do_contact(user)
      sign_in user
    end

    it "resubmits another agency's returned submission" do
      record = submission(:changes_requested)

      post resubmit_vacancy_submission_path(record)

      expect(record.reload.status).to eq('awaiting_approval')
    end
  end
end
