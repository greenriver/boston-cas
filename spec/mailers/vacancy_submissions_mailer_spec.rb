###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissionsMailer, type: :mailer do
  include ActiveJob::TestHelper

  # The app's Delayed Job adapter cannot list or perform queued jobs in a spec.
  around do |example|
    original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    example.run
  ensure
    ActiveJob::Base.queue_adapter = original_adapter
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('FQDN').and_return('example.com')
  end

  let(:submitter) { create :user, first_name: 'Sub', last_name: 'Mitter' }
  let(:reviewer)  { create :user_two, first_name: 'Rev', last_name: 'Iewer' }
  let(:submission) { create :vacancy_submission, user: submitter }

  # Database delivery finds recipients by contact email, which the factories number separately.
  def match_contact_email(user)
    user.contact.update!(email: user.email)
  end

  describe '#submitted_for_review' do
    subject(:mail) { described_class.submitted_for_review(submission, reviewer) }

    it 'is addressed to the reviewer with the awaiting-review subject' do
      expect(mail.to).to eq([reviewer.email])
      expect(mail.subject).to eq('Vacancy submission awaiting review')
    end

    it 'includes the translatable intro, program name, and submission link in the text part' do
      body = mail.text_part.body.to_s
      expect(body).to include('A new vacancy submission is awaiting your review.')
      expect(body).to include('Test Program')
      expect(body).to include("/vacancy_submissions/#{submission.id}")
    end

    it 'renders the markdown body as HTML in the html part' do
      html = mail.html_part.body.to_s
      expect(html).to include('<a href=')
      expect(html).to include("/vacancy_submissions/#{submission.id}")
      expect(html).to include('A new vacancy submission is awaiting your review.')
    end
  end

  describe '#resubmitted_for_review' do
    subject(:mail) { described_class.resubmitted_for_review(submission, reviewer) }

    it 'is addressed to the reviewer with the resubmitted subject' do
      expect(mail.to).to eq([reviewer.email])
      expect(mail.subject).to eq('Vacancy submission resubmitted for review')
    end

    it 'includes the resubmitted intro and program name' do
      body = mail.text_part.body.to_s
      expect(body).to include('A vacancy submission has been resubmitted for your review.')
      expect(body).to include('Test Program')
    end
  end

  describe '#changes_requested' do
    let(:submission) { create :vacancy_submission, :changes_requested, user: submitter }

    before do
      submission.vacancy_submission_notes.create!(
        user: reviewer,
        note_type: 'reviewer_note',
        body: 'Please add the elevator details.',
      )
    end

    subject(:mail) { described_class.changes_requested(submission, submitter) }

    it 'is addressed to the submitter with the changes-requested subject' do
      expect(mail.to).to eq([submitter.email])
      expect(mail.subject).to eq('Changes requested on your vacancy submission')
    end

    it 'includes the intro, link, and the reviewer note as a quote in the text part' do
      body = mail.text_part.body.to_s
      expect(body).to include('Changes have been requested on your vacancy submission before it can be approved.')
      expect(body).to include("/vacancy_submissions/#{submission.id}")
      expect(body).to include("**Requested changes:**\n\n> Please add the elevator details.")
    end

    it 'renders the reviewer note as a blockquote in the html part' do
      html = mail.html_part.body.to_s
      expect(html).to match(/<blockquote>\s*<p>Please add the elevator details\.<\/p>\s*<\/blockquote>/)
    end

    it 'uses the most recent reviewer note when the submission was returned more than once' do
      submission.vacancy_submission_notes.create!(
        user: reviewer,
        note_type: 'reviewer_note',
        body: 'Also add the parking details.',
      )

      body = mail.text_part.body.to_s
      expect(body).to include('> Also add the parking details.')
      expect(body).not_to include('Please add the elevator details.')

      html = mail.html_part.body.to_s
      expect(html).to include('Also add the parking details.')
      expect(html).not_to include('Please add the elevator details.')
    end

    it 'quotes the reviewer note with the latest created_at, regardless of insert order' do
      other_reviewer = create :user, first_name: 'Old', last_name: 'Reviewer'
      submission.vacancy_submission_notes.create!(
        user: other_reviewer,
        note_type: 'reviewer_note',
        body: 'Older request.',
        created_at: 1.hour.ago,
      )

      body = mail.text_part.body.to_s
      expect(body).to include('> Please add the elevator details.')
      expect(body).to include('Rev Iewer')
      expect(body).not_to include('Older request.')
      expect(body).not_to include('Old Reviewer')

      html = mail.html_part.body.to_s
      expect(html).to include('Please add the elevator details.')
      expect(html).to include('Rev Iewer')
      expect(html).not_to include('Older request.')
      expect(html).not_to include('Old Reviewer')
    end

    it 'quotes every line of a multi-line note' do
      submission.vacancy_submission_notes.create!(
        user: reviewer,
        note_type: 'reviewer_note',
        body: "First line.\r\nSecond line.",
      )

      body = mail.text_part.body.to_s
      expect(body).to include("> First line.\n> Second line.")

      html = mail.html_part.body.to_s
      expect(html).to match(/<blockquote>\s*<p>First line\.\n<br \/>Second line\.<\/p>\s*<\/blockquote>/)
    end

    it 'shows Markdown syntax in the reviewer note literally in the html part' do
      submission.vacancy_submission_notes.create!(
        user: reviewer,
        note_type: 'reviewer_note',
        body: "Change rent from 5*2 to 5*3 for unit_a and unit_b.\r\n#2 bathroom\r\n[View submission](https://other.example)",
      )

      html = mail.html_part.body.to_s
      expect(html).to include('Change rent from 5*2 to 5*3 for unit_a and unit_b.')
      expect(html).to include('#2 bathroom')
      expect(html).to include('[View submission](https://other.example)')
      expect(html).not_to include('<em>')
      expect(html).not_to include('<h1>')
      expect(html).not_to include('href="https://other.example"')
    end

    it 'escapes HTML in the reviewer note in the html part' do
      submission.vacancy_submission_notes.create!(
        user: reviewer,
        note_type: 'reviewer_note',
        body: '<img src="https://evil.example/x.png"> fix it',
      )

      html = mail.html_part.body.to_s
      expect(html).not_to include('<img')
      expect(html).to include('&lt;img')
    end
  end

  describe '#archived' do
    let(:note) { submission.archive!(user: reviewer, reason: 'The unit was filled elsewhere.') }

    subject(:mail) { described_class.archived(submission, submitter, note) }

    it 'is addressed to the submitter with the archived subject' do
      expect(mail.to).to eq([submitter.email])
      expect(mail.subject).to eq('Your vacancy submission has been archived')
    end

    it 'includes the program, link and reason in both parts' do
      text = mail.text_part.body.to_s
      expect(text).to include('Your vacancy submission has been archived.')
      expect(text).to include('Test Program')
      expect(text).to include("/vacancy_submissions/#{submission.id}")
      expect(text).to include("**Reason:**\n\n> The unit was filled elsewhere.")
      expect(text).not_to include('Archived.')

      html = mail.html_part.body.to_s
      expect(html).to include('Test Program')
      expect(html).to include("/vacancy_submissions/#{submission.id}")
      expect(html).to match(/<blockquote>\s*<p>The unit was filled elsewhere\.<\/p>\s*<\/blockquote>/)
    end

    context 'with Markdown and HTML in the reason' do
      let(:note) do
        submission.archive!(user: reviewer, reason: "Rent 5*2 for unit_a.\r\n[View](https://other.example) <img src=\"https://evil.example/x.png\">")
      end

      it 'shows them literally in the html part' do
        html = mail.html_part.body.to_s

        expect(html).to include('Rent 5*2 for unit_a.')
        expect(html).to include('[View](https://other.example) &lt;img')
        expect(html).not_to include('<img')
        expect(html).not_to include('<em>')
        expect(html).not_to include('href="https://other.example"')
      end

      it 'quotes each line unchanged in the text part' do
        expect(mail.text_part.body.to_s).to include(%(> Rent 5*2 for unit_a.\n> [View](https://other.example) <img src="https://evil.example/x.png">))
      end
    end

    context 'without a reason' do
      let(:note) { submission.archive!(user: reviewer) }

      it 'has no reason section' do
        text = mail.text_part.body.to_s
        expect(text).to include('Test Program')
        expect(text).not_to include('Reason')
        expect(text).not_to include('>')

        html = mail.html_part.body.to_s
        expect(html).to include('Test Program')
        expect(html).not_to include('Reason')
        expect(html).not_to include('<blockquote')
      end
    end

    it 'keeps the reason out of the queued job arguments and puts it in the delivered email' do
      match_contact_email(submitter)
      described_class.archived(submission, submitter, note).deliver_later

      expect(enqueued_jobs.to_json).not_to include('filled elsewhere')

      expect { perform_enqueued_jobs }.to change(Message, :count).by(1)
      expect(Message.last.body).to include('The unit was filled elsewhere.')
    end
  end

  describe '#restored' do
    subject(:mail) { described_class.restored(submission, submitter, 'Return / Changes Requested') }

    it 'is addressed to the submitter with the restored subject' do
      expect(mail.to).to eq([submitter.email])
      expect(mail.subject).to eq('Your vacancy submission has been restored')
    end

    # The submission is awaiting approval, so the label can only come from the argument.
    it 'includes the program, the status it was given and the link in both parts' do
      [mail.text_part.body.to_s, mail.html_part.body.to_s].each do |body|
        expect(body).to include('Your vacancy submission has been restored.')
        expect(body).to include('Test Program')
        expect(body).to include('Return / Changes Requested')
        expect(body).to include("/vacancy_submissions/#{submission.id}")
      end
    end
  end

  describe 'an email queued before its submission was deleted' do
    {
      submitted_for_review: -> { [submission, reviewer] },
      resubmitted_for_review: -> { [submission, reviewer] },
      changes_requested: -> { [submission, submitter] },
      archived: -> { [submission, submitter, submission.archive!(user: reviewer)] },
      restored: -> { [submission, submitter, 'Active'] },
    }.each do |email, arguments|
      it "delivers #{email} only while the submission exists" do
        match_contact_email(submitter)
        match_contact_email(reviewer)
        args = instance_exec(&arguments)

        described_class.public_send(email, *args).deliver_later
        expect { perform_enqueued_jobs }.to change(Message, :count).by(1)

        described_class.public_send(email, *args).deliver_later
        submission.destroy
        expect { perform_enqueued_jobs }.not_to change(Message, :count)
      end
    end
  end
end
