###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'POST /vacancy_submissions/sub_program_section', type: :request do
  let(:user) { create(:user) }
  let(:program) { create(:program) }
  let(:building) { create(:building) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }

  before do
    user.roles << create(:admin_role)
    sign_in user
  end

  describe 'the units shown' do
    let(:other_building) { create(:building) }
    let(:other) { create(:sub_program, program: program, program_type: 'Project-Based', building: other_building) }
    let(:picked_building) { create(:building) }
    let(:draft) do
      create(:vacancy_submission, :draft, user: user, the_program: program, the_sub_program: sub_program).tap do |record|
        record.units = [
          { 'uid' => 'u1', 'building_id' => building.id.to_s, 'unit_number' => '1A' },
          { 'uid' => 'u2', 'building_id' => picked_building.id.to_s, 'unit_number' => '2B' },
        ]
        record.save!
      end
    end

    def request_units(chosen, record: nil, params: {})
      query = { section: 'vacancy', sub_program_id: chosen.id, vacancy_submission_id: record&.id }.compact

      post sub_program_section_vacancy_submissions_path(query), params: params
    end

    # One [unit number, selected building id] per posted unit card, without the template card.
    def shown_units
      page = Nokogiri::HTML(response.body)
      page.css('[data-unit-entry]').reject { |card| card.ancestors('template').any? }.map do |card|
        [card.at_css("input[name$='[unit_number]']")['value'].to_s, card.at_css("select[name$='[building_id]'] option[selected]")&.[]('value')]
      end
    end

    it 'shows the stored units of a saved draft under another sub-program' do
      request_units(other, record: draft)

      expect(shown_units).to eq([['1A', building.id.to_s], ['2B', picked_building.id.to_s]])
    end

    it "shows a new vacancy a blank unit in the chosen sub-program's building" do
      request_units(other)

      expect(shown_units).to eq([['', other_building.id.to_s]])
    end

    it 'ignores posted units and shows the stored ones' do
      request_units(sub_program, record: draft, params: { units: { '0' => { unit_number: '9Z' } } })

      expect(shown_units.map(&:first)).to eq(['1A', '2B'])
      expect(response.body).not_to include('9Z')
    end
  end

  describe 'the documents ticked' do
    before { ['ID Card', 'Pay Stub'].each { |name| sub_program.file_tags.create!(name: name) } }

    it 'ignores posted document names and ticks the stored ones' do
      draft = create(:vacancy_submission, :draft, user: user, the_program: program, the_sub_program: sub_program)
      draft.update!(draft_data: draft.draft_data.merge('required_document_names' => ['Pay Stub']))
      query = { section: 'required_documents', sub_program_id: sub_program.id, vacancy_submission_id: draft.id }

      post sub_program_section_vacancy_submissions_path(query), params: { required_document_names: ['ID Card'], required_documents_posted: '1' }

      ticked = Nokogiri::HTML(response.body).css("input[name='vacancy_submission[required_document_names][]'][checked]")
      expect(ticked.map { |box| box['value'] }).to eq(['Pay Stub'])
    end
  end

  context 'when the user can add vacancies but not view opportunities' do
    let(:submitter) { create(:user) }

    before do
      submitter.roles << create(:role, can_add_vacancies: true, can_view_programs: true)
      sign_in submitter
    end

    it 'renders the section for a stored submission' do
      submission = create(:vacancy_submission, :changes_requested, user: submitter, the_program: program, the_sub_program: sub_program)

      post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: submission.id)

      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("select[name='vacancy_submission[units][0][building_id]']")).to be_present
    end

    it 'renders the section without a stored submission' do
      post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id)

      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("select[name='vacancy_submission[units][0][building_id]']")).to be_present
    end
  end

  context 'when the user can review vacancies but not add them' do
    before do
      reviewer = create(:user)
      reviewer.roles << create(:role, can_review_vacancies: true, can_view_programs: true, can_view_opportunities: true)
      sign_in reviewer
    end

    it 'redirects to root without a stored submission' do
      post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id)

      expect(response).to redirect_to(root_path)
    end

    it 'returns 403 to a script without a stored submission' do
      post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id), xhr: true

      expect(response).to have_http_status(:forbidden)
      expect(response.body).to be_empty
    end
  end
end
