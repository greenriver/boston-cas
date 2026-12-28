###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Vacancy submission drafts', type: :request do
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

  def assign_program(user, to: program)
    EntityViewPermission.create!(entity: to, agency: user.agency, editable: false)
  end

  let(:program) { create(:program, name: 'Sunset Housing') }
  let(:building) { create(:building) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:author) { user_with(can_add_vacancies: true, can_view_opportunities: true, can_view_assigned_programs: true) }
  let!(:author_permission) { assign_program(author) }
  let!(:reviewer) { user_with(can_review_vacancies: true, can_view_programs: true) }

  let(:complete_unit) do
    { uid: 'u1', building_id: building.id.to_s, unit_number: '1A', date_ready: Date.current.iso8601, age_limit: 'N/A', bedrooms: 'One bedroom' }
  end

  def draft_with(*traits, **attributes)
    create(:vacancy_submission, :draft, *traits, user: author, the_program: program, the_sub_program: sub_program, **attributes)
  end

  def returned_submission
    create(:vacancy_submission, :changes_requested, user: author, the_program: program, the_sub_program: sub_program)
  end

  def form_params(commit, program_id: program.id, sub_program_id: sub_program.id, **fields)
    { commit: commit, vacancy_submission: { program_id: program_id, sub_program_id: sub_program_id, **fields } }
  end

  def save_draft(record, **options)
    patch vacancy_submission_path(record), params: form_params('Save Draft', **options)
  end

  def submit(record, **options)
    patch vacancy_submission_path(record), params: form_params('Submit Vacancy', **options)
  end

  def stored(record)
    VacancySubmission.with_deleted.find(record.id).attributes
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def form_buttons
    page.css('#vacancy_submission_form input[type=submit]').map { |button| button['value'] }
  end

  def section_container(target)
    page.at_css("[data-vacancy-submission-form-target=#{target}]")
  end

  def input_value(path)
    page.at_css("input[name='vacancy_submission#{path}']")['value']
  end

  def checked_documents
    page.css("input[name='vacancy_submission[required_document_names][]'][checked]").map { |box| box['value'] }
  end

  def typed_notes
    page.at_css("textarea[name='vacancy_submission[notes]']").text.strip
  end

  def field_errors(name)
    page.css(".vacancy_submission_#{name}.has-error").text.squish
  end

  # Posts what the rendered form holds as a browser would, without running any JavaScript.
  # filled_in adds what the user types on that page, keyed by field name.
  def post_rendered_form(button, filled_in = {})
    form = page.at_css('#vacancy_submission_form')
    pairs = rendered_pairs(form) + filled_in.to_a + [['commit', button]]

    post form['action'], params: Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
  end

  def rendered_pairs(scope)
    fields = scope.css('input[name], select[name], textarea[name]').reject { |field| field['disabled'] || field.ancestors('template').any? }
    fields.flat_map { |field| posted_values(field).map { |value| [field['name'], value] } }
  end

  def posted_values(field)
    case field.name
    when 'textarea'
      [field.text.delete_prefix("\n")]
    when 'select'
      options = field.css('option')
      chosen = options.select { |option| option['selected'] }
      chosen = options.first(1) if chosen.empty? && !field['multiple']
      chosen.map { |option| option['value'] || option.text }
    else
      return [] if field['type'].in?(['submit', 'button'])
      return [] if field['type'].in?(['checkbox', 'radio']) && !field['checked']

      [field['value'].to_s]
    end
  end

  def delete_form(record)
    page.css("form[action='#{vacancy_submission_path(record)}']").find { |form| form.at_css("input[name='_method'][value='delete']") }
  end

  context 'when the author is signed in' do
    before { sign_in author }

    it 'saves an incomplete new vacancy as a draft without emailing anyone' do
      expect do
        post vacancy_submissions_path, params: form_params('Save Draft', units: { '0' => { uid: 'u1', unit_number: '' } }, notes: 'So far')
      end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

      draft = VacancySubmission.sole
      expect(response).to redirect_to(vacancy_submission_path(draft))
      expect(flash[:notice]).to eq('Draft saved.')
      expect([draft.status, draft.user, draft.submitted_at, draft.notes]).to eq(['draft', author, nil, 'So far'])
      expect(draft.units.map { |unit| unit['uid'] }).to eq(['u1'])
      expect(draft.vacancy_submission_notes).to be_empty
    end

    it 'saves a draft again without logging activity or emailing anyone' do
      draft = draft_with

      expect do
        save_draft(draft, units: { '0' => complete_unit.merge(unit_number: '9Z') }, notes: 'Later')
      end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

      expect(response).to redirect_to(vacancy_submission_path(draft))
      expect(draft.reload.status).to eq('draft')
      expect([draft.units.sole['unit_number'], draft.notes]).to eq(['9Z', 'Later'])
      expect(draft.vacancy_submission_notes).to be_empty
    end

    it 'emails each reviewer once when a draft is submitted' do
      draft = draft_with

      expect do
        submit(draft, units: { '0' => complete_unit })
      end.to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review).once.with(draft, reviewer)

      expect(response).to redirect_to(vacancy_submission_path(draft))
      expect(flash[:notice]).to eq('Vacancy submitted.')
      expect(draft.reload.status).to eq('awaiting_approval')
      expect(draft.submitted_at).to be_within(1.minute).of(Time.current)
      expect(draft.vacancy_submission_notes.sole.body).to eq('Initial submission.')
    end

    it 'keeps what was typed after a failed submit and leaves the draft unchanged' do
      draft = draft_with
      before = stored(draft)

      expect do
        submit(draft, units: { '0' => complete_unit.merge(unit_number: '', date_ready: '2030-01-01') }, notes: 'Keep me')
      end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(stored(draft)).to eq(before)
      expect(draft.vacancy_submission_notes).to be_empty
      expect(typed_notes).to eq('Keep me')
      expect(input_value('[units][0][date_ready]')).to eq('2030-01-01')
      errors = JSON.parse(page.at_css('[data-vacancy-submission-form-target=vacancyContainer]')['data-field-errors'])
      expect(errors.map { |error| error['field'] }).to eq(['unit_number'])
      expect(form_buttons).to eq(['Save Draft', 'Submit Vacancy'])
    end

    it 'leaves no row after a failed direct submit and shows the New form again' do
      expect do
        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: { '0' => complete_unit.merge(unit_number: '') })
      end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(VacancySubmission.with_deleted.count).to eq(0)
      form = page.at_css('#vacancy_submission_form')
      expect(form['action']).to eq(vacancy_submissions_path)
      expect(form.at_css('input[name=_method]')).to be_nil
      expect(form_buttons).to eq(['Save Draft', 'Submit Vacancy'])
    end

    ['Save Draft', 'Submit Vacancy'].each do |commit|
      it "keeps typed notes and units when #{commit} is posted to New with no program" do
        post vacancy_submissions_path, params: form_params(commit, program_id: '', sub_program_id: '', notes: 'Keep me', units: { '0' => complete_unit }, units_posted: '1')

        expect(response).to have_http_status(:unprocessable_entity)
        expect(VacancySubmission.count).to eq(0)
        expect(typed_notes).to eq('Keep me')
        expect(input_value('[units][0][unit_number]')).to eq('1A')
        expect(input_value('[units_posted]')).to eq('1')
      end
    end

    it 'keeps typed notes, units and documents when a draft is saved with no program' do
      sub_program.file_tags.create!(name: 'ID Card')
      draft = draft_with
      before = stored(draft)

      save_draft(draft, program_id: '', sub_program_id: '', notes: 'Keep me', units: { '0' => complete_unit.merge(unit_number: '7C') }, units_posted: '1', required_document_names: ['ID Card'], required_documents_posted: '1')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(stored(draft)).to eq(before)
      expect(typed_notes).to eq('Keep me')
      expect(input_value('[units][0][unit_number]')).to eq('7C')
      expect(checked_documents).to eq(['ID Card'])
    end

    it 'renders only permitted entries, escaped, as hidden fields on a refused page with no sub-program' do
      markup = '"><script>alert(1)</script>&lt;'
      key = '"><img src=x>&lt;'
      unit = { 'unit_number' => markup, 'housing_attribute_texts' => { key => markup }, 'unlisted' => 'x' }

      post vacancy_submissions_path, params: form_params('Submit Vacancy', program_id: '', sub_program_id: '', status: 'active', units: { '0' => unit }, units_posted: '1', required_document_names: [markup], required_documents_posted: '1')

      fields = ->(target) { section_container(target).css('input').map { |field| ['type', 'name', 'value'].map { |attribute| field[attribute] } } }
      expect(fields.call('vacancyContainer')).to contain_exactly(
        ['hidden', 'vacancy_submission[units_posted]', '1'],
        ['hidden', 'vacancy_submission[units][0][unit_number]', markup],
        ['hidden', "vacancy_submission[units][0][housing_attribute_texts][#{key}]", markup],
      )
      expect(fields.call('documentsContainer')).to contain_exactly(
        ['hidden', 'vacancy_submission[required_documents_posted]', '1'],
        ['hidden', 'vacancy_submission[required_document_names][]', markup],
      )
      expect(['documentsContainer', 'vacancyContainer'].flat_map { |target| section_container(target).css('script, img').to_a }).to be_empty
      expect(response.body).not_to include('<script>alert(1)</script>', key)
    end

    it 'keeps entries across sub-programs only on a page shown after a refused save' do
      keep_entries = -> { page.at_css('#vacancy_submission_form')['data-vacancy-submission-form-keep-entries-value'] }
      draft = draft_with

      opened = [new_vacancy_submission_path, edit_vacancy_submission_path(draft)].map do |path|
        get path
        keep_entries.call
      end
      submit(draft, units: { '0' => complete_unit.merge(unit_number: '') })

      expect([*opened, keep_entries.call]).to eq(['false', 'false', 'true'])
    end

    describe 'entries in the query of a page request' do
      let(:query) do
        {
          vacancy_submission: {
            units_posted: '1',
            units: { '0' => complete_unit.merge(unit_number: '7C') },
            required_documents_posted: '1',
            required_document_names: ['ID Card'],
          },
        }
      end

      def request_entries_shown
        fields = ['documentsContainer', 'vacancyContainer'].flat_map { |target| section_container(target).css('input').map { |field| field['name'] } }
        [fields, page.at_css('#vacancy_submission_form')['data-vacancy-submission-form-keep-entries-value']]
      end

      it 'renders none of them on the New form' do
        get new_vacancy_submission_path, params: query

        expect(response).to have_http_status(:ok)
        expect(request_entries_shown).to eq([[], 'false'])
      end

      it 'renders none of them on the Edit form of a draft whose sub-program was deleted' do
        draft = draft_with
        sub_program.destroy!

        get edit_vacancy_submission_path(draft), params: query

        expect(response).to have_http_status(:ok)
        expect(request_entries_shown).to eq([[], 'false'])
      end
    end

    it 'shows the entries of a refused page under another sub-program' do
      other = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
      rent = create(:housing_attribute_definition, :free_text, :applies_everywhere, name: 'Rent')
      [sub_program, other].product(['ID Card', 'Pay Stub']).each { |record, name| record.file_tags.create!(name: name) }
      unit = complete_unit.merge(unit_number: '7C', date_ready: '', housing_attribute_texts: { rent.id => '900' })

      post vacancy_submissions_path, params: form_params('Submit Vacancy', units: { '0' => unit }, units_posted: '1', required_document_names: ['ID Card'], required_documents_posted: '1')
      expect(response).to have_http_status(:unprocessable_entity)

      # The form's JavaScript sends each section's fields under these unprefixed names.
      entries = ['documentsContainer', 'vacancyContainer'].to_h do |target|
        pairs = rendered_pairs(section_container(target)).map { |name, value| [name.sub(/\Avacancy_submission\[(\w+)\]/, '\1'), value] }
        [target, Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))]
      end

      post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: other.id), params: entries['vacancyContainer']

      expect(input_value('[units][0][unit_number]')).to eq('7C')
      expect(input_value("[units][0][housing_attribute_texts][#{rent.id}]")).to eq('900')

      post sub_program_section_vacancy_submissions_path(section: 'required_documents', sub_program_id: other.id), params: entries['documentsContainer']

      expect(checked_documents).to eq(['ID Card'])
    end

    describe 'the building of a unit when the sub-program changes' do
      let(:building) { create(:building, name: 'Site A') }
      let(:other_building) { create(:building, name: 'Site B') }
      let(:picked_building) { create(:building, name: 'Picked Site') }
      let!(:other) { create(:sub_program, program: program, program_type: 'Project-Based', building: other_building) }
      # Unit 1 keeps the preselected building and unit 2 picks its own.
      let(:two_units) do
        { '0' => complete_unit, '1' => complete_unit.merge(uid: 'u2', unit_number: '2B', building_id: picked_building.id.to_s) }
      end
      let(:blank_number) { two_units.merge('0' => complete_unit.merge(unit_number: '')) }
      # What the form posts beside the units.
      let(:loaded) { { units_posted: '1', default_building_id: building.id.to_s } }

      # Requests the units section as the form's JavaScript does, with the entries now on screen:
      # those in the page's units section, or in the section last returned.
      def show_under(chosen, record: nil)
        pairs = rendered_pairs(section_container('vacancyContainer') || page).map { |name, value| [name.sub(/\Avacancy_submission\[(\w+)\]/, '\1'), value] }
        query = { section: 'vacancy', sub_program_id: chosen.id, vacancy_submission_id: record&.id }.compact

        post sub_program_section_vacancy_submissions_path(query), params: Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
      end

      def shown_buildings
        [0, 1].map do |index|
          page.at_css("select[name='vacancy_submission[units][#{index}][building_id]'] option[selected]")&.[]('value').to_i
        end
      end

      it 'moves only an untouched building to the new sub-program after a refused save' do
        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: blank_number, **loaded)
        expect(response).to have_http_status(:unprocessable_entity)

        show_under(other)
        expect(shown_buildings).to eq([other_building.id, picked_building.id])

        show_under(sub_program)
        expect(shown_buildings).to eq([building.id, picked_building.id])
      end

      it 'moves an untouched building off a sub-program that closed before Submit' do
        sub_program.update!(closed: true)

        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: two_units, **loaded)
        expect(response).to have_http_status(:unprocessable_entity)

        show_under(other)
        expect(shown_buildings).to eq([other_building.id, picked_building.id])
      end

      it 'moves an untouched building when the program was refused twice' do
        author_permission.destroy!
        assign_program(author, to: create(:program))

        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: two_units, **loaded)
        expect(response).to have_http_status(:unprocessable_entity)
        post_rendered_form('Submit Vacancy')
        expect(response).to have_http_status(:unprocessable_entity)

        assign_program(author)
        show_under(other)
        expect(shown_buildings).to eq([other_building.id, picked_building.id])
      end

      it "shows the stored sub-program's building when an edit is refused with no program" do
        draft = draft_with

        # The entries hold the default of the sub-program chosen before the program was cleared.
        save_draft(draft, program_id: '', sub_program_id: '', units: two_units.merge('0' => complete_unit.merge(building_id: other_building.id.to_s)), units_posted: '1', default_building_id: other_building.id.to_s)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(shown_buildings).to eq([building.id, picked_building.id])
      end

      it 'moves an untouched building on a refused draft but not on its first page' do
        draft = draft_with
        draft.update!(draft_data: draft.draft_data.merge('units' => two_units.values.map(&:stringify_keys)))

        submit(draft, units: blank_number, **loaded)
        expect(response).to have_http_status(:unprocessable_entity)
        show_under(other, record: draft)
        expect(shown_buildings).to eq([other_building.id, picked_building.id])

        get edit_vacancy_submission_path(draft)
        # The form's JavaScript sends no entries from a page that no save refused.
        expect(page.at_css('#vacancy_submission_form')['data-vacancy-submission-form-keep-entries-value']).to eq('false')
        post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: other.id, vacancy_submission_id: draft.id)
        expect(shown_buildings).to eq([building.id, picked_building.id])
      end
    end

    describe 'sections the form did not load' do
      let(:documents) { { 'required_document_names' => ['ID Card'] } }

      def with_documents(record)
        record.update!(draft_data: record.draft_data.merge(documents))
        record
      end

      {
        'a draft' => -> { draft_with },
        'a returned submission' => -> { returned_submission },
      }.each do |description, build|
        it "keeps the stored units and documents of #{description}" do
          record = with_documents(instance_exec(&build))
          units = record.units

          save_draft(record, notes: 'Only notes')

          expect(response).to redirect_to(vacancy_submission_path(record))
          record.reload
          expect([record.units, record.required_document_names, record.notes]).to eq([units, ['ID Card'], 'Only notes'])
        end
      end

      it 'clears the units and documents of a loaded section that posts none' do
        draft = with_documents(draft_with)

        save_draft(draft, units_posted: '1', required_documents_posted: '1')

        draft.reload
        expect([draft.units, draft.required_document_names]).to eq([[], []])
      end

      it 'does not carry units or documents over to another sub-program' do
        draft = with_documents(draft_with)
        other = create(:sub_program, program: program, program_type: 'Project-Based', building: building)

        save_draft(draft, sub_program_id: other.id)

        draft.reload
        expect([draft.sub_program_id, draft.units, draft.required_document_names]).to eq([other.id, [], []])
      end

      it 'marks each loaded section' do
        draft = draft_with
        voucher_sub_program = create(:sub_program, program: program, program_type: 'Tenant-Based')

        [
          ['vacancy', sub_program, 'units_posted'],
          ['vacancy', voucher_sub_program, 'units_posted'],
          ['required_documents', sub_program, 'required_documents_posted'],
        ].each do |section, chosen, marker|
          post sub_program_section_vacancy_submissions_path(section: section, sub_program_id: chosen.id, vacancy_submission_id: draft.id)

          expect(page.at_css("input[type=hidden][name='vacancy_submission[#{marker}]']")['value']).to eq('1'), "#{section} of #{chosen.program_type}"
        end
      end

      it 'keeps a section emptied before a failed submit empty on screen' do
        sub_program.file_tags.create!(name: 'ID Card')
        draft = with_documents(draft_with)

        submit(draft, units_posted: '1', required_documents_posted: '1')

        expect(input_value('[units][0][unit_number]')).to eq('')
        expect(page.css("input[name='vacancy_submission[required_document_names][]']").size).to eq(1)
        expect(checked_documents).to be_empty
        expect([input_value('[units_posted]'), input_value('[required_documents_posted]')]).to eq(['1', '1'])

        post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: draft.id), params: { units_posted: '1' }

        expect(input_value('[units][0][unit_number]')).to eq('')
      end
    end

    describe 'saving the page shown after a failed Submit before any section request' do
      let(:typed) do
        {
          units: { '0' => complete_unit.merge(unit_number: '', date_ready: '2030-01-01') },
          units_posted: '1',
          required_document_names: ['ID Card'],
          required_documents_posted: '1',
        }
      end

      before do
        ['ID Card', 'Pay Stub'].each { |name| sub_program.file_tags.create!(name: name) }
      end

      def stored_entries(draft)
        [draft.units.map { |unit| unit.values_at('uid', 'building_id', 'date_ready') }, draft.required_document_names]
      end

      it 'stores the typed units and documents of a new vacancy' do
        post vacancy_submissions_path, params: form_params('Submit Vacancy', **typed)
        expect(response).to have_http_status(:unprocessable_entity)

        post_rendered_form('Save Draft')

        expect(flash[:notice]).to eq('Draft saved.')
        expect(stored_entries(VacancySubmission.sole)).to eq([[['u1', building.id.to_s, '2030-01-01']], ['ID Card']])
      end

      it 'stores the typed units and documents of an existing draft' do
        draft = draft_with
        draft.update!(draft_data: draft.draft_data.merge('units' => [complete_unit.stringify_keys], 'required_document_names' => ['Pay Stub']))
        submit(draft, **typed)
        expect(response).to have_http_status(:unprocessable_entity)

        post_rendered_form('Save Draft')

        expect(flash[:notice]).to eq('Draft saved.')
        expect(stored_entries(draft.reload)).to eq([[['u1', building.id.to_s, '2030-01-01']], ['ID Card']])
      end

      it 'submits the typed units and documents once the missing unit number is filled in' do
        draft = draft_with
        submit(draft, **typed)
        expect(response).to have_http_status(:unprocessable_entity)

        post_rendered_form('Submit Vacancy', 'vacancy_submission[units][0][unit_number]' => '1A')

        expect(draft.reload.status).to eq('awaiting_approval')
        expect(stored_entries(draft)).to eq([[['u1', building.id.to_s, '2030-01-01']], ['ID Card']])
      end
    end

    describe 'submitting to a sub-program that is no longer open to the author' do
      {
        'closed' => [-> { sub_program.update!(closed: true) }, 'sub_program_id', 'is closed or not available'],
        'no longer assigned to their agency' => [-> { author_permission.destroy! }, 'program_id', 'is not available to you'],
      }.each do |description, (change, field, message)|
        context "when it is #{description}" do
          let!(:draft) { draft_with }

          before { instance_exec(&change) }

          it "refuses Submit with an error on #{field}" do
            before = stored(draft)

            expect { submit(draft, units: { '0' => complete_unit }) }.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

            expect(response).to have_http_status(:unprocessable_entity)
            expect(field_errors(field)).to include(message)
            expect(stored(draft)).to eq(before)
          end

          it 'still opens and saves the draft' do
            get edit_vacancy_submission_path(draft)
            expect(response).to have_http_status(:ok)

            save_draft(draft, units: { '0' => complete_unit }, notes: 'Waiting')

            expect(draft.reload.notes).to eq('Waiting')
          end
        end
      end

      it 'refuses a new vacancy submitted directly to a closed sub-program' do
        sub_program.update!(closed: true)

        expect do
          post vacancy_submissions_path, params: form_params('Submit Vacancy', units: { '0' => complete_unit })
        end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).to include('is closed or not available')
        expect(VacancySubmission.with_deleted.count).to eq(0)
      end

      it 'keeps the closed sub-program selected on New with the typed units under it' do
        sub_program.update!(closed: true)
        create(:sub_program, program: program, program_type: 'Project-Based', building: building)

        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: { '0' => complete_unit.merge(unit_number: '7C') })

        programs = JSON.parse(page.at_css('#vacancy_submission_form')['data-vacancy-submission-form-programs-value'])
        expect(programs.sole['sub_programs'].map { |sp| sp['id'] }).to include(sub_program.id)
        selected = page.css("select[name='vacancy_submission[sub_program_id]'] option[selected]")
        expect(selected.map { |option| option['value'] }).to eq([sub_program.id.to_s])
        expect(page.at_css("input[name='vacancy_submission[units][0][unit_number]']")['value']).to eq('7C')
      end

      it 'does not offer a posted sub-program of a program the author cannot access' do
        hidden = create(:sub_program, name: 'Hidden Sub-Program', program: create(:program), program_type: 'Project-Based', building: building)

        post vacancy_submissions_path, params: form_params('Submit Vacancy', program_id: hidden.program_id, sub_program_id: hidden.id, units: { '0' => complete_unit })

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).not_to include('Hidden Sub-Program')
      end
    end

    it 'puts Save Draft ahead of Submit Vacancy on the new and draft forms' do
      [new_vacancy_submission_path, edit_vacancy_submission_path(draft_with)].each do |path|
        get path

        expect(form_buttons).to eq(['Save Draft', 'Submit Vacancy']), path
      end
    end

    it 'keeps Save Changes as the only button on a returned submission' do
      get edit_vacancy_submission_path(returned_submission)

      expect(form_buttons).to eq(['Save Changes'])
    end

    it 'leaves a returned submission returned when Save Draft is posted' do
      record = returned_submission
      before = stored(record)

      save_draft(record, units_posted: '1')

      expect(stored(record)).to eq(before)
      expect(VacancySubmission.visible_by(reviewer)).to contain_exactly(record)
    end

    it 'saves a returned submission without resubmitting it when Submit Vacancy is posted' do
      record = returned_submission

      expect { submit(record, notes: 'From an old page') }.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

      expect(flash[:notice]).to eq('Submission updated.')
      expect([record.reload.status, record.notes]).to eq(['return_changes_requested', 'From an old page'])
    end

    it 'saves a draft without submitting it when no button name is posted' do
      draft = draft_with

      patch vacancy_submission_path(draft), params: form_params(nil, units: { '0' => complete_unit }, notes: 'No button')

      expect(flash[:notice]).to eq('Draft saved.')
      expect([draft.reload.status, draft.notes]).to eq(['draft', 'No button'])
    end

    it 'queues the submit email outside the submit transaction' do
      draft = draft_with
      connection = VacancySubmission.connection
      depth_before = connection.open_transactions
      depths = []
      record_depth = ->(*) { depths << connection.open_transactions }

      ActiveSupport::Notifications.subscribed(record_depth, 'enqueue.active_job') do
        submit(draft, units: { '0' => complete_unit })
      end

      expect(depths).to eq([depth_before])
    end

    it 'refuses a stale Save Draft of a submission sent to reviewers' do
      record = draft_with
      record.submit!(user: author)
      before = stored(record)

      save_draft(record, notes: 'Stale')

      expect(flash[:alert]).to eq('This submission cannot be edited in its current state.')
      expect(stored(record)).to eq(before)
    end

    it 'shows a draft with blank units, offering Edit and Discard Draft' do
      draft = draft_with
      draft.update!(draft_data: draft.draft_data.merge('units' => [{ 'uid' => 'u1', 'unit_number' => '', 'bedrooms' => '', 'building_id' => '' }]))

      get vacancy_submission_path(draft)

      expect(response).to have_http_status(:ok)
      expect(page.at_css("a[href='#{edit_vacancy_submission_path(draft)}']").text.strip).to eq('Edit')
      expect(page.at_css('#discard-modal .modal-body').text.squish).to eq('This draft has not been submitted. Discarding it removes everything entered in it. This can\'t be undone here.')
      expect(delete_form(draft).at_css('input[name=deletion_state]')['value']).to eq('draft')
      expect(page.text).to include('Started')
      expect(page.text).not_to include('Submitted')
      expect(page.css('#delete-modal, #archive-modal, #return-modal')).to be_empty
    end

    it 'dates a draft as started and a submission as submitted in the list' do
      draft = draft_with(created_at: Time.zone.local(2026, 1, 5, 12))
      submitted = create(:vacancy_submission, user: author, the_program: program, the_sub_program: sub_program, created_at: Time.zone.local(2026, 1, 6, 12), submitted_at: Time.zone.local(2026, 2, 7, 12))

      get vacancy_submissions_path, params: { status: 'all' }

      dates = [draft, submitted].map do |record|
        row = page.at_css("tbody a[href='#{vacancy_submission_path(record)}']").ancestors('tr').first
        [row.at_css('.badge').text, row.at_css('td em').text.squish]
      end
      expect(dates).to eq([['Draft', 'Started: Jan 5, 2026'], ['Awaiting Approval', 'Submitted: Feb 7, 2026']])
    end

    it 'shows the submitted date, not the created date, on the page of a submission' do
      submitted = create(:vacancy_submission, user: author, the_program: program, the_sub_program: sub_program, created_at: Time.zone.local(2026, 1, 6, 12), submitted_at: Time.zone.local(2026, 2, 7, 12))

      get vacancy_submission_path(submitted)

      label = page.at_css('dt.vs-field-label')
      expect([label.text, label.next_element.text.squish]).to eq(['Submitted', 'Feb 7, 2026 12:00 PM'])
    end

    it 'discards a draft without the review permission' do
      draft = draft_with

      expect do
        delete vacancy_submission_path(draft), params: { deletion_state: 'draft' }
      end.not_to have_enqueued_job

      expect(response).to redirect_to(vacancy_submissions_path)
      expect(flash[:notice]).to eq('Draft discarded.')
      expect(VacancySubmission.with_deleted.find(draft.id)).to be_deleted
    end

    ['draft', 'not_approved'].each do |state|
      it "deletes nothing when #{state} is posted after the draft was submitted" do
        record = draft_with
        record.submit!(user: author)
        before = stored(record)

        delete vacancy_submission_path(record), params: { deletion_state: state }

        expect(flash[:alert]).to be_present
        expect(stored(record)).to eq(before)
      end
    end

    it 'records the author as discarding the draft' do
      draft = draft_with
      PaperTrail.enabled = true

      delete vacancy_submission_path(draft), params: { deletion_state: 'draft' }

      expect(draft.versions.reload.map { |version| [version.event, version.whodunnit] }).to eq([['destroy', author.id.to_s]])
    ensure
      PaperTrail.enabled = false
    end
  end

  context 'when the author is also a reviewer' do
    let(:author) { user_with(can_add_vacancies: true, can_review_vacancies: true, can_view_opportunities: true, can_view_assigned_programs: true) }
    let!(:draft) { draft_with }

    before { sign_in author }

    it 'shows no Manage Submission card or delete dialog on their draft' do
      get vacancy_submission_path(draft)

      expect(page.text).not_to include('Manage Submission')
      expect(page.at_css('#delete-modal')).to be_nil
      expect(page.at_css('#discard-modal')).to be_present
    end

    it 'deletes nothing with a stale Discard after submitting' do
      draft.submit!(user: author)
      before = stored(draft)

      delete vacancy_submission_path(draft), params: { deletion_state: 'draft' }

      expect(flash[:alert]).to eq('This submission cannot be discarded in its current state.')
      expect(stored(draft)).to eq(before)
    end

    it 'deletes nothing when their draft is posted as a submitted submission' do
      before = stored(draft)

      delete vacancy_submission_path(draft), params: { deletion_state: 'not_approved' }

      expect(flash[:alert]).to eq('This submission cannot be deleted in its current state.')
      expect(stored(draft)).to eq(before)
    end
  end

  context 'when the submitter cannot add vacancies' do
    let(:author) { user_with(can_view_opportunities: true, can_view_assigned_programs: true) }

    before { sign_in author }

    it 'offers only Submit Vacancy' do
      get new_vacancy_submission_path

      expect(form_buttons).to eq(['Submit Vacancy'])
    end

    it 'stores nothing for a posted Save Draft' do
      post vacancy_submissions_path, params: form_params('Save Draft', units: { '0' => complete_unit })

      expect(response).to redirect_to(root_path)
      expect(VacancySubmission.with_deleted.count).to eq(0)
    end

    it 'still submits' do
      expect do
        post vacancy_submissions_path, params: form_params('Submit Vacancy', units: { '0' => complete_unit })
      end.to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review).once

      expect(VacancySubmission.sole.status).to eq('awaiting_approval')
    end

    it 'cannot discard a draft they made while they could' do
      draft = draft_with

      delete vacancy_submission_path(draft), params: { deletion_state: 'draft' }

      expect(response).to redirect_to(root_path)
      expect(VacancySubmission.find(draft.id)).to be_draft
    end
  end

  context 'when the author can review but no longer add vacancies' do
    let(:author) { user_with(can_review_vacancies: true, can_view_opportunities: true, can_view_assigned_programs: true) }
    let!(:draft) { draft_with }

    before { sign_in author }

    it 'refuses to discard their draft and offers no Discard Draft' do
      delete vacancy_submission_path(draft), params: { deletion_state: 'draft' }

      expect(response).to redirect_to(root_path)
      expect(VacancySubmission.find(draft.id)).to be_draft

      get vacancy_submission_path(draft)

      expect(page.at_css('#discard-modal')).to be_nil
      expect(page.at_css('#delete-modal')).to be_nil
    end
  end

  describe 'someone else\'s draft' do
    let!(:draft) { draft_with }
    let(:everything) { { can_review_vacancies: true, can_add_vacancies: true, can_view_opportunities: true } }
    let(:viewers) do
      {
        'a program-wide user' => user_with(**everything, can_view_programs: true),
        'a reviewer at the author\'s agency' => user_with(**everything).tap { |u| u.update!(agency: author.agency) },
      }
    end

    {
      'page' => ->(record) { get vacancy_submission_path(record) },
      'edit' => ->(record) { get edit_vacancy_submission_path(record) },
      'update' => ->(record) { patch vacancy_submission_path(record), params: form_params('Save Draft', notes: 'Theirs') },
      'discard' => ->(record) { delete vacancy_submission_path(record), params: { deletion_state: 'draft' } },
      'delete' => ->(record) { delete vacancy_submission_path(record), params: { deletion_state: 'not_approved' } },
      'approve' => ->(record) { post approve_vacancy_submission_path(record) },
      'return' => ->(record) { post return_submission_vacancy_submission_path(record), params: { body: 'Fix it' } },
      'resubmit' => ->(record) { post resubmit_vacancy_submission_path(record) },
      'archive' => ->(record) { post archive_vacancy_submission_path(record) },
      'restore' => ->(record) { post restore_vacancy_submission_path(record) },
      'sub_program_section' => ->(record) { post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: record.sub_program_id, vacancy_submission_id: record.id) },
    }.each do |action, request|
      it "returns a 404 for its #{action}" do
        before = stored(draft)

        viewers.each do |description, viewer|
          sign_in viewer
          expect { instance_exec(draft, &request) }.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

          expect(response).to have_http_status(:not_found), description
        end
        expect(stored(draft)).to eq(before)
      end
    end

    it 'is not listed, and its program is not offered as a filter' do
      viewers.each do |description, viewer|
        sign_in viewer
        get vacancy_submissions_path, params: { status: 'all' }

        expect(page.css('tbody a')).to be_empty, description
        expect(page.css('select#program_id option').map(&:text)).to eq(['All Programs']), description
      end
    end
  end
end
