###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissions::Notifier do
  include ActiveJob::TestHelper

  # The app's Delayed Job adapter cannot list queued jobs in a spec.
  around do |example|
    original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    example.run
  ensure
    ActiveJob::Base.queue_adapter = original_adapter
  end

  let(:building) { create(:building) }
  let(:program) { create(:program) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:other_sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }

  def user_with(attributes = {}, **permissions)
    create(:user, **attributes).tap { |u| u.roles << create(:role, **permissions) }
  end

  def do_contact(user, in_sub_program: sub_program)
    SubProgramContact.create!(sub_program: in_sub_program, contact: user.contact, do: true)
    user
  end

  def officer(attributes = {})
    do_contact(user_with(attributes, can_view_assigned_vacancy_submissions: true))
  end

  let(:submitter) { user_with(can_add_vacancies: true) }
  let(:submission) { create(:vacancy_submission, user: submitter, the_program: program, the_sub_program: sub_program) }
  # Takes an action no recipient took.
  let(:bystander) { create(:user) }

  def notifier(actor: bystander, record: submission)
    described_class.new(record, actor: actor)
  end

  # Each queued email as its mailer action and the id of the user it is addressed to.
  def queued
    enqueued_jobs.map do |job|
      _mailer, action, _delivery, options = ActiveJob::Arguments.deserialize(job[:args])
      [action.to_sym, options[:args][1].id]
    end
  end

  def email(action, user)
    [action, user.id]
  end

  let!(:reviewer) { user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true) }
  let!(:reviewer_do) { do_contact(user_with(can_review_vacancies: true, can_view_assigned_vacancy_submissions: true)) }
  let!(:reviewer_limited_to_another_sub_program) do
    limited = user_with({ vacancy_submission_emails: 'assigned' }, can_review_vacancies: true, can_view_all_vacancy_submissions: true)
    do_contact(limited, in_sub_program: other_sub_program)
  end
  let!(:development_officer) { officer }
  let!(:others_who_get_nothing) do
    do_contact(user_with(can_add_vacancies: true)) # DO contact who cannot see another agency's submission
    officer(active: false)
    officer(vacancy_submission_emails: 'none')
    user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true).update!(vacancy_submission_emails: 'none')
    user_with(can_view_assigned_vacancy_submissions: true) # no DO contact row
    do_contact(user_with(can_view_assigned_vacancy_submissions: true), in_sub_program: other_sub_program)
    other_type = user_with(can_view_assigned_vacancy_submissions: true)
    SubProgramContact.create!(sub_program: sub_program, contact: other_type.contact, housing_subsidy_admin: true)
    user_with(can_review_vacancies: true) # cannot see another agency's submission
  end

  {
    notify_submitted!: [:submitted_for_review, :development_officer_submitted],
    notify_resubmitted!: [:resubmitted_for_review, :development_officer_resubmitted],
  }.each do |method, (reviewer_email, officer_email)|
    describe "##{method}" do
      it 'emails reviewers who can see it and the Development Officers, one email each' do
        notifier(actor: submitter).public_send(method)

        expect(queued).to contain_exactly(
          email(reviewer_email, reviewer),
          email(reviewer_email, reviewer_do),
          email(officer_email, development_officer),
        )
      end

      it 'leaves out the reviewer who took the action' do
        notifier(actor: reviewer_do).public_send(method)

        expect(queued).to contain_exactly(email(reviewer_email, reviewer), email(officer_email, development_officer))
      end

      it 'leaves out the Development Officer who took the action' do
        notifier(actor: development_officer).public_send(method)

        expect(queued).to contain_exactly(email(reviewer_email, reviewer), email(reviewer_email, reviewer_do))
      end

      it 'logs the submission id when no reviewer is a recipient' do
        [reviewer, reviewer_do].each { |user| user.update!(vacancy_submission_emails: 'none') }
        warnings = []
        allow(Rails.logger).to receive(:warn) { |message| warnings << message }

        notifier.public_send(method)

        expect(queued).to contain_exactly(email(officer_email, development_officer))
        expect(warnings.grep(/no reviewer/)).to contain_exactly(a_string_including("##{submission.id} "))
      end

      it 'logs no such warning when a reviewer is emailed' do
        warnings = []
        allow(Rails.logger).to receive(:warn) { |message| warnings << message }

        notifier.public_send(method)

        expect(warnings.grep(/no reviewer/)).to be_empty
      end
    end
  end

  {
    notify_changes_requested!: [:changes_requested, :development_officer_changes_requested],
    notify_approved!: [:approved, :development_officer_approved],
  }.each do |method, (submitter_email, officer_email)|
    describe "##{method}" do
      it 'emails the submitter and everyone who is a Development Officer for the sub-program' do
        notifier.public_send(method)

        expect(queued).to contain_exactly(
          email(submitter_email, submitter),
          email(officer_email, reviewer_do),
          email(officer_email, development_officer),
        )
      end

      it 'leaves out the Development Officer who took the action' do
        notifier(actor: reviewer_do).public_send(method)

        expect(queued).to contain_exactly(email(submitter_email, submitter), email(officer_email, development_officer))
      end

      it 'sends a submitter who is also a Development Officer only the submitter email' do
        do_contact(submitter.tap { |u| u.roles << create(:role, can_view_assigned_vacancy_submissions: true) })

        notifier.public_send(method)

        expect(queued).to contain_exactly(
          email(submitter_email, submitter),
          email(officer_email, reviewer_do),
          email(officer_email, development_officer),
        )
      end

      it 'sends nothing to a submitter who took the action, even one who is a Development Officer' do
        do_contact(submitter.tap { |u| u.roles << create(:role, can_view_assigned_vacancy_submissions: true) })

        notifier(actor: submitter).public_send(method)

        expect(queued).to contain_exactly(email(officer_email, reviewer_do), email(officer_email, development_officer))
      end

      it 'sends nothing to a submitter with the setting off' do
        submitter.update!(vacancy_submission_emails: 'none')

        notifier.public_send(method)

        expect(queued).to contain_exactly(email(officer_email, reviewer_do), email(officer_email, development_officer))
      end

      it 'still emails the Development Officers when the submission has no submitter' do
        submission.update_columns(user_id: nil)

        notifier(record: submission.reload).public_send(method)

        expect(queued).to contain_exactly(email(officer_email, reviewer_do), email(officer_email, development_officer))
      end
    end
  end

  describe 'the events only the submitter hears about' do
    let(:note) { submission.archive!(user: bystander) }

    def notify(event, actor: bystander)
      case event
      when :archived then notifier(actor: actor).notify_archived!(note: note)
      when :restored then notifier(actor: actor).notify_restored!
      end
    end

    [:archived, :restored].each do |event|
      it "queues the #{event} email for the submitter alone" do
        notify(event)

        expect(queued).to contain_exactly(email(event, submitter))
      end

      it "queues no #{event} email when the submitter took the action" do
        notify(event, actor: submitter)

        expect(queued).to be_empty
      end

      it "queues no #{event} email when the submitter has the setting off" do
        submitter.update!(vacancy_submission_emails: 'none')

        notify(event)

        expect(queued).to be_empty
      end

      it "queues no #{event} email when the submission has no submitter" do
        note
        submission.update_columns(user_id: nil)
        submission.reload

        notify(event)

        expect(queued).to be_empty
      end
    end

    it 'passes the restored email the status the submission returned to' do
      submission.archive!(user: bystander)
      submission.unarchive!(user: bystander)

      expect { notifier.notify_restored! }.to have_enqueued_mail(VacancySubmissionsMailer, :restored).with(submission, submitter, 'Awaiting Approval')
    end
  end

  describe 'a reviewer who can view all submissions' do
    def review_requests(user)
      notifier.notify_submitted!
      queued.select { |_action, user_id| user_id == user.id }
    end

    it 'gets every review request with the "all" setting, whatever their permissions and Development Officer contacts' do
      user = user_with(can_review_vacancies: true, can_view_all_vacancy_submissions: true, can_view_assigned_vacancy_submissions: true)
      do_contact(user, in_sub_program: other_sub_program)

      expect(review_requests(user)).to contain_exactly(email(:submitted_for_review, user))
    end

    it 'gets review requests for their own sub-program with the "assigned" setting' do
      user = user_with({ vacancy_submission_emails: 'assigned' }, can_review_vacancies: true, can_view_all_vacancy_submissions: true)
      do_contact(user)

      expect(review_requests(user)).to contain_exactly(email(:submitted_for_review, user))
    end
  end

  it 'emails a Development Officer whose access comes from viewing all submissions' do
    user = do_contact(user_with(can_view_all_vacancy_submissions: true))

    notifier.notify_approved!

    expect(queued).to include(email(:development_officer_approved, user))
  end

  it 'emails a submitter with the "assigned" setting who is not a Development Officer' do
    submitter.update!(vacancy_submission_emails: 'assigned')

    notifier.notify_approved!

    expect(queued).to include(email(:approved, submitter))
  end

  it 'queues one email for a Development Officer with two contact records' do
    second = create(:contact, user: development_officer)
    SubProgramContact.create!(sub_program: sub_program, contact: second, do: true)

    notifier.notify_approved!

    expect(queued.count(email(:development_officer_approved, development_officer))).to eq(1)
  end

  describe 'a recipient with no contact at their own email address' do
    it 'logs their user id and no address, and queues the email' do
      submitter.contact.update!(email: submitter.email)
      reviewer_do.contact.update!(email: reviewer_do.email)
      development_officer.contact.update_columns(email: 'elsewhere@example.com')
      warnings = []
      allow(Rails.logger).to receive(:warn) { |message| warnings << message }

      notifier.notify_approved!

      expect(warnings).to contain_exactly(a_string_including("user ##{development_officer.id} "))
      expect(warnings.first).not_to include('@')
      expect(queued).to include(email(:development_officer_approved, development_officer))
    end
  end

  describe 'a recipient whose email cannot be queued' do
    it 'queues the other reviewer and the officer, and logs and reports the failure without its message' do
      failed_id = nil
      error = RuntimeError.new('private@example.com')
      allow(VacancySubmissionsMailer).to receive(:submitted_for_review).and_wrap_original do |original, record, user|
        unless failed_id
          failed_id = user.id
          raise error
        end
        original.call(record, user)
      end
      errors = []
      allow(Rails.logger).to receive(:error) { |message| errors << message }
      expect(Sentry).to receive(:capture_exception).with(error)

      notifier.notify_submitted!

      expect([reviewer.id, reviewer_do.id]).to include(failed_id)
      expect(queued.map(&:last)).to contain_exactly(*([reviewer, reviewer_do, development_officer].map(&:id) - [failed_id]))
      expect(errors).to contain_exactly(a_string_including("##{submission.id} ", 'submitted_for_review', "user ##{failed_id} ", 'RuntimeError'))
      expect(errors.first).not_to include('private@example.com')
    end
  end

  describe 'when the recipients cannot be looked up' do
    let(:error) { RuntimeError.new('private@example.com') }
    let(:errors) { [] }

    before do
      allow(Rails.logger).to receive(:error) { |message| errors << message }
    end

    def expect_reported(event)
      expect(Sentry).to have_received(:capture_exception).once.with(error)
      expect(errors).to contain_exactly(a_string_including("##{submission.id} ", " #{event} ", 'RuntimeError'))
      expect(errors.first).not_to include('private@example.com')
    end

    [:submitted, :resubmitted].each do |event|
      it "reports the failure without raising when #{event}" do
        allow(SubProgramContact).to receive(:development_officers).and_raise(error)
        allow(Sentry).to receive(:capture_exception)

        expect { notifier.public_send("notify_#{event}!") }.not_to raise_error

        expect(queued).to be_empty
        expect_reported(event)
      end
    end

    [:changes_requested, :approved].each do |event|
      it "queues the submitter email and reports the failure without raising when #{event}" do
        allow(SubProgramContact).to receive(:development_officers).and_raise(error)
        allow(Sentry).to receive(:capture_exception)

        expect { notifier.public_send("notify_#{event}!") }.not_to raise_error

        expect(queued).to contain_exactly(email(event, submitter))
        expect_reported(event)
      end
    end

    it 'reports the failure without raising when archived' do
      note = submission.archive!(user: bystander)
      allow(submission).to receive(:user).and_raise(error)
      allow(Sentry).to receive(:capture_exception)

      expect { notifier.notify_archived!(note: note) }.not_to raise_error

      expect(queued).to be_empty
      expect_reported(:archived)
    end

    it 'reports the failure without raising when restored' do
      allow(submission).to receive(:user).and_raise(error)
      allow(Sentry).to receive(:capture_exception)

      expect { notifier.notify_restored! }.not_to raise_error

      expect(queued).to be_empty
      expect_reported(:restored)
    end
  end
end
