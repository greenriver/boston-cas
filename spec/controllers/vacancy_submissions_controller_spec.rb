###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissionsController, type: :controller do
  let(:user)       { create(:user) }
  let(:admin_role) { create(:admin_role) }
  let(:unit_details) { { 'date_ready' => Date.current.iso8601, 'age_limit' => 'N/A', 'bedrooms' => 'One bedroom' } }

  before do
    authenticate(user)
    user.roles << admin_role
  end

  describe 'GET #index' do
    let!(:submission) { create(:vacancy_submission) }

    it 'renders the index template' do
      get :index
      expect(response).to render_template(:index)
    end

    it 'assigns @vacancy_submissions' do
      get :index
      expect(assigns(:vacancy_submissions)).to include(submission)
    end

    it 'filters by status=active' do
      active = create(:vacancy_submission, :active)
      get :index, params: { status: 'active' }
      expect(assigns(:vacancy_submissions)).to contain_exactly(active)
    end

    it 'returns 200' do
      get :index
      expect(response).to have_http_status(:ok)
    end

    context 'rendering the program filter' do
      render_views

      it 'renders a select2 dropdown of programs and an Update Filter button, not a text search box' do
        create(:vacancy_submission, the_program: create(:program, name: 'Sunset Housing'))
        get :index

        expect(response.body).to include('select2')
        expect(response.body).to include('Sunset Housing')
        expect(response.body).to include('Update Filter')
        expect(response.body).not_to include('name="q"')
      end

      it 'excludes programs that have no vacancy submissions' do
        create(:vacancy_submission, the_program: create(:program, name: 'Sunset Housing'))
        create(:program, name: 'Never Submitted')

        get :index

        expect(response.body).to include('Sunset Housing')
        expect(response.body).not_to include('Never Submitted')
      end
    end

    context 'rendering the locations' do
      render_views

      it 'shows the building of every unit, loading the buildings in one query' do
        sites = ['Elm Apartments', 'Oak House', 'Pine Court'].map { |name| create(:building, name: name) }
        units = sites.map.with_index { |site, index| { 'building_id' => site.id.to_s, 'unit_number' => "#{index}A" } }
        [units.first(2), units.last(1)].each do |held|
          record = create(:vacancy_submission)
          record.update_column(:draft_data, record.draft_data.merge('is_voucher' => false, 'units' => held))
        end

        building_selects = 0
        counter = ->(*, payload) { building_selects += 1 if payload[:sql].match?(/FROM "buildings"/) }
        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :index }

        expect(response.body).to include('Elm Apartments, Unit 0A', 'Oak House, Unit 1A', 'Pine Court, Unit 2A')
        expect(building_selects).to eq(1)
      end
    end
  end

  describe 'GET #new' do
    it 'renders the new template' do
      get :new
      expect(response).to render_template(:new)
    end

    it 'assigns a new VacancySubmission' do
      get :new
      expect(assigns(:vacancy_submission)).to be_a_new(VacancySubmission)
    end

    it 'offers only programs with an open sub-program' do
      open_sub_program = create(:sub_program, program: create(:program))
      create(:sub_program, program: create(:program), closed: true)

      get :new

      expect(assigns(:programs)).to eq([open_sub_program.program])
      expect(assigns(:programs_data).pluck(:id)).to eq([open_sub_program.program_id])
    end
  end

  describe 'POST #create' do
    let(:program)     { create(:program) }
    let(:building)    { create(:building) }
    let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }

    let(:valid_params) do
      {
        vacancy_submission: {
          program_id: program.id,
          sub_program_id: sub_program.id,
          units: {
            '0' => {
              **unit_details,
              building_id: building.id,
              unit_number: '1A',
            },
          },
        },
      }
    end

    it 'creates a new VacancySubmission' do
      expect do
        post :create, params: valid_params
      end.to change(VacancySubmission, :count).by(1)
    end

    it 'sets status to awaiting_approval' do
      post :create, params: valid_params
      expect(VacancySubmission.last.status).to eq('awaiting_approval')
    end

    it 'derives is_voucher as false for Project-Based sub-program' do
      post :create, params: valid_params
      expect(VacancySubmission.last.draft_data['is_voucher']).to be false
    end

    it 'sets user_id to current user' do
      post :create, params: valid_params
      expect(VacancySubmission.last.user).to eq(user)
    end

    it 'redirects to index on success' do
      post :create, params: valid_params
      expect(response).to redirect_to(vacancy_submissions_path)
    end

    it 'notifies reviewers that a submission is awaiting review' do
      notifier = instance_double(VacancySubmissions::Notifier)
      allow(VacancySubmissions::Notifier).to receive(:new).and_return(notifier)
      expect(notifier).to receive(:notify_submitted!)

      post :create, params: valid_params
    end

    it 'does not notify when the submission is invalid' do
      expect(VacancySubmissions::Notifier).not_to receive(:new)

      post :create, params: { vacancy_submission: { program_id: program.id } }
    end

    context 'with housing attributes' do
      let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
      let(:utilities) { create(:housing_attribute_definition, :applies_everywhere, :with_values, :allow_multiple, name: 'Utilities') }

      def post_unit(extra)
        unit = valid_params[:vacancy_submission][:units]['0'].merge(extra)
        post :create, params: { vacancy_submission: valid_params[:vacancy_submission].merge(units: { '0' => unit }) }
        VacancySubmission.last.units.first
      end

      it 'stores posted definition and value ids as housing_attributes pairs' do
        one, two = utilities.definition_values.order(:sort_order)
        stored = post_unit(housing_attribute_definition_ids: [laundry.id.to_s], housing_attribute_value_ids: [one.id.to_s, two.id.to_s])

        expect(stored['housing_attributes']).to contain_exactly(
          { 'definition_id' => laundry.id, 'definition_value_id' => nil },
          { 'definition_id' => utilities.id, 'definition_value_id' => one.id },
          { 'definition_id' => utilities.id, 'definition_value_id' => two.id },
        )
      end

      it 'stores posted text as a text pair and leaves blank text out' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        deposit = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Deposit')
        stored = post_unit(housing_attribute_texts: { rent.id.to_s => '$1,200', deposit.id.to_s => '' })

        expect(stored['housing_attributes']).to eq([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }])
      end

      it 'ignores a hash posted as text' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        stored = post_unit(housing_attribute_texts: { rent.id.to_s => { 'a' => 'b' } })

        expect(response).not_to be_server_error
        expect(stored['housing_attributes']).to eq([])
      end

      it 'stores no pairs when none are posted' do
        expect(post_unit({})['housing_attributes']).to eq([])
      end

      it 'drops a pair whose definition no longer exists' do
        gone = create(:housing_attribute_definition, :applies_everywhere, name: 'Gone')
        gone.destroy!
        stored = post_unit(housing_attribute_definition_ids: [gone.id.to_s, laundry.id.to_s])

        expect(stored['housing_attributes']).to eq([{ 'definition_id' => laundry.id, 'definition_value_id' => nil }])
      end

      it 'rejects a newly posted retired definition' do
        laundry.update!(active: false)

        unit = valid_params[:vacancy_submission][:units]['0'].merge(housing_attribute_definition_ids: [laundry.id.to_s])
        params = { vacancy_submission: valid_params[:vacancy_submission].merge(units: { '0' => unit }) }

        expect { post :create, params: params }.not_to change(VacancySubmission, :count)
        expect(response).to have_http_status(:unprocessable_entity)
      end

      it 'ignores the legacy keys and a raw housing_attributes hash' do
        stored = post_unit(
          shared_spaces: ['Kitchen'], amenities: ['Dishwasher'], attributes: { '0' => { name: 'Heat', value: 'Gas' } },
          legacy_housing_attributes: { '0' => { name: 'Heat' } },
          housing_attributes: { '0' => { definition_id: laundry.id } }
        )

        expect(stored.keys).not_to include('shared_spaces', 'amenities', 'attributes', 'legacy_housing_attributes')
        expect(stored['housing_attributes']).to eq([])
      end
    end

    context 'with a Tenant-Based sub-program (voucher)' do
      let(:voucher_sp) { create(:sub_program, program: program, program_type: 'Tenant-Based') }

      it 'sets is_voucher to true and does not require address' do
        post :create, params: {
          vacancy_submission: {
            program_id: program.id,
            sub_program_id: voucher_sp.id,
            units: { '0' => { name: 'Voucher #1' } },
          },
        }
        expect(VacancySubmission.last.draft_data['is_voucher']).to be true
      end

      it 'stores no housing attributes on a voucher unit' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        post :create, params: {
          vacancy_submission: {
            program_id: program.id,
            sub_program_id: voucher_sp.id,
            units: {
              '0' => {
                name: 'Voucher #1',
                housing_attribute_definition_ids: [rent.id.to_s],
                housing_attribute_texts: { rent.id.to_s => 'x' * 255 },
              },
            },
          },
        }

        expect(VacancySubmission.count).to eq(1)
        expect(VacancySubmission.last.draft_data['units'].first).not_to have_key('housing_attributes')
        expect(VacancySubmission.holding_housing_attribute_definition(rent.id)).to be_empty
      end
    end

    context 'with missing required fields' do
      it 'does not create a submission and re-renders new' do
        expect do
          post :create, params: { vacancy_submission: { program_id: program.id } }
        end.not_to change(VacancySubmission, :count)
        expect(response).to render_template(:new)
      end
    end

    context 'with a variable-requiring rule but a blank variable' do
      let!(:variable_rule) { create(:bedroom_exact) }

      it 'does not create a submission and re-renders new' do
        expect do
          post :create, params: {
            vacancy_submission: {
              program_id: program.id,
              sub_program_id: sub_program.id,
              units: {
                '0' => {
                  **unit_details,
                  building_id: building.id,
                  unit_number: '1A',
                  requirements_attributes: {
                    '0' => { rule_id: variable_rule.id.to_s, positive: 'true', variable: '' },
                  },
                },
              },
            },
          }
        end.not_to change(VacancySubmission, :count)
        expect(response).to render_template(:new)
      end
    end

    context 'with unit requirements' do
      let(:rule) { create(:bedroom_exact) }
      let(:params_with_requirement) do
        valid_params.deep_merge(
          vacancy_submission: {
            units: {
              '0' => {
                requirements_attributes: {
                  '0' => { rule_id: rule.id.to_s, positive: 'true', variable: '2' },
                },
              },
            },
          },
        )
      end

      it 'stores the requirements when the user can assign requirements' do
        post :create, params: params_with_requirement

        expect(VacancySubmission.last.draft_data['units'].first['requirements']).to eq(
          [{ 'rule_id' => rule.id.to_s, 'positive' => 'true', 'variable' => '2' }],
        )
      end

      it 'saves the unit without its requirements when the user cannot assign requirements' do
        user.roles = [create(:admin_role, can_assign_requirements: false)]

        post :create, params: params_with_requirement

        unit = VacancySubmission.last.draft_data['units'].first
        expect(unit['unit_number']).to eq('1A')
        expect(unit['requirements']).to eq([])
      end
    end
  end

  describe 'POST #sub_program_section (vacancy section)' do
    render_views

    let(:program)  { create(:program) }
    let(:building) { create(:building, name: 'Maple Court', address: '10 Maple St', city: 'Boston', state: 'MA', zip_code: '02118') }

    def get_vacancy_section(sub_program)
      post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }
    end

    it 'renders a building select2 dropdown listing existing buildings by name and street' do
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
      get_vacancy_section(sub_program)
      expect(response.body).to include('vacancy_submission[units][0][building_id]')
      expect(response.body).to include('select2')
      expect(response.body).to include('Maple Court (10 Maple St)')
    end

    it 'pre-selects the sub-program building by default' do
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
      get_vacancy_section(sub_program)
      expect(response.body).to match(/value="#{building.id}"[^>]*selected|selected[^>]*value="#{building.id}"/)
    end

    it 'ties the more than four bedrooms option to the unit notes' do
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
      get_vacancy_section(sub_program)
      card = Nokogiri::HTML(response.body).at_css('[data-unit-entry]')
      bedrooms = card.at_css('select[name="vacancy_submission[units][0][bedrooms]"]')
      notes = card.at_css('textarea[name="vacancy_submission[units][0][notes]"]')

      expect(card['data-controller'].split).to include('vacancy-unit-notes')
      expect(bedrooms.css('option').map { |option| option['value'] }).to include(card['data-vacancy-unit-notes-required-for-value'])
      expect(bedrooms['data-vacancy-unit-notes-target']).to eq('bedrooms')
      expect(card.at_css("##{bedrooms['aria-describedby']}").text.strip).to eq('If you choose "Other/More than four", you must describe the unit in Unit Notes.')
      expect(notes['data-vacancy-unit-notes-target']).to eq('notes')
      expect(card.at_css("label[for='#{notes['id']}'] abbr[hidden]")['data-vacancy-unit-notes-target']).to eq('marker')
    end

    it 'labels bedroom options and the notes hint with their translations and posts the stored values' do
      Translation.create!(key: 'SRO', text: 'Single room')
      Translation.create!(key: 'Other/More than four', text: 'Five or more')
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
      get_vacancy_section(sub_program)
      bedrooms = Nokogiri::HTML(response.body).at_css('select[name="vacancy_submission[units][0][bedrooms]"]')

      expect(bedrooms.css('option').map { |option| [option['value'], option.text] }).to include(['SRO', 'Single room'], ['Other/More than four', 'Five or more'], ['Studio', 'Studio'])
      expect(Nokogiri::HTML(response.body).at_css("##{bedrooms['aria-describedby']}").text.strip).to eq('If you choose "Five or more", you must describe the unit in Unit Notes.')
    end

    it 'shows the confidential warning when the sub-program is confidential' do
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building, confidential: true)
      get_vacancy_section(sub_program)
      expect(response.body).to include('This program is confidential, do not enter a real address as the unit number')
    end

    it 'omits the confidential warning when neither the program nor the sub-program is confidential' do
      sub_program = create(:sub_program, program: program, program_type: 'Project-Based', building: building, confidential: false)
      get_vacancy_section(sub_program)
      expect(response.body).not_to include('This program is confidential')
    end

    it 'shows the confidential warning when the program is confidential, even if the sub-program is not' do
      confidential_program = create(:program, confidential: true)
      sub_program = create(:sub_program, program: confidential_program, program_type: 'Project-Based', building: building, confidential: false)
      get_vacancy_section(sub_program)
      expect(response.body).to include('This program is confidential, do not enter a real address as the unit number')
    end

    context 'housing attributes' do
      let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
      let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
      let(:project_only) { create(:housing_attribute_definition, :applies_everywhere, name: 'Project Only') }
      let!(:utilities) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Utilities') }
      let(:submission) { create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program) }
      let(:page) { Nokogiri::HTML(response.body) }

      def checkbox(definition)
        page.at_css("input[type=checkbox][name='vacancy_submission[units][0][housing_attribute_definition_ids][]'][value='#{definition.id}']")
      end

      def stored_pairs(pairs)
        submission.units = [submission.units.first.merge('uid' => 'u1', 'housing_attributes' => pairs)]
        submission.save!
      end

      def get_stored_section(**extra)
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: submission.id, **extra }
      end

      context 'with permission to view opportunities and programs but not to add or review vacancies' do
        before do
          user.roles = [create(:role, name: 'opportunity viewer', can_view_opportunities: true, can_view_programs: true)]
        end

        it 'refuses the section for a stored draft and still serves it without one' do
          stored_pairs([{ 'definition_id' => laundry.id }])
          expect(VacancySubmission.visible_by(user)).to include(submission)

          get_stored_section
          expect(response).to redirect_to(root_path)

          post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }
          expect(response).to have_http_status(:ok)
          expect(checkbox(laundry)['checked']).to be_nil
        end
      end

      it 'offers an applicable attribute and omits a retired one and one restricted to another type' do
        create(:housing_attribute_definition, :applies_everywhere, :inactive, name: 'Retired Thing')
        project_only.sync_applicabilities!('program_type' => ['Tenant-Based'])
        laundry
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        expect(checkbox(laundry)).to be_present
        expect(response.body).to include('Laundry')
        expect(response.body).not_to include('Retired Thing')
        expect(response.body).not_to include('Project Only')
      end

      it 'omits an attribute with nothing chosen under Applicability' do
        create(:housing_attribute_definition, name: 'Unchosen')
        laundry
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        expect(checkbox(laundry)).to be_present
        expect(response.body).not_to include('Unchosen')
      end

      it 'offers a single-value list as a single select starting on an empty choice' do
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        select = page.at_css("select[name='vacancy_submission[units][0][housing_attribute_value_ids][]']")
        expect(select['multiple']).to be_nil
        expect(select.css('option').map { |option| [option['value'], option.text] }.first).to eq(['', 'Please choose'])
        expect(select.css('option').map(&:text)).to eq(['Please choose', 'One', 'Two'])
      end

      it 'offers a list that allows multiple values as a multiple select of its values' do
        utilities.update!(allow_multiple: true)
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        select = page.at_css("select[multiple][name='vacancy_submission[units][0][housing_attribute_value_ids][]']")
        expect(select.css('option').map(&:text)).to eq(['One', 'Two'])
      end

      it 'renders a capped text box per free-text attribute, filled from stored text' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        stored_pairs([{ 'definition_id' => rent.id, 'text_value' => '$1,200' }])
        get_stored_section

        input = page.at_css("input[name='vacancy_submission[units][0][housing_attribute_texts][#{rent.id}]']")
        expect([input['value'], input['maxlength']]).to eq(['$1,200', '255'])
        expect(response.body).to include('Leave blank if it does not apply. Do not enter client information.')
      end

      it 'shows a hint under each attribute type, escaped and tied to its field' do
        text_def = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Other', hint: '<b>Other</b> details')
        list_def = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Heating', hint: 'Primary heat source')
        flag_def = create(:housing_attribute_definition, :applies_everywhere, name: 'Elevator', hint: 'Passenger elevator only')
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        [text_def, list_def, flag_def].each do |definition|
          field_id = "unit_0_housing_attribute_#{definition.id}"
          field = page.at_css("select##{field_id}, input##{field_id}")
          expect(page.at_css("##{field_id}_hint").text).to eq(definition.hint)
          expect(field['aria-describedby'].split).to include("#{field_id}_hint")
        end

        text_field_id = "unit_0_housing_attribute_#{text_def.id}"
        hint = page.at_css("##{text_field_id}_hint")
        expect(hint.at_css('b')).to be_nil
        expect(hint.next_element.text).to include('Leave blank if it does not apply')

        template_hint = page.at_css("template[data-unit-template] #unit___INDEX___housing_attribute_#{text_def.id}_hint")
        expect(template_hint.text).to eq(text_def.hint)
        expect(template_hint.at_css('b')).to be_nil
        expect(page.at_css("input##{text_field_id}")['aria-describedby']).to eq("#{text_field_id}_hint #{text_field_id}_note")
      end

      it 'renders no hint element for an attribute without a hint' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent', hint: nil)
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        field_id = "unit_0_housing_attribute_#{rent.id}"
        expect(page.at_css("##{field_id}_hint")).to be_nil
        expect(page.at_css("input##{field_id}")['aria-describedby']).to eq("#{field_id}_note")
      end

      it 'renders the stored free text and unit notes' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        submission.units = [submission.units.first.merge('uid' => 'u1', 'notes' => 'Corner unit', 'housing_attributes' => [{ 'definition_id' => rent.id, 'text_value' => '$1,200' }])]
        submission.save!
        get_stored_section

        text_input = page.at_css("input[name='vacancy_submission[units][0][housing_attribute_texts][#{rent.id}]']")
        notes_input = page.at_css("textarea[name='vacancy_submission[units][0][notes]']")
        expect([text_input['value'], notes_input.text.strip]).to eq(['$1,200', 'Corner unit'])
      end

      it 'keeps a held restricted attribute checked and labeled not applicable' do
        stored_pairs([{ 'definition_id' => project_only.id }])
        project_only.sync_applicabilities!('program_type' => ['Tenant-Based'])
        get_stored_section

        label = Nokogiri::HTML(response.body).at_css("label[for$='_housing_attribute_#{project_only.id}']")
        expect(label.text.squish).to eq('Project Only (not applicable)')
        expect(checkbox(project_only)['checked']).to be_present
      end

      it 'keeps a held retired attribute checked and labeled retired' do
        stored_pairs([{ 'definition_id' => laundry.id }])
        laundry.update!(active: false)
        get_stored_section

        expect(response.body).to include('Laundry (retired)')
        expect(checkbox(laundry)['checked']).to be_present
      end

      it 'keeps a held retired value selected and labeled retired' do
        value = utilities.definition_values.first
        stored_pairs([{ 'definition_id' => utilities.id, 'definition_value_id' => value.id }])
        value.update!(active: false)
        get_stored_section

        option = page.at_css("select[name='vacancy_submission[units][0][housing_attribute_value_ids][]'] option[value='#{value.id}']")
        expect(option.text).to eq('One (retired)')
        expect(option['selected']).to be_present
      end

      it 'offers only the held values of a held list attribute that is retired' do
        value = utilities.definition_values.find_by!(value: 'One')
        stored_pairs([{ 'definition_id' => utilities.id, 'definition_value_id' => value.id }])
        utilities.update!(active: false)
        get_stored_section

        expect(page.css("select#unit_0_housing_attribute_#{utilities.id} option").map(&:text)).to eq(['Please choose', 'One'])
      end

      it 'offers only the held values of a held list attribute that no longer applies' do
        value = utilities.definition_values.find_by!(value: 'One')
        stored_pairs([{ 'definition_id' => utilities.id, 'definition_value_id' => value.id }])
        utilities.sync_applicabilities!('program_type' => ['Tenant-Based'])
        get_stored_section

        expect(page.css("select#unit_0_housing_attribute_#{utilities.id} option").map(&:text)).to eq(['Please choose', 'One'])
      end

      it 'marks the values that are not held on a held list attribute restricted to another building' do
        value = utilities.definition_values.find_by!(value: 'One')
        stored_pairs([{ 'definition_id' => utilities.id, 'definition_value_id' => value.id }])
        create(:housing_attribute_applicability, definition: utilities, field: 'building_id', value: create(:building).id.to_s)
        get_stored_section

        options = page.css("select#unit_0_housing_attribute_#{utilities.id} option[value!='']")
        expect(options.to_h { |option| [option.text, option.key?('data-unheld')] }).to eq('One' => false, 'Two' => true)
      end

      it 'renders a value-less attribute as a fancy checkbox with a matching label' do
        laundry
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        box = checkbox(laundry)
        expect(box.parent['class']).to include('c-checkbox')
        expect(page.at_css("label[for='#{box['id']}']").text.strip).to eq('Laundry')
      end

      it 'omits an attribute with values when none can be offered, with no empty group heading' do
        empty = create(:housing_attribute_definition, :applies_everywhere, name: 'No Choices', value_type: 'list', group: create(:housing_attribute_group, name: 'Empty Group'))
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        expect(page.at_css("select#unit_0_housing_attribute_#{empty.id}")).to be_nil
        expect(page.css('label').map { |label| label.text.strip }).not_to include('No Choices')
        expect(page.css('legend').map { |legend| legend.text.strip }).not_to include('Empty Group')
      end

      it 'still shows an attribute with values when the draft holds only a retired value' do
        held = create(:housing_attribute_definition_value, definition: utilities, value: 'Old')
        stored_pairs([{ 'definition_id' => utilities.id, 'definition_value_id' => held.id }])
        utilities.definition_values.update_all(active: false)
        get_stored_section

        expect(page.at_css("select#unit_0_housing_attribute_#{utilities.id} option[selected]").text).to eq('Old (retired)')
      end

      it 'renders a held retired value on the second unit row when the first row holds none' do
        held = create(:housing_attribute_definition_value, definition: utilities, value: 'Old')
        first = submission.units.first.merge('uid' => 'u1', 'housing_attributes' => [])
        second = submission.units.first.merge('uid' => 'u2', 'housing_attributes' => [{ 'definition_id' => utilities.id, 'definition_value_id' => held.id }])
        submission.units = [first, second]
        submission.save!
        utilities.definition_values.update_all(active: false)
        get_stored_section

        expect(page.at_css("select#unit_0_housing_attribute_#{utilities.id}")).to be_nil
        expect(page.css("select#unit_1_housing_attribute_#{utilities.id} option[selected]").map(&:text)).to eq(['Old (retired)'])
      end

      it 'checks a stored pair for an applicable definition' do
        stored_pairs([{ 'definition_id' => laundry.id }])
        get_stored_section

        expect(checkbox(laundry)['checked']).to be_present
      end

      it 'does not treat stored attributes as held when the posted sub-program differs' do
        stored_pairs([{ 'definition_id' => laundry.id }])
        laundry.update!(active: false)
        other = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: other.id, vacancy_submission_id: submission.id }

        expect(response.body).not_to include('Laundry')
      end
    end

    context 'placement, building applicability and required rules' do
      let(:building_one) { create(:building) }
      let(:building_two) { create(:building) }
      let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building_one) }
      let(:above_group) { create(:housing_attribute_group, name: 'Above Group', vacancy_placement: 'above_details') }
      let(:below_group) { create(:housing_attribute_group, name: 'Below Group', vacancy_placement: 'below_details') }
      let!(:above_attribute) { create(:housing_attribute_definition, :applies_everywhere, name: 'Above Thing', group: above_group) }
      let!(:below_attribute) { create(:housing_attribute_definition, :applies_everywhere, name: 'Below Thing', group: below_group) }
      let(:subsidy) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Rental Subsidy Type', group: below_group) }
      let(:none_value) { subsidy.definition_values.find_by!(value: 'One') }
      let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rental Amount', group: below_group) }
      let(:submission) { create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program) }
      let(:page) { Nokogiri::HTML(response.body) }

      def field(definition)
        page.at_css("[data-vacancy-unit-housing-attributes-target='field'][data-definition-id='#{definition.id}']")
      end

      def hold(pairs, building_id: building_one.id)
        submission.units = [submission.units.first.merge('uid' => 'u1', 'building_id' => building_id, 'housing_attributes' => pairs)]
        submission.save!
      end

      def render_stored_section
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: submission.id }
      end

      def rent_rule
        create(:housing_attribute_required_rule, definition: rent, trigger_definition: subsidy, trigger_value: none_value)
      end

      it 'renders above-placement groups before Unit Details and below-placement groups after, in posted and template cards' do
        hold([])
        render_stored_section

        cards = [page.at_css('[data-unit-entry]'), page.at_css('template[data-unit-template] [data-unit-entry]')]
        expect(cards.compact.size).to eq(2)
        cards.each do |card|
          text = card.text
          expect(text.index('Above Group')).to be < text.index('Unit Details')
          expect(text.index('Unit Details')).to be < text.index('Below Group')
        end
      end

      it 'tags each field with its buildings and rules' do
        create(:housing_attribute_applicability, definition: rent, field: 'building_id', value: building_one.id.to_s)
        rent_rule
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        expect(JSON.parse(field(rent)['data-building-ids'])).to eq([building_one.id.to_s])
        expect(JSON.parse(field(rent)['data-required-rules'])).to eq(
          [{ 'building_ids' => [building_one.id.to_s], 'trigger_definition_id' => subsidy.id.to_s, 'trigger_value_id' => none_value.id.to_s }],
        )
        expect(JSON.parse(field(below_attribute)['data-building-ids'])).to eq([])
        expect(JSON.parse(field(below_attribute)['data-required-rules'])).to eq([])
      end

      it 'does not restrict a held attribute by building' do
        hold([{ 'definition_id' => below_attribute.id }], building_id: building_two.id)
        create(:housing_attribute_applicability, definition: below_attribute, field: 'building_id', value: building_one.id.to_s)
        render_stored_section

        expect(JSON.parse(field(below_attribute)['data-building-ids'])).to eq([])
        expect(page.at_css("label[for='unit_0_housing_attribute_#{below_attribute.id}']").text.strip).to end_with('(not applicable)')
      end

      it 'sends a held attribute its own buildings and shows the suffix only for the building restriction' do
        hold([{ 'definition_id' => below_attribute.id }], building_id: building_two.id)
        create(:housing_attribute_applicability, definition: below_attribute, field: 'building_id', value: building_one.id.to_s)
        render_stored_section

        wrapper = field(below_attribute)
        suffix = wrapper.at_css("[data-vacancy-unit-housing-attributes-target='notApplicable']")
        expect(JSON.parse(wrapper['data-own-building-ids'])).to eq([building_one.id.to_s])
        expect(JSON.parse(wrapper['data-not-applicable-other'])).to be(false)
        expect(suffix.text.strip).to eq('(not applicable)')
        expect(suffix['hidden']).to be_nil
      end

      it 'flags a held attribute that is off-route as not applicable for a reason other than the building' do
        other_route = create(:route_four)
        hold([{ 'definition_id' => below_attribute.id }], building_id: building_one.id)
        create(:housing_attribute_applicability, definition: below_attribute, field: 'match_route_id', value: other_route.id.to_s)
        render_stored_section

        wrapper = field(below_attribute)
        expect(JSON.parse(wrapper['data-own-building-ids'])).to eq([])
        expect(JSON.parse(wrapper['data-not-applicable-other'])).to be(true)
        expect(wrapper.at_css("[data-vacancy-unit-housing-attributes-target='notApplicable']")['hidden']).to be_nil
      end

      it 'hides the suffix on a held attribute that fits the unit' do
        hold([{ 'definition_id' => below_attribute.id }], building_id: building_one.id)
        create(:housing_attribute_applicability, definition: below_attribute, field: 'building_id', value: building_one.id.to_s)
        render_stored_section

        wrapper = field(below_attribute)
        expect(JSON.parse(wrapper['data-not-applicable-other'])).to be(false)
        expect(wrapper.at_css("[data-vacancy-unit-housing-attributes-target='notApplicable']")['hidden']).to be_present
      end

      it 'sends the attribute building restriction with a rule that names no building, for a held attribute' do
        hold([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }], building_id: building_two.id)
        create(:housing_attribute_applicability, definition: rent, field: 'building_id', value: building_one.id.to_s)
        create(:housing_attribute_required_rule, definition: rent, trigger_definition: subsidy, trigger_value: none_value)
        render_stored_section

        expect(JSON.parse(field(rent)['data-building-ids'])).to eq([])
        expect(JSON.parse(field(rent)['data-required-rules']).map { |rule| rule['building_ids'] }).to eq([[building_one.id.to_s]])
      end

      it 'drops a rule whose buildings are all outside the attribute building restriction' do
        hold([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }], building_id: building_two.id)
        create(:housing_attribute_applicability, definition: rent, field: 'building_id', value: building_one.id.to_s)
        create(:housing_attribute_required_rule, definition: rent, building_ids: [building_two.id.to_s])
        render_stored_section

        expect(JSON.parse(field(rent)['data-required-rules'])).to eq([])
      end

      it 'sends only a rule that fits the submission route' do
        other_route = create(:route_four)
        rent_rule
        create(:housing_attribute_required_rule, definition: rent, match_route_ids: [other_route.id.to_s])
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        rules = JSON.parse(field(rent)['data-required-rules'])
        expect(rules.map { |rule| rule['trigger_definition_id'] }).to eq([subsidy.id.to_s])
      end

      it 'sends no rules for a held attribute that no longer fits the route' do
        other_route = create(:route_four)
        hold([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }])
        create(:housing_attribute_applicability, definition: rent, field: 'match_route_id', value: other_route.id.to_s)
        rent_rule
        render_stored_section

        expect(field(rent)).to be_present
        expect(JSON.parse(field(rent)['data-required-rules'])).to eq([])
      end

      it 'sends no rules for a retired attribute' do
        rent_rule
        hold([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }])
        rent.update!(active: false)
        render_stored_section

        expect(JSON.parse(field(rent)['data-required-rules'])).to eq([])
      end
    end

    context 'accessibility' do
      let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
      let(:page) { Nokogiri::HTML(response.body) }
      let(:name) { 'vacancy_submission[units][0][accessibility][]' }

      it 'renders each option as a fancy checkbox with the same name, value and a matching label' do
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id }

        boxes = page.css("input[type=checkbox][name='#{name}']")
        expect(boxes.map { |box| box['value'] }).to eq(VacancySubmission::ACCESSIBILITY_OPTIONS.keys)
        boxes.each do |box|
          expect(box.parent['class']).to include('c-checkbox')
          expect(page.at_css("label[for='#{box['id']}']").text.strip).to eq(box['value'])
        end
      end

      it 'checks the stored accessibility options' do
        submission = create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program)
        submission.units = [submission.units.first.merge('accessibility' => ['Ground floor unit'])]
        submission.save!
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: submission.id }

        checked = page.css("input[type=checkbox][name='#{name}'][checked]").map { |box| box['value'] }
        expect(checked).to eq(['Ground floor unit'])
      end
    end

    context 'for a submission whose unit has requirements' do
      let(:rule) { create(:bedroom_exact) }
      let(:submission) { create(:vacancy_submission, :changes_requested) }

      before do
        submission.units = [submission.units.first.merge('requirements' => [{ 'rule_id' => rule.id.to_s, 'positive' => 'true', 'variable' => '2' }])]
        submission.save!
      end

      def request_submission_vacancy_section
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: submission.sub_program_id, vacancy_submission_id: submission.id }
      end

      it 'renders requirement inputs and no read-only list when the user can assign requirements' do
        request_submission_vacancy_section

        expect(response.body).to include('name="vacancy_submission[units][0][requirements_attributes][0][rule_id]"')
        expect(response.body).not_to include('Must have Bedroom exact')
      end

      it 'lists the requirements without inputs when the user cannot assign requirements' do
        user.roles = [create(:admin_role, can_assign_requirements: false)]

        request_submission_vacancy_section

        expect(response.body).to include('vacancy_submission[units][0][unit_number]')
        expect(response.body).to include('Must have Bedroom exact')
        expect(response.body).not_to include('requirements_attributes')
      end

      it 'lists the stored requirements on a refused update by a user who cannot assign requirements' do
        user.roles = [create(:admin_role, can_assign_requirements: false)]
        unit = { **unit_details, building_id: submission.units.first['building_id'], unit_number: '', uid: 'position-0' }

        patch :update, params: {
          id: submission.id,
          vacancy_submission: { program_id: submission.program_id, sub_program_id: submission.sub_program_id, units_posted: '1', units: { '0' => unit } },
        }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).to include('Must have Bedroom exact')
        expect(response.body).not_to include('requirements_attributes')
      end

      it 'renders the fallback uid of a stored unit saved without one as a hidden field' do
        request_submission_vacancy_section

        expect(response.body).to match(/name="vacancy_submission\[units\]\[0\]\[uid\]"[^>]*value="position-0"|value="position-0"[^>]*name="vacancy_submission\[units\]\[0\]\[uid\]"/)
      end

      it 'renders the stored uid of a voucher as a hidden field' do
        voucher_submission = create(:vacancy_submission, :voucher, :changes_requested)
        voucher_submission.units = [{ 'name' => 'Voucher 1', 'uid' => 'voucher-a' }]
        voucher_submission.save!

        post :sub_program_section, params: { section: 'vacancy', sub_program_id: voucher_submission.sub_program_id, vacancy_submission_id: voucher_submission.id }

        expect(response.body).to match(/name="vacancy_submission\[units\]\[0\]\[uid\]"[^>]*value="voucher-a"|value="voucher-a"[^>]*name="vacancy_submission\[units\]\[0\]\[uid\]"/)
      end
    end
  end

  describe 'GET #show' do
    let!(:submission) { create(:vacancy_submission) }

    it 'renders the show template for a reviewer' do
      get :show, params: { id: submission.id }
      expect(response).to render_template(:show)
    end

    it 'assigns @submission' do
      get :show, params: { id: submission.id }
      expect(assigns(:submission)).to eq(submission)
    end

    it 'assigns @notes in chronological order' do
      note1 = create(:vacancy_submission_note, vacancy_submission: submission, created_at: 1.hour.ago)
      note2 = create(:vacancy_submission_note, vacancy_submission: submission, created_at: 1.minute.ago)
      get :show, params: { id: submission.id }
      expect(assigns(:notes).to_a).to eq([note1, note2])
    end

    context 'when the sub-program has no name' do
      render_views

      [nil, ''].each do |name|
        it "links to the sub-program as (unnamed) when the name is #{name.inspect}" do
          user.roles << create(:role, name: 'program editor', can_edit_programs: true)
          sub_program = SubProgram.find(submission.sub_program_id)
          sub_program.update_columns(name: name)

          get :show, params: { id: submission.id }

          link = Nokogiri::HTML(response.body).at_css("a[href='#{edit_program_sub_program_path(sub_program.program, sub_program)}']")
          expect(link.text).to eq('(unnamed)')
        end
      end
    end

    context 'when a unit stores the SRO bedroom option' do
      render_views

      before do
        Translation.create!(key: 'SRO', text: 'Single room')
        submission.units = [submission.units.first.merge('bedrooms' => 'SRO')]
        submission.save!
      end

      it 'shows the translated bedroom label' do
        get :show, params: { id: submission.id }
        bedrooms = Nokogiri::HTML(response.body).xpath("//dt[normalize-space()='Bedrooms']/following-sibling::dd[1]").text.strip
        expect(bedrooms).to eq('Single room')
      end

      it 'shows a stored value that is not a bedroom option as stored, without adding a translation key' do
        submission.update_column(:draft_data, submission.draft_data.merge('units' => [submission.units.first.merge('bedrooms' => 'Six bedrooms')]))

        expect { get :show, params: { id: submission.id } }.not_to(change { Translation.where(key: 'Six bedrooms').count })
        bedrooms = Nokogiri::HTML(response.body).xpath("//dt[normalize-space()='Bedrooms']/following-sibling::dd[1]").text.strip
        expect(bedrooms).to eq('Six bedrooms')
      end
    end

    context 'when the submission is active and has a linked unit' do
      render_views

      let(:unit) { create(:unit, building: create(:building)) }
      let(:active_submission) { create(:vacancy_submission, :active, user: create(:user, agency: user.agency)) }

      before do
        active_submission.units = [{ **unit_details, 'building_id' => unit.building_id, 'unit_number' => '1A', 'unit_id' => unit.id, 'voucher_id' => 999 }]
        active_submission.save!
      end

      it 'shows an Edit Unit link when the user can edit units' do
        get :show, params: { id: active_submission.id }
        expect(response.body).to include(edit_unit_path(unit))
      end

      it 'does not show an Edit Unit link when the user cannot edit units' do
        user.roles = [create(:role, name: 'reviewer_only', can_review_vacancies: true)]
        get :show, params: { id: active_submission.id }
        expect(response.body).not_to include(edit_unit_path(unit))
      end
    end

    context 'when a unit has housing attributes' do
      render_views

      it 'lists them under their group from the current catalog names' do
        flag = create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry', group: create(:housing_attribute_group, name: 'Shared Spaces'))
        utilities = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Utilities', group: create(:housing_attribute_group, name: 'Amenities'))
        pairs = [
          { 'definition_id' => flag.id, 'definition_value_id' => nil },
          { 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.first.id },
          { 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.second.id },
          { 'definition_id' => 0, 'definition_value_id' => nil },
        ]
        flag.update!(name: 'Laundry Room')
        submission.update_column(:draft_data, submission.draft_data.merge('units' => [submission.units.first.merge('housing_attributes' => pairs)]))

        get :show, params: { id: submission.id }

        page = Nokogiri::HTML(response.body)
        expect(page.css('h4').map(&:text)).to include('Amenities', 'Shared Spaces')
        expect(page.css('li').map { |li| li.text.strip }).to include('Laundry Room', 'Utilities: One, Two')
      end

      it 'loads the catalog once for all unit cards and lists the attributes on each' do
        utilities = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Utilities')
        pairs = [{ 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.first.id }]
        unit = submission.units.first.merge('housing_attributes' => pairs)
        catalog_selects = lambda do |units|
          submission.update_column(:draft_data, submission.draft_data.merge('units' => units))
          count = 0
          counter = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM "housing_attribute_definition(s|_values)"/) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :show, params: { id: submission.id } }
          count
        end

        single = catalog_selects.call([unit])
        triple = catalog_selects.call([unit, unit, unit])

        expect(triple).to eq(single)
        expect(Nokogiri::HTML(response.body).css('li').map { |li| li.text.strip }.count('Utilities: One')).to eq(3)
      end
    end

    context 'when a unit has free-text housing attributes' do
      render_views

      it 'shows free text on the review page as literal text' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        pairs = [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '<b>$1,200</b>' }]
        submission.update_column(:draft_data, submission.draft_data.merge('units' => [submission.units.first.merge('housing_attributes' => pairs)]))

        get :show, params: { id: submission.id }

        item = Nokogiri::HTML(response.body).css('li').find { |li| li.text.include?('Rent:') }
        expect(item.text.strip).to eq('Rent: <b>$1,200</b>')
        expect(item.at_css('b')).to be_nil
      end
    end

    context 'when a unit has media links' do
      render_views

      before do
        links = [
          { 'url' => 'https://example.com/kitchen.jpg', 'label' => 'Kitchen' },
          { 'url' => 'http://example.com/hall.jpg', 'label' => 'Hall' },
          { 'url' => 'ftp://example.com/bath.jpg', 'label' => 'Bath' },
        ]
        submission.update_column(:draft_data, submission.draft_data.merge('units' => [submission.units.first.merge('media_links' => links)]))
      end

      it 'links only http and https URLs' do
        get :show, params: { id: submission.id }

        page = Nokogiri::HTML(response.body)
        expect(page.at_css('a[href="https://example.com/kitchen.jpg"]').text).to include('Kitchen')
        expect(page.at_css('a[href="http://example.com/hall.jpg"]').text).to include('Hall')
        expect(page.at_css('a[href="ftp://example.com/bath.jpg"]')).to be_nil
        expect(page.css('li').map(&:text)).to include(a_string_including('ftp://example.com/bath.jpg'))
      end
    end

    context 'when user lacks both vacancy permissions' do
      let(:no_vacancy_role) { create(:role, name: 'no_vacancy') }

      before do
        user.roles = [no_vacancy_role]
      end

      it 'redirects with not authorized' do
        get :show, params: { id: submission.id }
        expect(response).to redirect_to(root_path)
      end
    end
  end

  describe 'GET #edit' do
    let!(:submission) { create(:vacancy_submission, :changes_requested) }

    it 'renders the edit template' do
      get :edit, params: { id: submission.id }
      expect(response).to render_template(:edit)
    end

    it 'assigns @submission' do
      get :edit, params: { id: submission.id }
      expect(assigns(:submission)).to eq(submission)
    end

    it 'redirects with alert when submission is not editable' do
      submission.update!(status: 'awaiting_approval')
      get :edit, params: { id: submission.id }
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
    end
  end

  describe 'PATCH #update' do
    let(:program)      { create(:program) }
    let(:building)     { create(:building) }
    let(:new_building) { create(:building) }
    let(:sub_program)  { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
    let!(:submission)  { create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program) }

    let(:update_params) do
      {
        id: submission.id,
        vacancy_submission: {
          program_id: program.id,
          sub_program_id: sub_program.id,
          units: {
            '0' => {
              **unit_details,
              building_id: new_building.id,
              unit_number: '2B',
            },
          },
        },
      }
    end

    it 'updates the submission draft_data' do
      patch :update, params: update_params
      expect(submission.reload.draft_data['units'][0]['building_id'].to_i).to eq(new_building.id)
    end

    it 'creates a note recording the address change' do
      expect do
        patch :update, params: update_params
      end.to change(VacancySubmissionNote, :count).by(1)
      expect(VacancySubmissionNote.last.body).to include('Vacancy')
    end

    it 'records no Vacancy change when the stored units differ from the post only in key order' do
      patch :update, params: update_params
      stored_units = submission.reload.draft_data['units']
      submission.update_column(:draft_data, submission.draft_data.merge('units' => stored_units.map { |unit| unit.to_a.reverse.to_h }))
      repost = update_params.deep_merge(vacancy_submission: { units: { '0' => { uid: stored_units.first['uid'] } } })

      expect { patch :update, params: repost }.not_to change(VacancySubmissionNote, :count)
    end

    context 'with a voucher submission' do
      let(:voucher_sub_program) { create(:sub_program, program: program, program_type: 'Tenant-Based') }
      let!(:submission) { create(:vacancy_submission, :changes_requested, :voucher, the_program: program, the_sub_program: voucher_sub_program) }
      let(:voucher_params) do
        { id: submission.id, vacancy_submission: { program_id: program.id, sub_program_id: voucher_sub_program.id, units: { '0' => { name: 'Voucher #1' } } } }
      end

      it 'records no change when the voucher is resaved unedited' do
        patch :update, params: voucher_params
        uid = submission.reload.draft_data['units'].first['uid']
        repost = voucher_params.deep_merge(vacancy_submission: { units: { '0' => { uid: uid } } })

        expect { patch :update, params: repost }.not_to change(VacancySubmissionNote, :count)
      end

      it 'records no change when the resave posts housing attributes, which vouchers do not keep' do
        patch :update, params: voucher_params
        uid = submission.reload.draft_data['units'].first['uid']
        kitchen = create(:housing_attribute_definition, :applies_everywhere, name: 'Kitchen')
        repost = voucher_params.deep_merge(vacancy_submission: { units: { '0' => { uid: uid, housing_attribute_definition_ids: [kitchen.id] } } })

        expect { patch :update, params: repost }.not_to change(VacancySubmissionNote, :count)
      end

      it 'records a Vacancy change when the voucher name changes' do
        patch :update, params: voucher_params
        uid = submission.reload.draft_data['units'].first['uid']
        repost = voucher_params.deep_merge(vacancy_submission: { units: { '0' => { uid: uid, name: 'Voucher #2' } } })

        expect { patch :update, params: repost }.to change(VacancySubmissionNote, :count).by(1)
        expect(VacancySubmissionNote.last.body).to eq('Updated: Vacancy.')
      end
    end

    context 'with housing attributes on the unit' do
      let(:kitchen) { create(:housing_attribute_definition, :applies_everywhere, name: 'Kitchen') }
      let(:bathroom) { create(:housing_attribute_definition, :applies_everywhere, name: 'Bathroom') }
      let(:attribute_params) do
        update_params.deep_merge(vacancy_submission: { units: { '0' => { housing_attribute_definition_ids: [bathroom.id, kitchen.id] } } })
      end

      it 'records no Vacancy change when the stored housing attributes differ from the post only in order' do
        patch :update, params: attribute_params
        stored_units = submission.reload.draft_data['units']
        reordered = stored_units.map { |unit| unit.merge('housing_attributes' => unit['housing_attributes'].reverse) }
        submission.update_column(:draft_data, submission.draft_data.merge('units' => reordered))
        repost = attribute_params.deep_merge(vacancy_submission: { units: { '0' => { uid: stored_units.first['uid'] } } })

        expect(reordered.first['housing_attributes'].map { |pair| pair['definition_id'] }).to eq([kitchen.id, bathroom.id])
        expect { patch :update, params: repost }.not_to change(VacancySubmissionNote, :count)
      end

      it 'records a Vacancy change when a housing attribute is removed' do
        patch :update, params: attribute_params
        uid = submission.reload.draft_data['units'].first['uid']
        repost = update_params.deep_merge(vacancy_submission: { units: { '0' => { uid: uid, housing_attribute_definition_ids: [kitchen.id] } } })

        expect { patch :update, params: repost }.to change(VacancySubmissionNote, :count).by(1)
        expect(VacancySubmissionNote.last.body).to eq('Updated: Vacancy.')
      end
    end

    it 'redirects to the show page on success' do
      patch :update, params: update_params
      expect(response).to redirect_to(vacancy_submission_path(submission))
    end

    it 'redirects with alert when submission is not editable' do
      submission.update!(status: 'awaiting_approval')
      patch :update, params: update_params
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
    end

    it 're-renders edit when sub_program is missing' do
      patch :update, params: {
        id: submission.id,
        vacancy_submission: { program_id: program.id },
      }
      expect(response).to render_template(:edit)
    end

    it 'rejects a media link that is not http or https and re-renders edit' do
      params = update_params.deep_merge(
        vacancy_submission: { units: { '0' => { media_links: { '0' => { url: 'ftp://example.com/bath.jpg', label: 'Bath' } } } } },
      )

      expect { patch :update, params: params }.not_to(change { submission.reload.draft_data })
      expect(response).to render_template(:edit)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(assigns(:submission).errors.full_messages).to include('Unit 1 media link 1 must be a valid http or https URL')
    end

    context 'when the edit form re-renders with a unit error' do
      render_views

      let(:params_with_invalid_link) do
        update_params.deep_merge(
          vacancy_submission: { units: { '0' => { media_links: { '0' => { url: 'ftp://example.com/bath.jpg', label: 'Bath' } } } } },
        )
      end

      it 'connects the form, selects and section containers to the vacancy submission form controller' do
        patch :update, params: params_with_invalid_link

        form = Nokogiri::HTML(response.body).at_css("form[data-controller='vacancy-submission-form']")
        value = ->(name) { form["data-vacancy-submission-form-#{name}-value"] }
        expect(JSON.parse(value.call('programs')).map { |data| [data['id'], data['sub_programs'].pluck('id')] }).to eq([[program.id, [sub_program.id]]])
        expect(value.call('initial-program')).to eq(program.id.to_s)
        expect(value.call('initial-sub-program')).to eq(sub_program.id.to_s)
        expect(value.call('vacancy-submission-id')).to eq(submission.id.to_s)
        expect(form.css('[data-vacancy-submission-form-target]').map { |element| element['data-vacancy-submission-form-target'] }).to contain_exactly(
          'programSelect', 'subProgramSelect', 'routeContainer', 'requirementsContainer', 'documentsContainer', 'vacancyContainer'
        )
      end

      it 'forwards the posted unit details instead of the stored ones' do
        patch :update, params: params_with_invalid_link

        container = Nokogiri::HTML(response.body).at_css("[data-vacancy-submission-form-target='vacancyContainer']")
        units = JSON.parse(container['data-forward-params'])['units']
        expect(units.map { |unit| [unit['unit_number'], unit['media_links']] }).to eq(
          [['2B', [{ 'url' => 'ftp://example.com/bath.jpg', 'label' => 'Bath' }]]],
        )
        expect(submission.reload.draft_data['units'].pluck('unit_number')).not_to include('2B')
      end

      it 'gives the form each unit error with its unit and field' do
        patch :update, params: params_with_invalid_link

        container = Nokogiri::HTML(response.body).at_css('[data-field-errors]')
        expect(JSON.parse(container['data-field-errors'])).to contain_exactly(
          'unit_index' => 0,
          'field' => 'media_links[0][url]',
          'field_message' => 'Must be a valid http or https URL',
          'message' => 'Unit 1 media link 1 must be a valid http or https URL',
        )
      end
    end

    context 'when blank media link rows precede a link with an error' do
      render_views

      it 'indexes the error by the rows that remain' do
        params = update_params.deep_merge(
          vacancy_submission: {
            units: {
              '0' => {
                media_links: {
                  '0' => { url: '', label: '' },
                  '1' => { url: 'ftp://example.com/bath.jpg', label: 'Bath' },
                },
              },
            },
          },
        )

        patch :update, params: params

        container = Nokogiri::HTML(response.body).at_css('[data-field-errors]')
        expect(JSON.parse(container['data-field-errors'])).to contain_exactly(
          'unit_index' => 0,
          'field' => 'media_links[0][url]',
          'field_message' => 'Must be a valid http or https URL',
          'message' => 'Unit 1 media link 1 must be a valid http or https URL',
        )
      end
    end

    context 'when a unit already has requirements' do
      let(:existing_rule) { create(:bedroom_exact) }
      let(:posted_rule) { create(:bedroom_exact, name: 'Posted rule') }
      let(:params_with_requirement) do
        update_params.deep_merge(
          vacancy_submission: {
            units: {
              '0' => {
                requirements_attributes: {
                  '0' => { rule_id: posted_rule.id.to_s, positive: 'false', variable: '3' },
                },
              },
            },
          },
        )
      end

      before do
        submission.units = [submission.units.first.merge('requirements' => [{ 'rule_id' => existing_rule.id.to_s, 'positive' => 'true', 'variable' => '2' }])]
        submission.save!
      end

      it 'replaces the requirements with the posted ones when the user can assign requirements' do
        patch :update, params: params_with_requirement

        expect(submission.reload.draft_data['units'].first['requirements']).to eq(
          [{ 'rule_id' => posted_rule.id.to_s, 'positive' => 'false', 'variable' => '3' }],
        )
      end

      it 'saves the unit and keeps its stored requirements when the user cannot assign requirements' do
        user.roles = [create(:admin_role, can_assign_requirements: false)]

        patch :update, params: params_with_requirement.deep_merge(vacancy_submission: { units: { '0' => { uid: 'position-0' } } })

        expect(response).to redirect_to(vacancy_submission_path(submission))
        unit = submission.reload.draft_data['units'].first
        expect(unit['unit_number']).to eq('2B')
        expect(unit['requirements']).to eq(
          [{ 'rule_id' => existing_rule.id.to_s, 'positive' => 'true', 'variable' => '2' }],
        )
      end
    end

    context 'when a user without can_assign_requirements edits units that have uids' do
      let(:rule_a) { create(:bedroom_exact, name: 'Rule A') }
      let(:rule_b) { create(:bedroom_exact, name: 'Rule B') }
      let(:requirements_a) { [{ 'rule_id' => rule_a.id.to_s, 'positive' => 'true', 'variable' => '1' }] }
      let(:requirements_b) { [{ 'rule_id' => rule_b.id.to_s, 'positive' => 'true', 'variable' => '2' }] }

      def patch_units(units)
        patch :update, params: { id: submission.id, vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id, units: units } }
      end

      before do
        user.roles = [create(:admin_role, can_assign_requirements: false)]
        submission.units = [
          { **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'uid' => 'unit-a', 'requirements' => requirements_a },
          { **unit_details, 'building_id' => building.id, 'unit_number' => '1B', 'uid' => 'unit-b', 'requirements' => requirements_b },
        ]
        submission.save!
      end

      it 'keeps each remaining unit paired with its own requirements after another unit is removed' do
        patch_units('1' => { **unit_details, building_id: building.id, unit_number: '1B', uid: 'unit-b' })

        units = submission.reload.draft_data['units']
        expect(units.map { |u| [u['uid'], u['unit_number'], u['requirements']] }).to eq([['unit-b', '1B', requirements_b]])
      end

      it 'gives stored requirements only to the first unit that posts their uid' do
        patch_units(
          '0' => { **unit_details, building_id: building.id, unit_number: '1A', uid: 'unit-a' },
          '1' => { **unit_details, building_id: building.id, unit_number: '1C', uid: 'unit-a' },
        )

        units = submission.reload.draft_data['units']
        expect(units.map { |u| [u['unit_number'], u['requirements']] }).to eq([['1A', requirements_a], ['1C', []]])
      end

      it 'saves a new unit with no requirements and a generated uid' do
        patch_units(
          '0' => { **unit_details, building_id: building.id, unit_number: '1A', uid: 'unit-a' },
          '2' => { **unit_details, building_id: building.id, unit_number: '3C' },
        )

        new_unit = submission.reload.draft_data['units'].last
        expect(new_unit['requirements']).to eq([])
        expect(new_unit['uid']).to match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
      end
    end
  end

  describe 'POST #approve' do
    let!(:submission) { create(:vacancy_submission, status: 'awaiting_approval') }

    it 'transitions status to active' do
      expect do
        post :approve, params: { id: submission.id }
      end.to change { submission.reload.status }.from('awaiting_approval').to('active')
    end

    it 'creates a status_change note' do
      expect do
        post :approve, params: { id: submission.id }
      end.to change(VacancySubmissionNote, :count).by(1)
      expect(submission.vacancy_submission_notes.sole).to have_attributes(note_type: 'status_change', body: 'Approved — status changed to Active.', user: user)
    end

    it 'redirects to the show page' do
      post :approve, params: { id: submission.id }
      expect(response).to redirect_to(vacancy_submission_path(submission))
    end

    it 'redirects with alert when submission is already active' do
      submission.update!(status: 'active')
      post :approve, params: { id: submission.id }
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
    end

    context 'when user can only submit (not review)' do
      let(:submit_only_role) { create(:role, name: 'submit_only', can_add_vacancies: true) }

      before { user.roles = [submit_only_role] }

      it 'redirects with not authorized' do
        post :approve, params: { id: submission.id }
        expect(response).to redirect_to(root_path)
      end
    end

    context 'when approval fails' do
      it 'surfaces a RecordInvalid as a flash alert and rolls back the status' do
        # Drive a real approval failure (no stubbing): a unit whose building can't
        # be found makes Approval raise RecordInvalid, so this exercises the real
        # rescue path and the reload genuinely proves the transaction rolled back.
        submission.units = [{ **unit_details, 'building_id' => Building.maximum(:id).to_i + 1000, 'unit_number' => '1A' }]
        submission.save!

        post :approve, params: { id: submission.id }

        expect(response).to redirect_to(vacancy_submission_path(submission))
        expect(flash[:alert]).to be_present
        expect(submission.reload.status).to eq('awaiting_approval')
      end

      it 'names the unit and field when a unit has no building' do
        submission.units = [{ **unit_details, 'building_id' => '', 'unit_number' => '1A' }]
        submission.save!(validate: false)

        post :approve, params: { id: submission.id }

        expect(flash[:alert]).to include('Unit 1 needs a building')
        expect(submission.reload.status).to eq('awaiting_approval')
      end

      context 'with an unparsable ready date' do
        render_views

        it 'shows an unparsable ready date in the alert, escaped once on the page' do
          submission.units = [submission.units.first.merge('date_ready' => '<b>soon</b>')]
          submission.save!

          post :approve, params: { id: submission.id }

          expect(flash[:alert]).to include('is not a valid ready date')
          expect(flash[:alert]).to include('<b>soon</b>')
          expect(submission.reload.status).to eq('awaiting_approval')

          get :show, params: { id: submission.id }

          expect(response.body).to include("'&lt;b&gt;soon&lt;/b&gt;' is not a valid ready date")
          expect(response.body).not_to include('&amp;lt;')
        end
      end

      it 'names the attribute when a housing attribute is invalid' do
        allow(VacancySubmission).to receive(:visible_by).and_return(instance_double(ActiveRecord::Relation, find: submission))
        allow(submission).to receive(:approve!).and_raise(HousingAttributes::Apply::Invalid.new('Furniture <b>x</b> is retired'))

        post :approve, params: { id: submission.id }

        expect(response).to redirect_to(vacancy_submission_path(submission))
        expect(flash[:alert]).to include('Furniture')
        expect(flash[:alert]).to include('Furniture <b>x</b> is retired')
        expect(flash[:alert]).not_to include('unexpected error')
        expect(submission.reload.status).to eq('awaiting_approval')
      end

      it 'rescues an unexpected error and surfaces a generic alert instead of raising' do
        # The real approval path converts its domain failures into RecordInvalid, so
        # an arbitrary non-domain error (e.g. an infrastructure fault) can only be
        # produced with a stub. This is the one branch that needs a seam; the deeper
        # fix would be making #approve! injectable so we needn't stub the class.
        allow(VacancySubmission).to receive(:visible_by).and_return(instance_double(ActiveRecord::Relation, find: submission))
        allow(submission).to receive(:approve!).and_raise(StandardError.new('boom'))

        expect { post :approve, params: { id: submission.id } }.not_to raise_error
        expect(response).to redirect_to(vacancy_submission_path(submission))
        expect(flash[:alert]).to be_present
      end
    end
  end

  describe 'POST #return_submission' do
    let!(:submission) { create(:vacancy_submission, status: 'awaiting_approval') }

    it 'transitions status to return_changes_requested' do
      expect do
        post :return_submission, params: { id: submission.id, body: 'Please fix the address.' }
      end.to change { submission.reload.status }.to('return_changes_requested')
    end

    it 'creates a reviewer_note and a status_change note' do
      expect do
        post :return_submission, params: { id: submission.id, body: 'Fix it.' }
      end.to change(VacancySubmissionNote, :count).by(2)
      notes = submission.vacancy_submission_notes.chronological.map { |note| [note.note_type, note.body, note.user] }
      expect(notes).to eq([['reviewer_note', 'Fix it.', user], ['status_change', 'Returned for changes.', user]])
    end

    it 'notifies the submitter that changes were requested' do
      notifier = instance_double(VacancySubmissions::Notifier)
      allow(VacancySubmissions::Notifier).to receive(:new).and_return(notifier)
      expect(notifier).to receive(:notify_changes_requested!)

      post :return_submission, params: { id: submission.id, body: 'Fix it.' }
    end

    it 'does not notify when the body is blank' do
      expect(VacancySubmissions::Notifier).not_to receive(:new)

      post :return_submission, params: { id: submission.id, body: '' }
    end

    it 'redirects with alert when body is blank' do
      post :return_submission, params: { id: submission.id, body: '' }
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
      expect(submission.reload.status).to eq('awaiting_approval')
    end

    it 'asks for the note before refusing an active submission' do
      submission.update!(status: 'active')
      post :return_submission, params: { id: submission.id, body: '' }
      expect(flash[:alert]).to eq('Note is required when returning a submission.')
    end

    it 'redirects with alert when submission is active' do
      submission.update!(status: 'active')
      post :return_submission, params: { id: submission.id, body: 'Fix it.' }
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
    end

    context 'when user can only submit (not review)' do
      let(:submit_only_role) { create(:role, name: 'submit_only', can_add_vacancies: true) }

      before { user.roles = [submit_only_role] }

      it 'redirects with not authorized' do
        post :return_submission, params: { id: submission.id, body: 'Fix it.' }
        expect(response).to redirect_to(root_path)
      end
    end
  end

  describe 'POST #resubmit' do
    let!(:submission) { create(:vacancy_submission, :changes_requested) }

    it 'transitions status to awaiting_approval' do
      expect do
        post :resubmit, params: { id: submission.id }
      end.to change { submission.reload.status }.to('awaiting_approval')
    end

    it 'creates a status_change note' do
      expect do
        post :resubmit, params: { id: submission.id }
      end.to change(VacancySubmissionNote, :count).by(1)
      expect(submission.vacancy_submission_notes.sole).to have_attributes(note_type: 'status_change', body: 'Resubmitted for review.', user: user)
    end

    it 'redirects to the show page' do
      post :resubmit, params: { id: submission.id }
      expect(response).to redirect_to(vacancy_submission_path(submission))
    end

    it 'notifies reviewers that the submission was resubmitted' do
      notifier = instance_double(VacancySubmissions::Notifier)
      allow(VacancySubmissions::Notifier).to receive(:new).and_return(notifier)
      expect(notifier).to receive(:notify_resubmitted!)

      post :resubmit, params: { id: submission.id }
    end

    it 'redirects with alert when not resubmittable' do
      submission.update!(status: 'awaiting_approval')
      post :resubmit, params: { id: submission.id }
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to be_present
    end

    context 'when user lacks can_add_vacancies' do
      let(:review_only_role) { create(:role, name: 'review_only', can_review_vacancies: true) }

      before { user.roles = [review_only_role] }

      it 'redirects with not authorized' do
        post :resubmit, params: { id: submission.id }
        expect(response).to redirect_to(root_path)
      end
    end
  end

  describe 'a submission archived after the action loaded it' do
    let!(:submission) { create(:vacancy_submission, :changes_requested) }

    def archive_after(loader)
      allow(controller).to receive(loader).and_wrap_original do |original|
        original.call
        VacancySubmission.find(submission.id).archive!(user: user)
      end
    end

    def expect_refusal(verb)
      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to eq("This submission cannot be #{verb} in its current state.")
      expect(submission.reload.status).to eq('archived')
      expect(submission.vacancy_submission_notes.pluck(:body)).to eq(['Archived.'])
    end

    before { expect(VacancySubmissions::Notifier).not_to receive(:new) }

    it 'refuses approve' do
      archive_after(:load_submission)

      post :approve, params: { id: submission.id }

      expect_refusal('approved')
    end

    it 'refuses return for changes' do
      archive_after(:load_submission)

      post :return_submission, params: { id: submission.id, body: 'Fix it.' }

      expect_refusal('returned')
    end

    it 'refuses resubmit' do
      archive_after(:load_submission)

      post :resubmit, params: { id: submission.id }

      expect_refusal('resubmitted')
    end

    it 'refuses update and keeps the stored form data' do
      archive_after(:load_submission)
      stored = submission.draft_data
      unit = stored['units'].first

      patch :update, params: {
        id: submission.id,
        vacancy_submission: { program_id: stored['program_id'], sub_program_id: stored['sub_program_id'], units: { '0' => unit.merge('unit_number' => '9Z') } },
      }

      expect_refusal('edited')
      expect(submission.draft_data).to eq(stored)
    end
  end

  describe 'a draft submitted after the action loaded it' do
    let!(:draft) { create(:vacancy_submission, :draft, user: user) }

    it 'refuses Save Draft and keeps the submitted form data' do
      allow(controller).to receive(:load_submission).and_wrap_original do |original|
        original.call
        VacancySubmission.find(draft.id).submit!(user: user)
      end
      stored = draft.draft_data

      patch :update, params: {
        id: draft.id,
        commit: 'Save Draft',
        vacancy_submission: { program_id: stored['program_id'], sub_program_id: stored['sub_program_id'], units_posted: '1' },
      }

      expect(response).to redirect_to(vacancy_submission_path(draft))
      expect(flash[:alert]).to eq('This submission cannot be edited in its current state.')
      expect(draft.reload.status).to eq('awaiting_approval')
      expect(draft.draft_data).to eq(stored)
    end
  end

  describe 'a draft saved after the action loaded it' do
    let!(:draft) { create(:vacancy_submission, :draft, user: user) }

    it 'submits the units from that save when Submit Vacancy posts no units' do
      newer_units = draft.units.map { |unit| unit.merge('unit_number' => '2B') }
      allow(controller).to receive(:load_submission).and_wrap_original do |original|
        original.call
        VacancySubmission.find(draft.id).update!(draft_data: draft.draft_data.merge('units' => newer_units))
      end

      patch :update, params: {
        id: draft.id,
        commit: 'Submit Vacancy',
        vacancy_submission: { program_id: draft.program_id, sub_program_id: draft.sub_program_id },
      }

      draft.reload
      expect(draft.status).to eq('awaiting_approval')
      expect(draft.units.map { |unit| unit['unit_number'] }).to eq(['2B'])
    end
  end

  describe 'required housing attributes and placement on submitter actions' do
    render_views

    let(:program) { create(:program) }
    let(:building) { create(:building) }
    let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
    let(:above_group) { create(:housing_attribute_group, name: 'Above Group', vacancy_placement: 'above_details') }
    let(:below_group) { create(:housing_attribute_group, name: 'Below Group', vacancy_placement: 'below_details') }
    let(:subsidy) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Rental Subsidy Type', group: below_group) }
    let(:none_value) { subsidy.definition_values.find_by!(value: 'One') }
    let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rental Amount', group: below_group) }
    let(:submission) { create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program) }
    let(:unit_params) { { **unit_details, building_id: building.id, unit_number: '1A', housing_attribute_value_ids: [none_value.id] } }
    let(:submission_params) { { program_id: program.id, sub_program_id: sub_program.id, units: { '0' => unit_params } } }

    before do
      create(:housing_attribute_required_rule, definition: rent, trigger_definition: subsidy, trigger_value: none_value)
    end

    it 'enforces required attributes on create' do
      expect { post :create, params: { vacancy_submission: submission_params } }.not_to change(VacancySubmission, :count)
      expect(response.body).to include('Rental Amount is required')
    end

    it 'saves on create once the required attribute has text' do
      params = submission_params.deep_merge(units: { '0' => { housing_attribute_texts: { rent.id.to_s => '$900' } } })
      expect { post :create, params: { vacancy_submission: params } }.to change(VacancySubmission, :count).by(1)
    end

    it 'enforces required attributes on update' do
      patch :update, params: { id: submission.id, vacancy_submission: submission_params }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('Rental Amount is required')
    end

    it 'refuses to resubmit while a required attribute is missing' do
      submission.units = [submission.units.first.merge('housing_attributes' => [{ 'definition_id' => subsidy.id, 'definition_value_id' => none_value.id }])]
      submission.save!

      post :resubmit, params: { id: submission.id }

      expect(response).to redirect_to(vacancy_submission_path(submission))
      expect(flash[:alert]).to start_with('Could not resubmit:')
      expect(flash[:alert]).to include('Rental Amount is required')
      expect(flash[:alert]).not_to include('Validation failed')
      expect(submission.reload.status).to eq('return_changes_requested')
    end

    it 'does not enforce required attributes when a reviewer approves' do
      submission.update!(status: 'awaiting_approval')
      submission.units = [submission.units.first.merge('housing_attributes' => [{ 'definition_id' => subsidy.id, 'definition_value_id' => none_value.id }])]
      submission.save!

      post :approve, params: { id: submission.id }

      expect(flash[:alert]).to be_nil
      expect(submission.reload.status).to eq('active')
    end

    it 'orders read-only groups by placement around Unit Details' do
      above = create(:housing_attribute_definition, :applies_everywhere, name: 'Above Thing', group: above_group)
      below = create(:housing_attribute_definition, :applies_everywhere, name: 'Below Thing', group: below_group)
      shown = create(:vacancy_submission, the_program: program, the_sub_program: sub_program)
      shown.units = [shown.units.first.merge('housing_attributes' => [{ 'definition_id' => above.id }, { 'definition_id' => below.id }])]
      shown.save!

      get :show, params: { id: shown.id }

      text = Nokogiri::HTML(response.body).text
      expect(text.index('Above Thing')).to be < text.index('Date Ready')
      expect(text.index('Date Ready')).to be < text.index('Below Thing')
    end
  end

  describe 'age limit requirements' do
    render_views

    let!(:age_rules) do
      [:eighteen_plus, :twenty_five_plus, :age_greater_than_fifty, :age_greater_than_fifty_five, :age_greater_than_sixty, :age_greater_than_sixty_two].map { |factory| create(factory) }
    end
    let(:program) { create(:program) }
    let(:building) { create(:building) }
    let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
    let(:submission) { create(:vacancy_submission, :changes_requested, the_program: program, the_sub_program: sub_program) }
    let(:between_18_and_24) { [['Must', 'be Age greater than 18'], ["Can't", 'be Age greater than 25']] }
    let(:at_least_62) { [['Must', 'be at least 62 years old']] }

    # Unit pages name a rule by its alternate name when it has one.
    before { Rule.where(type: 'Rules::AgeGreaterThanSixtyTwo').update_all(alternate_name: 'be at least 62 years old') }

    def store_ages(*age_limits)
      units = age_limits.map.with_index do |age_limit, index|
        { **unit_details, 'uid' => "u#{index}", 'building_id' => building.id.to_s, 'unit_number' => "#{index}A", 'age_limit' => age_limit }
      end
      submission.update_column(:draft_data, submission.draft_data.merge('units' => units))
    end

    def request_form
      post :sub_program_section, params: { section: 'vacancy', sub_program_id: sub_program.id, vacancy_submission_id: submission.id }
    end

    def page
      Nokogiri::HTML(response.body)
    end

    # Nokogiri also searches inside <template>, which holds the card for an added unit.
    def form_cards
      page.css('[data-unit-entry]').reject { |card| card.ancestors('template').any? }
    end

    def show_card(number)
      page.css('.c-card').find { |card| card.at_css('> .c-card__header h2')&.text == "Unit #{number}" }
    end

    def blocks(card)
      card.css('[data-vacancy-unit-age-limit-target="requirements"]')
    end

    def visible_blocks(card)
      blocks(card).reject { |block| block.key?('hidden') }
    end

    def rows(node)
      node.css('tbody tr').map { |row| row.css('td').map { |cell| cell.text.squish } }
    end

    def shown_in_form(card)
      visible_blocks(card).map { |block| [block['data-age-limit'], rows(block)] }
    end

    it 'offers the age limits in order' do
      store_ages('N/A')

      request_form

      expect(form_cards.first.css('select[name="vacancy_submission[units][0][age_limit]"] option').map { |option| option['value'] }).to eq(['', 'N/A', '18-24', '50+', '55+', '62+'])
    end

    [true, false].each do |can_assign|
      it "shows the stored age's requirements on the form when can_assign_requirements is #{can_assign}" do
        user.roles = [create(:admin_role, can_assign_requirements: can_assign)]
        store_ages('18-24')

        request_form

        card = form_cards.first
        expect(shown_in_form(card)).to eq([['18-24', between_18_and_24]])
        expect(blocks(card).select { |block| block.key?('hidden') }.map { |block| block['data-age-limit'] }).to eq(['50+', '55+', '62+'])
        expect(visible_blocks(card).first.text).to include('Added at approval by the age limit')
        expect(blocks(card).css('input, select, textarea')).to be_empty
      end
    end

    it 'shows each unit the requirements for its own age' do
      store_ages('18-24', '62+')

      request_form

      expect(form_cards.map { |card| shown_in_form(card) }).to eq([[['18-24', between_18_and_24]], [['62+', at_least_62]]])
    end

    it 'loads the age limit rules in one query for all units' do
      store_ages('18-24', '62+')
      age_rule_selects = 0
      counter = ->(*, payload) { age_rule_selects += 1 if payload[:sql].match?(/FROM "rules" WHERE .*"rules"\."type" IN/) }

      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { request_form }

      expect(form_cards.map { |card| shown_in_form(card) }).to eq([[['18-24', between_18_and_24]], [['62+', at_least_62]]])
      expect(age_rule_selects).to eq(1)
    end

    it 'shows no requirements on the form for a blank or unknown stored age' do
      store_ages('', '99+', '62+')

      request_form

      expect(form_cards.map { |card| shown_in_form(card) }).to eq([[], [], [['62+', at_least_62]]])
    end

    it 'hides every requirements block in the card for an added unit' do
      store_ages('18-24')

      request_form

      template = page.at_css('template[data-unit-template]')
      expect(blocks(template).map { |block| [block['data-age-limit'], block.key?('hidden')] }).to eq([['18-24', true], ['50+', true], ['55+', true], ['62+', true]])
    end

    it 'marks up the select and one block per age that adds requirements for the Stimulus controller' do
      store_ages('N/A')

      request_form

      { '0' => form_cards.first, '__INDEX__' => page.at_css('template[data-unit-template]') }.each do |index, card|
        controller_element = card.at_css('[data-controller~="vacancy-unit-age-limit"]')
        expect(controller_element).to be_a(Nokogiri::XML::Element), "no controller element in card #{index}"
        select = controller_element.at_css(%(select[name="vacancy_submission[units][#{index}][age_limit]"]))
        expect(select['data-vacancy-unit-age-limit-target']).to eq('select')
        expect(blocks(controller_element).map { |block| block['data-age-limit'] }).to eq(select.css('option').map { |option| option['value'] } - ['', 'N/A'])

        live_region = controller_element.at_css('[aria-live="polite"]')
        expect(live_region).to be_a(Nokogiri::XML::Element), "no live region in card #{index}"
        expect(live_region.ancestors.to_a.unshift(live_region).select { |node| node.element? && node.key?('hidden') }).to be_empty
        expect(blocks(live_region)).to eq(blocks(controller_element))
      end
    end

    it 'leaves the age unselected and shows no requirements on the form for a stored 60+' do
      store_ages('60+')

      request_form

      options = form_cards.first.css('select[name="vacancy_submission[units][0][age_limit]"] option')
      expect(options.map { |option| option['value'] }).to eq(['', 'N/A', '18-24', '50+', '55+', '62+'])
      expect(options.select { |option| option.key?('selected') }).to be_empty
      expect(visible_blocks(form_cards.first)).to be_empty
    end

    it "shows the posted age's requirements after a refused save" do
      store_ages('18-24')
      unit = { **unit_details, 'age_limit' => '62+', uid: 'u0', building_id: building.id, unit_number: '0A', media_links: { '0' => { url: 'ftp://example.com/bath.jpg', label: 'Bath' } } }

      patch :update, params: { id: submission.id, vacancy_submission: { program_id: program.id, sub_program_id: sub_program.id, units_posted: '1', units: { '0' => unit } } }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(shown_in_form(form_cards.first)).to eq([['62+', at_least_62]])
    end

    it 'lists the requirements for 18-24 and for a stored 60+ on the show page, and none for N/A' do
      store_ages('18-24', '60+', 'N/A')

      get :show, params: { id: submission.id }

      expect([1, 2, 3].map { |number| rows(show_card(number).css('[data-age-limit-requirements]')) }).to eq([between_18_and_24, [['Must', 'be Age greater than 60']], []])
      expect(show_card(3).css('[data-age-limit-requirements]')).to be_empty
    end

    it 'shows no requirements on the show page for a blank or unknown stored age' do
      store_ages('', '99+', '62+')

      get :show, params: { id: submission.id }

      expect([1, 2, 3].map { |number| rows(show_card(number)) }).to eq([[], [], at_least_62])
    end

    it 'shows the configured half of 18-24 when the 25 rule is missing' do
      Rule.where(type: 'Rules::AgeGreaterThanTwentyFive').destroy_all
      store_ages('18-24')

      get :show, params: { id: submission.id }

      expect(response).to have_http_status(:ok)
      expect(rows(show_card(1))).to eq([['Must', 'be Age greater than 18']])
    end

    it 'shows the configured half of 18-24 on the form when the 25 rule is missing' do
      Rule.where(type: 'Rules::AgeGreaterThanTwentyFive').destroy_all
      store_ages('18-24')

      request_form

      expect(response).to have_http_status(:ok)
      expect(shown_in_form(form_cards.first)).to eq([['18-24', [['Must', 'be Age greater than 18']]]])
    end

    {
      ['awaiting_approval', nil] => 'Added at approval by the age limit',
      ['return_changes_requested', nil] => 'Added at approval by the age limit',
      ['archived', 'awaiting_approval'] => 'Added at approval by the age limit',
      ['active', nil] => 'Added by the age limit',
      ['archived', 'active'] => 'Added by the age limit',
    }.each do |(status, archived_from), label|
      it "labels the requirements of a #{status} submission (archived from #{archived_from.inspect}) \"#{label}\"" do
        store_ages('62+')
        submission.update_columns(status: status, archived_from_status: archived_from)

        get :show, params: { id: submission.id }

        expect(show_card(1).at_css('[data-age-limit-requirements] .vs-field-label').text.strip).to eq(label)
      end
    end
  end

  describe 'agency scoping' do
    let(:assigned_role) do
      create(
        :role,
        name: 'assigned vacancy staff',
        can_view_opportunities: true,
        can_add_vacancies: true,
        can_review_vacancies: true,
        can_view_assigned_programs: true,
      )
    end
    let(:own_program) { create(:program, name: 'Own Agency Program') }
    let(:other_program) { create(:program, name: 'Other Agency Program') }
    let(:other_sub_program) { create(:sub_program, program: other_program, program_type: 'Project-Based', building: create(:building)) }
    let!(:own_submission) { create(:vacancy_submission, :changes_requested, the_program: own_program) }
    let!(:other_submission) { create(:vacancy_submission, :changes_requested, the_program: other_program, the_sub_program: other_sub_program) }

    before do
      user.roles = [assigned_role]
      EntityViewPermission.create!(entity: own_program, agency: user.agency)
      EntityViewPermission.create!(entity: other_program, agency: create(:agency))
    end

    it 'lists only submissions for programs assigned to the user agency' do
      get :index, params: { status: 'all' }
      expect(assigns(:vacancy_submissions)).to contain_exactly(own_submission)
    end

    it 'lists every submission for a can_view_programs user' do
      user.roles = [admin_role]
      get :index, params: { status: 'all' }
      expect(assigns(:vacancy_submissions)).to contain_exactly(own_submission, other_submission)
    end

    context 'as a reviewer without program permissions' do
      let(:reviewer_role) { create(:role, name: 'agency reviewer', can_view_opportunities: true, can_review_vacancies: true) }
      let!(:agency_mate_submission) do
        create(:vacancy_submission, :changes_requested, the_program: other_program, the_sub_program: other_sub_program, user: create(:user, agency: user.agency))
      end

      before { user.roles = [reviewer_role] }

      it 'lists only submissions made by users at the reviewer agency' do
        get :index, params: { status: 'all' }
        expect(assigns(:vacancy_submissions)).to contain_exactly(agency_mate_submission)
      end

      it 'shows a submission made by a user at the reviewer agency' do
        get :show, params: { id: agency_mate_submission.id }
        expect(response).to have_http_status(:ok)
      end

      it 'does not show another agency submission to the reviewer' do
        expect { get :show, params: { id: other_submission.id } }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context 'with rendered views' do
      render_views

      it 'offers only the user agency programs in the index program filter' do
        get :index
        expect(response.body).to include('Own Agency Program')
        expect(response.body).not_to include('Other Agency Program')
      end

      it 'offers only the user agency programs on the new submission form' do
        get :new
        expect(response.body).to include('Own Agency Program')
        expect(response.body).not_to include('Other Agency Program')
      end
    end

    it 'shows a submission for an assigned program' do
      get :show, params: { id: own_submission.id }
      expect(response).to have_http_status(:ok)
    end

    it 'does not show a submission for another agency program' do
      expect { get :show, params: { id: other_submission.id } }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'does not open another agency submission for editing' do
      expect { get :edit, params: { id: other_submission.id } }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'does not approve another agency submission' do
      expect { post :approve, params: { id: other_submission.id } }.to raise_error(ActiveRecord::RecordNotFound)
      expect(other_submission.reload.status).to eq('return_changes_requested')
    end

    it 'rejects creating a submission for another agency program' do
      params = {
        vacancy_submission: {
          program_id: other_program.id,
          sub_program_id: other_sub_program.id,
          units: { '0' => { **unit_details, building_id: other_sub_program.building_id, unit_number: '1A' } },
        },
      }

      expect { post :create, params: params }.not_to change(VacancySubmission, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'rejects moving a submission to another agency program' do
      params = {
        id: own_submission.id,
        vacancy_submission: {
          program_id: other_program.id,
          sub_program_id: other_sub_program.id,
          units: { '0' => { **unit_details, building_id: other_sub_program.building_id, unit_number: '1A' } },
        },
      }

      patch :update, params: params

      expect(response).to have_http_status(:unprocessable_entity)
      expect(own_submission.reload.program_id).to eq(own_program.id)
    end

    it 'does not render sections for another agency sub-program' do
      expect do
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: other_sub_program.id }
      end.to raise_error(ActiveRecord::RecordNotFound)
    end

    context 'when editing a saved submission for a program the user cannot access' do
      let(:reviewer_submitter_role) do
        create(
          :role,
          name: 'agency reviewer submitter',
          can_view_opportunities: true,
          can_add_vacancies: true,
          can_review_vacancies: true,
        )
      end
      let(:new_building) { create(:building) }
      let!(:sibling_sub_program) { create(:sub_program, program: other_program, program_type: 'Project-Based', building: create(:building)) }
      let!(:agency_mate_submission) do
        create(:vacancy_submission, :changes_requested, the_program: other_program, the_sub_program: other_sub_program, user: create(:user, agency: user.agency))
      end

      before { user.roles = [reviewer_submitter_role] }

      def update_params(sub_program)
        {
          id: agency_mate_submission.id,
          vacancy_submission: {
            program_id: other_program.id,
            sub_program_id: sub_program.id,
            units: { '0' => { **unit_details, building_id: new_building.id, unit_number: '2B' } },
          },
        }
      end

      it 'offers only the saved program and sub-program on the edit form' do
        get :edit, params: { id: agency_mate_submission.id }

        expect(assigns(:programs)).to contain_exactly(other_program)
        expect(assigns(:programs_data).flat_map { |p| p[:sub_programs].pluck(:id) }).to contain_exactly(other_sub_program.id)
      end

      it 'offers the saved sub-program on the edit form after it is closed' do
        other_sub_program.update!(closed: true)

        get :edit, params: { id: agency_mate_submission.id }

        expect(assigns(:programs_data).flat_map { |p| p[:sub_programs].pluck(:id) }).to contain_exactly(other_sub_program.id)
      end

      it 'saves changes that keep the saved program and sub-program' do
        patch :update, params: update_params(other_sub_program)

        expect(response).to redirect_to(vacancy_submission_path(agency_mate_submission))
        expect(agency_mate_submission.reload.draft_data['units'][0]['building_id'].to_i).to eq(new_building.id)
      end

      it 'rejects switching to a different sub-program of the saved program' do
        patch :update, params: update_params(sibling_sub_program)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(agency_mate_submission.reload.sub_program_id).to eq(other_sub_program.id)
      end

      it 'renders sections for the saved sub-program' do
        post :sub_program_section, params: { section: 'vacancy', sub_program_id: other_sub_program.id, vacancy_submission_id: agency_mate_submission.id }
        expect(response).to have_http_status(:ok)
      end

      it 'does not render sections for a different sub-program of the saved program' do
        expect do
          post :sub_program_section, params: { section: 'vacancy', sub_program_id: sibling_sub_program.id, vacancy_submission_id: agency_mate_submission.id }
        end.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end
end
