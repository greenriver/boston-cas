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

    it "allows today's date in the app's time zone as the ready date when it is already tomorrow in UTC" do
      draft = draft_with

      # 9 p.m. on January 15 in America/New_York.
      travel_to(Time.utc(2026, 1, 16, 2)) { get edit_vacancy_submission_path(draft) }

      expect(page.at_css("input[name='vacancy_submission[units][0][date_ready]']")['min']).to eq('2026-01-15')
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

    it 'stores only form fields' do
      posted_unit = complete_unit.merge(unit_id: '999')

      post vacancy_submissions_path, params: form_params('Save Draft', status: 'active', user_id: create(:user).id, units: { '0' => posted_unit }, units_posted: '1', required_documents_posted: '1')

      draft = VacancySubmission.sole
      expect([draft.status, draft.user]).to eq(['draft', author])
      expect(draft.draft_data.keys).to contain_exactly('program_id', 'sub_program_id', 'route', 'is_voucher', 'units', 'required_document_names', 'notes')
      expect(draft.units.sole.values_at('unit_number', 'unit_id')).to eq(['1A', nil])
    end

    describe 'a save with no program' do
      def section_field_names
        page.css("[name^='vacancy_submission[units'], [name^='vacancy_submission[required_document']").map { |field| field['name'] }
      end

      ['Save Draft', 'Submit Vacancy'].each do |commit|
        it "keeps only the typed notes when #{commit} is posted to New" do
          post vacancy_submissions_path, params: form_params(commit, program_id: '', sub_program_id: '', notes: 'Keep me', units: { '0' => complete_unit }, units_posted: '1', required_document_names: ['ID Card'], required_documents_posted: '1')

          expect(response).to have_http_status(:unprocessable_entity)
          expect(VacancySubmission.with_deleted.count).to eq(0)
          expect(typed_notes).to eq('Keep me')
          expect(section_field_names).to be_empty
        end
      end

      it 'keeps only the typed notes and shows the stored units and documents on Edit' do
        ['ID Card', 'Pay Stub'].each { |name| sub_program.file_tags.create!(name: name) }
        draft = draft_with
        draft.update!(draft_data: draft.draft_data.merge('required_document_names' => ['Pay Stub']))
        before = stored(draft)

        save_draft(draft, program_id: '', sub_program_id: '', notes: 'Keep me', units: { '0' => complete_unit.merge(unit_number: '7C') }, units_posted: '1', required_document_names: ['ID Card'], required_documents_posted: '1')

        expect(response).to have_http_status(:unprocessable_entity)
        expect(stored(draft)).to eq(before)
        expect(typed_notes).to eq('Keep me')
        expect(input_value('[units][0][unit_number]')).to eq('1A')
        expect(checked_documents).to eq(['Pay Stub'])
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

      describe 'when the sub-program changes' do
        let!(:other) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
        let(:message) { 'was changed before its units and documents loaded' }

        {
          'Save Draft without the units' => ['Save Draft', { required_documents_posted: '1' }],
          'Save Draft without the documents' => ['Save Draft', { units_posted: '1' }],
          'Submit Vacancy without either' => ['Submit Vacancy', {}],
        }.each do |description, (commit, markers)|
          it "refuses #{description} and keeps the stored entries" do
            draft = with_documents(draft_with)
            before = stored(draft)

            expect do
              patch vacancy_submission_path(draft), params: form_params(commit, sub_program_id: other.id, notes: 'Keep me', **markers)
            end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

            expect(response).to have_http_status(:unprocessable_entity)
            expect(stored(draft)).to eq(before)
            expect(field_errors('sub_program_id')).to include(message)
            expect(typed_notes).to eq('Keep me')
            expect(input_value('[units][0][unit_number]')).to eq('1A')
          end
        end

        it 'refuses a returned submission and adds no note' do
          record = returned_submission
          before = stored(record)

          save_draft(record, sub_program_id: other.id)

          expect(response).to have_http_status(:unprocessable_entity)
          expect(field_errors('sub_program_id')).to include(message)
          expect(stored(record)).to eq(before)
          expect(record.vacancy_submission_notes).to be_empty
        end

        it 'saves once both sections are posted' do
          draft = with_documents(draft_with)

          save_draft(draft, sub_program_id: other.id, units_posted: '1', units: { '0' => complete_unit.merge(unit_number: '2B') }, required_documents_posted: '1')

          expect(response).to redirect_to(vacancy_submission_path(draft))
          draft.reload
          expect([draft.sub_program_id, draft.units.pluck('unit_number'), draft.required_document_names]).to eq([other.id, ['2B'], []])
        end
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

      context 'when the author can assign requirements' do
        let(:rule) { create(:bedroom_exact) }
        # The blank variable makes Submit refuse the vacancy.
        let(:typed_requirements) do
          {
            '0' => { rule_id: rule.id.to_s, positive: 'false', variable: '2' },
            '1' => { rule_id: rule.id.to_s, positive: 'true', variable: '' },
          }
        end
        let(:stored_requirements) { typed_requirements.values.map(&:stringify_keys) }

        before { author.roles << create(:role, can_assign_requirements: true) }

        def repost_refused(unit, chosen: sub_program)
          post vacancy_submissions_path, params: form_params('Submit Vacancy', sub_program_id: chosen.id, units_posted: '1', units: { '0' => unit })
          expect(response).to have_http_status(:unprocessable_entity)

          post_rendered_form('Save Draft')

          expect(flash[:notice]).to eq('Draft saved.')
        end

        it 'stores every field typed for a unit' do
          checkbox = create(:housing_attribute_definition, :applies_everywhere)
          list = create(:housing_attribute_definition, :applies_everywhere, :with_values)
          text = create(:housing_attribute_definition, :applies_everywhere, :free_text)
          chosen_value = list.definition_values.find_by!(value: 'Two')
          details = complete_unit.merge(
            date_ready: '2030-01-01',
            age_limit: '55+',
            bedrooms: 'Two bedrooms',
            notes: "Third floor.\nNo pets.",
            accessibility: ['Wheelchair accessible unit', 'Ground floor unit'],
          )

          repost_refused(
            details.merge(
              housing_attribute_definition_ids: [checkbox.id],
              housing_attribute_value_ids: [chosen_value.id],
              housing_attribute_texts: { text.id.to_s => '$900' },
              media_links: {
                '0' => { url: 'https://example.com/kitchen.jpg', label: 'Kitchen' },
                '1' => { url: 'https://example.com/hall.jpg', label: 'Hall' },
              },
              requirements_attributes: typed_requirements,
            ),
          )

          unit = VacancySubmission.sole.units.sole
          expect(unit.merge('notes' => unit['notes'].gsub("\r\n", "\n"))).to eq(
            details.stringify_keys.merge(
              'housing_attributes' => [
                { 'definition_id' => checkbox.id, 'definition_value_id' => nil },
                { 'definition_id' => list.id, 'definition_value_id' => chosen_value.id },
                { 'definition_id' => text.id, 'definition_value_id' => nil, 'text_value' => '$900' },
              ],
              'media_links' => [
                { 'url' => 'https://example.com/kitchen.jpg', 'label' => 'Kitchen' },
                { 'url' => 'https://example.com/hall.jpg', 'label' => 'Hall' },
              ],
              'requirements' => stored_requirements,
            ),
          )
        end

        it 'stores every field typed for a voucher' do
          tenant_based = create(:sub_program, program: program, program_type: 'Tenant-Based')

          repost_refused({ uid: 'v1', name: 'Voucher 1', requirements_attributes: typed_requirements }, chosen: tenant_based)

          stored_voucher = VacancySubmission.sole.units.sole.slice('uid', 'name', 'requirements')
          expect(stored_voucher).to eq('uid' => 'v1', 'name' => 'Voucher 1', 'requirements' => stored_requirements)
        end
      end
    end

    describe 'saving an edit page opened before another save' do
      let(:changed) { 'This submission was changed after you opened it. Nothing was saved. Review it and try again.' }

      def save_elsewhere(record)
        newer = VacancySubmission.find(record.id)
        newer.update!(draft_data: newer.draft_data.merge('units' => [complete_unit.merge(unit_number: '9Z').stringify_keys], 'notes' => 'Newer'))
      end

      {
        'Save Draft' => -> { draft_with },
        'Submit Vacancy' => -> { draft_with },
        'Save Changes' => -> { returned_submission },
      }.each do |button, build|
        it "refuses #{button}, keeping the newer save and queuing no mail" do
          record = instance_exec(&build)
          get edit_vacancy_submission_path(record)
          save_elsewhere(record)
          before = stored(record)

          expect do
            post_rendered_form(button, 'vacancy_submission[units][0][unit_number]' => '1B')
          end.not_to have_enqueued_mail(VacancySubmissionsMailer, :submitted_for_review)

          expect(response).to redirect_to(edit_vacancy_submission_path(record))
          expect(flash[:alert]).to eq(changed)
          expect(stored(record)).to eq(before)
          expect(record.vacancy_submission_notes).to be_empty
        end
      end

      it 'still refuses after the page is shown again with a form error' do
        record = returned_submission
        get edit_vacancy_submission_path(record)
        save_elsewhere(record)
        before = stored(record)

        post_rendered_form('Save Changes', 'vacancy_submission[program_id]' => '')
        expect(response).to have_http_status(:unprocessable_entity)
        post_rendered_form('Save Changes')

        expect(flash[:alert]).to eq(changed)
        expect(stored(record)).to eq(before)
      end

      it 'saves twice in a row when each page shows the latest save' do
        record = returned_submission

        ['1B', '1C'].each do |unit_number|
          get edit_vacancy_submission_path(record)
          post_rendered_form('Save Changes', 'vacancy_submission[units][0][unit_number]' => unit_number)

          expect(flash[:notice]).to eq('Submission updated.')
          expect(record.reload.units.sole['unit_number']).to eq(unit_number)
        end
      end
    end

    it 'resubmits a unit as a voucher once it is edited after its sub-program became Tenant-Based' do
      record = returned_submission
      sub_program.update!(program_type: 'Tenant-Based', building: nil)

      post resubmit_vacancy_submission_path(record)
      expect(flash[:alert]).to eq('Could not resubmit: Sub program changed type after this vacancy was last saved. The vacancy must be edited before it can be approved.')

      get edit_vacancy_submission_path(record)
      post_rendered_form('Save Changes')
      post resubmit_vacancy_submission_path(record)

      expect(record.reload).to have_attributes(status: 'awaiting_approval', is_voucher: true)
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

  describe 'a program and sub-program that do not go together' do
    let(:second_program) { create(:program, name: 'Harbor Housing') }
    let(:second_sub_program) { create(:sub_program, program: second_program, program_type: 'Project-Based', building: building) }
    let!(:second_permission) { assign_program(author, to: second_program) }
    let(:mismatched) { { sub_program_id: second_sub_program.id, units: { '0' => complete_unit } } }

    before { sign_in author }

    it "refuses Save Draft on New of another program's sub-program" do
      post vacancy_submissions_path, params: form_params('Save Draft', **mismatched)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(field_errors('sub_program_id')).to include("can't be blank")
      expect(VacancySubmission.with_deleted.count).to eq(0)
    end

    it "refuses a returned submission moved to another program's sub-program" do
      returned = returned_submission
      before = stored(returned)

      patch vacancy_submission_path(returned), params: form_params('Save Draft', **mismatched)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(field_errors('sub_program_id')).to include("can't be blank")
      expect(stored(returned)).to eq(before)
    end

    it 'shows both errors on New when a sub-program is posted with no program' do
      post vacancy_submissions_path, params: form_params('Save Draft', program_id: '')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(field_errors('program_id')).to include("can't be blank")
      expect(field_errors('sub_program_id')).to include("can't be blank")
      expect(VacancySubmission.with_deleted.count).to eq(0)
    end

    it 'shows both errors on Edit when a sub-program is posted with no program' do
      returned = returned_submission
      before = stored(returned)

      patch vacancy_submission_path(returned), params: form_params('Save Draft', program_id: '')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(field_errors('program_id')).to include("can't be blank")
      expect(field_errors('sub_program_id')).to include("can't be blank")
      expect(stored(returned)).to eq(before)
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

  {
    'a submitter' => { can_view_opportunities: true, can_view_assigned_programs: true },
    'a reviewer' => { can_view_opportunities: true, can_view_assigned_programs: true, can_review_vacancies: true },
  }.each do |description, permissions|
    context "when the author is #{description} who cannot add vacancies" do
      let(:author) { user_with(**permissions) }

      before { sign_in author }

      {
        'open the edit page of' => ->(record) { get edit_vacancy_submission_path(record) },
        'save' => ->(record) { save_draft(record, units: { '0' => complete_unit }, notes: 'Changed') },
        'submit' => ->(record) { submit(record, units: { '0' => complete_unit }, notes: 'Changed') },
      }.each do |action, request|
        it "refuses to #{action} their draft or returned submission" do
          [draft_with, returned_submission].each do |record|
            before = stored(record)

            expect { instance_exec(record, &request) }.not_to have_enqueued_job

            expect(response).to redirect_to(root_path), record.status
            expect(stored(record)).to eq(before)
          end
        end
      end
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
