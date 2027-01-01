###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Acting from a vacancy submission page opened earlier', type: :request do
  include ActiveJob::TestHelper

  # The app's Delayed Job adapter cannot list queued jobs in a spec.
  around do |example|
    original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    example.run
  ensure
    ActiveJob::Base.queue_adapter = original_adapter
  end

  let(:user) do
    create(:user).tap { |u| u.roles << create(:role, can_review_vacancies: true, can_add_vacancies: true, can_view_programs: true, can_view_all_vacancy_submissions: true) }
  end

  before do
    create(:bedroom_exact)
    sign_in user
  end

  def stored(record)
    [record.reload.attributes, record.vacancy_submission_notes.reload.map(&:body), Voucher.count]
  end

  # Posts the hidden fields the open page holds for the form at path, plus what the user typed.
  def post_page_form(path, typed)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{path}']")
    hidden = form.css('input[type=hidden]').to_h { |field| [field['name'], field['value']] }
    post path, params: hidden.merge(typed)
  end

  {
    'Approve' => ['awaiting_approval', 'active', :approve_vacancy_submission_path, {}],
    'Return for Changes' => ['awaiting_approval', 'return_changes_requested', :return_submission_vacancy_submission_path, { body: 'Fix it.' }],
    'Resubmit for Approval' => ['return_changes_requested', 'awaiting_approval', :resubmit_vacancy_submission_path, {}],
  }.each do |button, (status, new_status, path_helper, typed)|
    describe button do
      let(:submission) { create(:vacancy_submission, status: status) }
      let(:path) { public_send(path_helper, submission) }

      before { get vacancy_submission_path(submission) }

      it 'is refused when the submission was edited since, changing nothing and queuing no mail' do
        newer = VacancySubmission.find(submission.id)
        newer.update!(draft_data: newer.draft_data.merge('notes' => 'Newer'))
        before = stored(submission)

        expect { post_page_form(path, typed) }.not_to have_enqueued_job

        expect(response).to redirect_to(vacancy_submission_path(submission))
        expect(flash[:alert]).to eq('This submission was changed after you opened it. Nothing was saved. Review it and try again.')
        expect(stored(submission)).to eq(before)
      end

      it 'goes through when nothing changed since' do
        post_page_form(path, typed)

        expect(submission.reload.status).to eq(new_status)
      end
    end
  end

  it 'has no return form on a submission already returned' do
    get vacancy_submission_path(create(:vacancy_submission, :changes_requested))

    expect(response.body).to include('Resubmit for Approval')
    expect(response.body).not_to include('return-modal')
  end
end
