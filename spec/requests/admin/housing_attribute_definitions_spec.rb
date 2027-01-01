###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin::HousingAttributeDefinitions', type: :request do
  let!(:admin_role) { create(:admin_role, can_manage_config: true) }
  let!(:admin) { create(:user) }
  let!(:route) { create(:default_route) }
  let(:page) { Nokogiri::HTML(response.body) }
  let(:unit_group) { create(:housing_attribute_group, name: 'Unit') }
  let(:amenities) { create(:housing_attribute_group, name: 'Amenities', sort_order: 20) }
  let(:funding_group) { create(:housing_attribute_group, name: 'Funding', sort_order: 10) }

  def response_page
    Nokogiri::HTML(response.body)
  end

  def applicability_pairs(definition)
    definition.applicabilities.reload.map { |row| [row.field, row.value] }
  end

  def applicability_selected(field)
    response_page.css("select[name='housing_attribute_definition[applicabilities][#{field}][]'] option[selected]").map { _1['value'] }
  end

  context 'without can_manage_config' do
    let!(:limited_user) { create(:user) }
    let!(:definition) { create(:housing_attribute_definition, name: 'Original', group: amenities) }

    before do
      limited_user.roles << create(:role, name: 'limited')
      sign_in limited_user
    end

    it 'redirects to root from index' do
      get admin_housing_attribute_definitions_path
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from new' do
      get new_admin_housing_attribute_definition_path
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from create without creating a definition' do
      expect do
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Sneaky', group_id: amenities.id, value_type: 'none' } }
      end.not_to change(HousingAttributeDefinition, :count)
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from edit' do
      get edit_admin_housing_attribute_definition_path(definition)
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from update without changing the definition' do
      patch admin_housing_attribute_definition_path(definition), params: {
        housing_attribute_definition: { name: 'Changed', applicabilities: { program_type: ['Project-Based'] } },
      }
      expect(definition.reload.name).to eq('Original')
      expect(definition.applicabilities).to be_empty
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from destroy and keeps the definition' do
      delete admin_housing_attribute_definition_path(definition)
      expect(response).to redirect_to(root_path)
      expect(HousingAttributeDefinition.find_by(id: definition.id)).to eq(definition)
    end

    it 'redirects to root from usage without listing records' do
      create(:housing_attribute, housingable: create(:unit, name: 'Secret Unit', building: create(:building)), definition: definition)
      get usage_admin_housing_attribute_definition_path(definition)
      expect(response).to redirect_to(root_path)
    end
  end

  context 'with can_manage_config' do
    before do
      admin.roles << admin_role
      sign_in admin
    end

    it 'links to the Groups page from the index and the form' do
      get admin_housing_attribute_definitions_path
      expect(response_page.at_css("a[href='#{admin_housing_attribute_groups_path}']").text.strip).to eq('Manage groups')

      get new_admin_housing_attribute_definition_path
      expect(response_page.at_css("a[href='#{admin_housing_attribute_groups_path}']")).not_to be_nil
    end

    it 'marks Sort order required and keeps the submit label as the disable-with text' do
      get new_admin_housing_attribute_definition_path
      submit = response_page.at_css('input[type=submit]')

      expect([submit['value'], submit['data-disable-with']]).to eq(['Create Housing Attribute', 'Create Housing Attribute'])
      expect(response_page.at_css('.housing_attribute_definition_sort_order label').text).to include('*')
    end

    it 'renders the values section hidden for a new attribute, and only for list types on edit' do
      get new_admin_housing_attribute_definition_path
      expect(response_page.at_css('#housing-attribute-values-section')['class']).to include('d-none')

      none = create(:housing_attribute_definition, name: 'Plain', group: unit_group)
      get edit_admin_housing_attribute_definition_path(none)
      expect(response_page.at_css('#housing-attribute-values-section')).to be_nil

      listed = create(:housing_attribute_definition, :with_values, name: 'Listed', group: unit_group)
      get edit_admin_housing_attribute_definition_path(listed)
      expect(response_page.at_css('#housing-attribute-values-section')).not_to be_nil
      expect(response_page.text).to include('Deactivate a value to stop offering it.')
    end

    describe 'Vacancy Submissions section' do
      let!(:subsidy) { create(:housing_attribute_definition, name: 'Rental Subsidy Type', group: unit_group, value_type: 'list') }
      let!(:none_value) { create(:housing_attribute_definition_value, definition: subsidy, value: 'None') }
      let!(:section_8) { create(:housing_attribute_definition_value, definition: subsidy, value: 'Section 8') }
      let!(:amount) { create(:housing_attribute_definition, :free_text, name: 'Rental Amount', group: unit_group) }
      let(:other_route) { create(:provider_route) }

      def rules_of(definition)
        definition.required_when_rules.reload.map do |rule|
          [rule.match_route_ids, rule.program_types, rule.building_ids, rule.trigger_definition_id, rule.trigger_value_id]
        end
      end

      def patch_rules(definition, rules, extra = {})
        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: { required_when_rules_posted: '1', required_when_rules: rules }.merge(extra),
        }
      end

      def route_select(index)
        page.at_css("select[name='housing_attribute_definition[required_when_rules][#{index}][match_route_ids][]']")
      end

      it 'saves a building applicability' do
        building = create(:building)
        patch admin_housing_attribute_definition_path(amount), params: { housing_attribute_definition: { applicabilities: { building_id: [building.id.to_s] } } }

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(amount.applicabilities.where(field: 'building_id').pluck(:value)).to eq([building.id.to_s])
      end

      it 'offers every building under Applicability, with the current one selected' do
        building = create(:building, name: 'Elm House')
        create(:building, name: 'Oak House')
        create(:housing_attribute_applicability, definition: amount, field: 'building_id', value: building.id.to_s)
        get edit_admin_housing_attribute_definition_path(amount)

        select = page.at_css("select.select2[multiple][name='housing_attribute_definition[applicabilities][building_id][]']")
        expect(select.css('option').map(&:text)).to eq(['Elm House', 'Oak House'])
        expect(select.css('option[selected]').map(&:text)).to eq(['Elm House'])
        expect(page.css('h2').map { _1.text.strip }).to include('Vacancy Submissions')
        expect(page.css('h3').map { _1.text.strip }).to include('Applicability', 'Required when')
      end

      it 'saves a required when rule' do
        create(:housing_attribute_applicability, definition: amount, field: 'match_route_id', value: route.id.to_s)
        building = create(:building)
        patch_rules(amount, { '0' => {
                      match_route_ids: ['', route.id.to_s], program_types: [''], building_ids: [building.id.to_s],
                      trigger_definition_id: subsidy.id.to_s, trigger_value_id: none_value.id.to_s
                    } })

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(rules_of(amount)).to eq([[[route.id.to_s], [], [building.id.to_s], subsidy.id, none_value.id]])
      end

      it 'keeps rules when the section is not posted' do
        create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based'])
        patch admin_housing_attribute_definition_path(amount), params: { housing_attribute_definition: { name: 'Rental Amount Due' } }

        expect(amount.reload.name).to eq('Rental Amount Due')
        expect(rules_of(amount)).to eq([[[], ['Project-Based'], [], nil, nil]])
      end

      it 'clears the rules when the section is posted empty' do
        create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based'])
        patch admin_housing_attribute_definition_path(amount), params: { housing_attribute_definition: { required_when_rules_posted: '1' } }

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(amount.required_when_rules.reload).to be_empty
      end

      it 'saves rules on create, after the definition exists' do
        expect do
          post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: {
            name: 'Deposit', group_id: unit_group.id, value_type: 'text', required_when_rules_posted: '1',
            required_when_rules: { '0' => { program_types: ['Project-Based'] } }
          } }
        end.to change(HousingAttributeRequiredRule, :count).by(1)

        expect(HousingAttributeDefinition.find_by!(name: 'Deposit').required_when_rules.first.program_types).to eq(['Project-Based'])
      end

      it 're-renders the posted rule with its error' do
        create(:housing_attribute_applicability, definition: amount, field: 'match_route_id', value: route.id.to_s)
        stored = create(:housing_attribute_required_rule, definition: amount, match_route_ids: [route.id.to_s])
        other_route
        patch_rules(amount, { '0' => { match_route_ids: [other_route.id.to_s] } }, applicabilities: { match_route_id: [route.id.to_s], program_type: ['Project-Based'] })

        expect(response).to have_http_status(:ok)
        expect(page.text).to include("Required when rule 1: #{other_route.title} is not in Applicability")
        expect(route_select(0).css('option[selected]').map { _1['value'] }).to eq([other_route.id.to_s])
        expect(applicability_pairs(amount)).to eq([['match_route_id', route.id.to_s]])
        expect(amount.required_when_rules.reload.map(&:id)).to eq([stored.id])
      end

      it 're-renders posted rule rows with position indexes' do
        patch_rules(amount, { '999' => { match_route_ids: [other_route.id.to_s, 'bad'] } })

        expect(response).to have_http_status(:ok)
        expect(route_select(0).css('option[selected]').map { _1['value'] }).to eq([other_route.id.to_s])
        expect(page.css("select[name*='[required_when_rules][999]']")).to be_empty
      end

      it 'shows no Required when section for a value-less attribute' do
        plain = create(:housing_attribute_definition, name: 'Plain', group: unit_group)
        get edit_admin_housing_attribute_definition_path(plain)
        expect(response.body).not_to include('Required when')

        get edit_admin_housing_attribute_definition_path(subsidy)
        expect(response.body).to include('Vacancy Submissions')
        expect(response.body).to include('Required when')
      end

      it 'renders the new-rule template with the rule index placeholder in every field name' do
        get edit_admin_housing_attribute_definition_path(amount)

        template = Nokogiri::HTML(page.at_css('template#housing-attribute-rule-template').inner_html)
        names = template.css('select, input').map { _1['name'] }.compact
        expect(names).to include('housing_attribute_definition[required_when_rules][__RULE_INDEX__][match_route_ids][]',
                                 'housing_attribute_definition[required_when_rules][__RULE_INDEX__][trigger_definition_id]')
        expect(names.grep_v(/__RULE_INDEX__/)).to be_empty
        expect(page.at_css("input[type=hidden][name='housing_attribute_definition[required_when_rules_posted]'][value='1']")).not_to be_nil
      end

      it 'offers other active attributes as triggers, plus a retired current trigger, and tags values with their attribute' do
        retired = create(:housing_attribute_definition, :inactive, name: 'Old Trigger', group: unit_group)
        create(:housing_attribute_definition, :inactive, name: 'Unrelated Retired', group: unit_group)
        retired_value = create(:housing_attribute_definition_value, definition: subsidy, value: 'Voucher', active: false)
        create(:housing_attribute_required_rule, definition: amount, trigger_definition: retired)
        get edit_admin_housing_attribute_definition_path(amount)

        row_select = ->(field) { page.at_css("select[name='housing_attribute_definition[required_when_rules][0][#{field}]']") }
        trigger_labels = row_select.call('trigger_definition_id').css('option').map(&:text)
        expect(trigger_labels).to include('Any time', 'Rental Subsidy Type', 'Old Trigger (retired)')
        expect(trigger_labels).not_to include('Rental Amount', 'Unrelated Retired')
        value_options = row_select.call('trigger_value_id').css('option')
        expect(value_options.first.text).to eq('Any value')
        tagged = value_options.to_h { [_1.text, _1['data-definition-id']] }
        expect(tagged).to include('None' => subsidy.id.to_s, 'Section 8' => subsidy.id.to_s, 'Voucher (retired)' => subsidy.id.to_s)
        expect(retired_value.reload.active).to be(false)
      end

      it 'ignores a definition_id posted in a rule row' do
        patch_rules(amount, { '0' => { program_types: ['Project-Based'], definition_id: subsidy.id.to_s } })

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(amount.required_when_rules.reload.size).to eq(1)
        expect(subsidy.required_when_rules.reload).to be_empty
      end

      it 'ignores a hash posted as a rule array' do
        patch_rules(amount, { '0' => { match_route_ids: { 'x' => route.id.to_s }, program_types: ['Project-Based'] } })

        expect(response).to have_http_status(:found)
        expect(rules_of(amount)).to eq([[[], ['Project-Based'], [], nil, nil]])
      end

      it 're-renders when a rule names a deleted attribute' do
        create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based'])
        subsidy.destroy
        patch_rules(amount, { '0' => { program_types: ['Tenant-Based'], trigger_definition_id: subsidy.id.to_s } })

        expect(response).to have_http_status(:ok)
        expect(page.text).to include('must be an existing attribute')
        expect(rules_of(amount)).to eq([[[], ['Project-Based'], [], nil, nil]])
      end

      it 're-renders when a rule trigger is not an id' do
        patch_rules(amount, { '0' => { program_types: ['Tenant-Based'], trigger_definition_id: 'abc' } })

        expect(response).to have_http_status(:ok)
        expect(amount.required_when_rules.reload).to be_empty
      end

      it 'rejects an empty rule and leaves existing rules unchanged' do
        create(:housing_attribute_required_rule, definition: amount, program_types: ['Project-Based'])
        patch_rules(amount, { '0' => { match_route_ids: [''] } })

        expect(response).to have_http_status(:ok)
        expect(page.text).to include('Required when rule 1: choose at least one match route, program type, building or attribute')
        expect(rules_of(amount)).to eq([[[], ['Project-Based'], [], nil, nil]])
      end

      it 'escapes names in the Required when section and its error' do
        create(:housing_attribute_definition, :free_text, name: '<b>x</b>', group: unit_group)
        allowed = create(:building, name: 'Allowed')
        outside = create(:building, name: '<i>outside</i>')
        create(:housing_attribute_applicability, definition: amount, field: 'building_id', value: allowed.id.to_s)
        patch_rules(amount, { '0' => { building_ids: [outside.id.to_s] } }, applicabilities: { building_id: [allowed.id.to_s] })

        expect(response.body).to include('Required when rule 1: &lt;i&gt;outside&lt;/i&gt; is not in Applicability')
        expect(response.body).to include('&lt;b&gt;x&lt;/b&gt;')
        expect(response.body).not_to include('<b>x</b>')
        expect(response.body).not_to include('<i>outside</i>')
      end

      it 'renders a markup-bearing list value escaped and adds no script to the rules section' do
        create(:housing_attribute_definition_value, definition: subsidy, value: '<u>V</u>')
        get edit_admin_housing_attribute_definition_path(amount)

        labels = page.css('#housing-attribute-rules-section option[data-definition-id]').map(&:text)
        expect(labels).to include('<u>V</u>')
        expect(response.body).to include('&lt;u&gt;V&lt;/u&gt;')
        expect(response.body).not_to include('<u>V</u>')
        expect(page.css('#housing-attribute-rules-section script')).to be_empty
      end

      it 'refuses to delete an attribute used as a trigger' do
        create(:housing_attribute_required_rule, definition: amount, trigger_definition: subsidy)
        delete admin_housing_attribute_definition_path(subsidy)

        expect(response).to redirect_to(edit_admin_housing_attribute_definition_path(subsidy))
        expect(flash[:alert]).to eq('This attribute is used in a Required when rule on Rental Amount, so it cannot be deleted.')
        expect(HousingAttributeDefinition.find_by(id: subsidy.id)).to eq(subsidy)
      end
    end

    describe 'DELETE destroy' do
      let!(:definition) { create(:housing_attribute_definition, name: 'Rent', group: unit_group) }
      let(:in_use_message) { 'This attribute is still held by a building, unit (including deleted units) or vacancy submission, so it cannot be deleted.' }

      it 'deletes an unused attribute, after which its name can be reused' do
        delete admin_housing_attribute_definition_path(definition)

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(flash[:notice]).to eq('Housing attribute deleted.')
        expect(HousingAttributeDefinition.find_by(id: definition.id)).to be_nil

        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'rent', group_id: unit_group.id, value_type: 'text' } }
        expect(HousingAttributeDefinition.find_by!(name: 'rent').value_type).to eq('text')
      end

      it 'refuses an attribute in use and says why' do
        create(:housing_attribute, housingable: create(:unit, building: create(:building)), definition: definition)
        delete admin_housing_attribute_definition_path(definition)

        expect(response).to redirect_to(edit_admin_housing_attribute_definition_path(definition))
        expect(flash[:alert]).to eq(in_use_message)
        expect(HousingAttributeDefinition.find_by(id: definition.id)).to eq(definition)
      end

      it 'refuses an attribute held only by a deleted unit' do
        unit = create(:unit, building: create(:building))
        create(:housing_attribute, housingable: unit, definition: definition)
        unit.destroy
        delete admin_housing_attribute_definition_path(definition)

        expect(flash[:alert]).to eq(in_use_message)
        expect(HousingAttributeDefinition.find_by(id: definition.id)).to eq(definition)
      end

      it 'offers Delete on the edit page only while unused, and explains why otherwise' do
        delete_form = "form[action='#{admin_housing_attribute_definition_path(definition)}'] input[name='_method'][value='delete']"
        get edit_admin_housing_attribute_definition_path(definition)
        expect(response_page.at_css(delete_form)).not_to be_nil

        create(:housing_attribute, housingable: create(:unit, building: create(:building)), definition: definition)
        get edit_admin_housing_attribute_definition_path(definition)
        expect(response_page.at_css(delete_form)).to be_nil
        expect(response_page.text).to include(in_use_message)
      end
    end

    describe 'GET index' do
      it 'lists definitions under their group headings in order, with usage counts' do
        funding = create(:housing_attribute_definition, name: 'Voucher Source', group: funding_group, sort_order: 1)
        amenity = create(:housing_attribute_definition, name: 'Dishwasher', group: amenities, sort_order: 2)
        unused = create(:housing_attribute_definition, name: 'Unused Thing', group: amenities, sort_order: 3)
        building = create(:building)
        create(:housing_attribute, housingable: building, definition: amenity)
        create(:housing_attribute, housingable: create(:unit, building: building), definition: amenity)
        create(:housing_attribute, housingable: building, definition: funding)
        valued = create(:housing_attribute_definition, :with_values, name: 'Utilities', group: amenities, sort_order: 4)
        shared_unit = create(:unit, building: building)
        valued.definition_values.each { |value| create(:housing_attribute, housingable: shared_unit, definition: valued, definition_value: value) }

        get admin_housing_attribute_definitions_path

        body = response.body
        expect(body.index('Funding')).to be < body.index('Amenities')
        expect(body.index('Voucher Source')).to be < body.index('Dishwasher')
        usage_text = lambda do |definition|
          Nokogiri::HTML(body).css('tbody tr').find { |row| row.at_css("a[href='#{edit_admin_housing_attribute_definition_path(definition)}']") }.
            at_css("a[href='#{usage_admin_housing_attribute_definition_path(definition)}']").text
        end
        expect(usage_text.call(amenity)).to eq('2')
        expect(usage_text.call(unused)).to eq('0')
        expect(usage_text.call(valued)).to eq('1')
      end

      it 'escapes HTML in definition and group names' do
        create(:housing_attribute_definition, name: '<script>alert(1)</script>', group: create(:housing_attribute_group, name: '<b>Grp</b>'))

        get admin_housing_attribute_definitions_path

        expect(response.body).not_to include('<script>alert(1)</script>')
        expect(response.body).not_to include('<b>Grp</b>')
        expect(response.body).to include('&lt;script&gt;alert(1)&lt;/script&gt;')
      end
    end

    describe 'GET edit' do
      it 'escapes HTML in definition, value and group names' do
        definition = create(:housing_attribute_definition, name: '<script>alert(1)</script>', group: create(:housing_attribute_group, name: '<b>Grp</b>'), value_type: 'list')
        create(:housing_attribute_definition_value, definition: definition, value: '<img src=x onerror=alert(2)>')

        get edit_admin_housing_attribute_definition_path(definition)

        expect(response.body).not_to include('<script>alert(1)</script>')
        expect(response.body).not_to include('<b>Grp</b>')
        expect(response.body).not_to include('<img src=x onerror=alert(2)>')
        expect(response.body).to include('&lt;img src=x onerror=alert(2)&gt;')
      end
    end

    describe 'form inputs' do
      it 'renders Match routes and Program types as select2 multi-selects that post a blank when cleared' do
        definition = create(:housing_attribute_definition)
        create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')
        get edit_admin_housing_attribute_definition_path(definition)

        name = 'housing_attribute_definition[applicabilities][program_type][]'
        select = page.at_css("select.select2[multiple][name='#{name}']")
        expect(select.css('option[selected]').map { _1['value'] }).to eq(['Project-Based'])
        expect(page.css("input[type=hidden][name='#{name}']").map { _1['value'] }).to eq([''])
        expect(response.body).to include("new App.Form.Select2Input('#{select['id']}')")
      end

      it 'renders each value row Active checkbox with its own id, label and unchecked hidden field' do
        definition = create(:housing_attribute_definition, :with_values)
        get edit_admin_housing_attribute_definition_path(definition)

        boxes = page.css('#housing-attribute-values .c-checkbox input[type=checkbox][name$="[active]"]')
        expect(boxes.size).to eq(2)
        expect(boxes.map { _1['id'] }.uniq.size).to eq(2)
        boxes.each do |box|
          expect(page.at_css("label[for='#{box['id']}'] .visually-hidden").text).to eq('Active')
          expect(page.at_css("input[type=hidden][name='#{box['name']}'][value='0']")).not_to be_nil
        end
      end

      it 'renders each value as one row of Value, Sort order and Active under a single header' do
        definition = create(:housing_attribute_definition, :with_values)
        get edit_admin_housing_attribute_definition_path(definition)

        rows = page.css('#housing-attribute-values .jValueRow')
        expect(rows.size).to eq(2)
        rows.each do |row|
          expect(row.css('input[name$="[value]"], input[name$="[sort_order]"], input[type=checkbox][name$="[active]"]').size).to eq(3)
          expect(row.css('label').map { _1.text.strip }).not_to include('Value', 'Sort order')
        end
        template_row = Nokogiri::HTML(page.at_css('#housing-attribute-value-template').inner_html).at_css('.jValueRow')
        # value, sort_order, Active's unchecked hidden field, Active checkbox
        expect(template_row.css('input[name*="[NEW_INDEX]"]').size).to eq(4)
        # PrettyBooleanInput lower-cases the placeholder in the id and label `for`.
        active_box = template_row.at_css('input[type=checkbox][name$="[active]"]')
        expect(active_box['id']).to include('new_index')
        expect(template_row.at_css("label[for='#{active_box['id']}']")).not_to be_nil
      end

      it 'renders Active as a fancy checkbox and Type as a select2 with the three type labels' do
        get new_admin_housing_attribute_definition_path

        expect(page.at_css(".c-checkbox input[type=checkbox][name='housing_attribute_definition[active]']")).not_to be_nil
        type_select = page.at_css("select.select2[name='housing_attribute_definition[value_type]']")
        expect(type_select.css('option').map(&:text)).to eq(['No value', 'List of values', 'Free text'])
      end
    end

    describe 'value sort order' do
      let(:heating) { create(:housing_attribute_definition, :with_values, name: 'Heating', group: unit_group) }
      let(:value) { heating.definition_values.find_by!(value: 'One') }

      {
        '' => 'be blank',
        '3000000000' => 'must be less than or equal to 1000000',
        '-5' => 'must be greater than or equal to 0',
        'abc' => 'is not a number',
      }.each do |sort_order, message|
        it "re-renders the form with an error when it is #{sort_order.inspect}" do
          patch admin_housing_attribute_definition_path(heating), params: {
            housing_attribute_definition: { name: 'Heat source', definition_values_attributes: { '0' => { id: value.id, value: 'One', sort_order: sort_order } } },
          }

          expect(response).to have_http_status(:ok)
          expect(response.body).to include(message)
          expect(page.at_css('input[name="housing_attribute_definition[name]"]')['value']).to eq('Heat source')
          expect([heating.reload.name, value.reload.sort_order]).to eq(['Heating', 1])
        end
      end
    end

    describe 'program type choices' do
      let(:with_buildings) { ['Project-Based', 'Sponsor-Based-With-Site', 'Set-Aside'] }

      def offered(select_name)
        page.at_css("select[name='#{select_name}']").css('option').map { |option| option['value'] }
      end

      it 'offers only types that have buildings' do
        get new_admin_housing_attribute_definition_path

        expect(offered('housing_attribute_definition[applicabilities][program_type][]')).to match_array(with_buildings)
      end

      it 'keeps offering types already chosen under Applicability or Required when' do
        definition = create(:housing_attribute_definition, :free_text, name: 'Rent', group: unit_group)
        definition.sync_applicabilities!('program_type' => ['Navigation'])
        create(:housing_attribute_required_rule, definition: definition, program_types: ['Tenant-Based'])
        get edit_admin_housing_attribute_definition_path(definition)

        expect(offered('housing_attribute_definition[applicabilities][program_type][]')).to match_array(with_buildings + ['Navigation', 'Tenant-Based'])
      end
    end

    describe 'hint' do
      let(:hint_param) { 'housing_attribute_definition[hint]' }

      it 'saves a hint on create and update' do
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Other', group_id: unit_group.id, value_type: 'text', hint: 'Describe the other feature' } }
        created = HousingAttributeDefinition.find_by!(name: 'Other')

        expect(created.hint).to eq('Describe the other feature')

        patch admin_housing_attribute_definition_path(created), params: { housing_attribute_definition: { hint: '' } }

        expect(created.reload.hint).to be_nil
      end

      it 'records a version holding the previous hint' do
        PaperTrail.enabled = true
        definition = create(:housing_attribute_definition, group: unit_group, hint: 'Old hint')

        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { hint: 'New hint' } }

        version = PaperTrail::Version.where(item_type: 'HousingAttributeDefinition', item_id: definition.id, event: 'update').last
        expect(version.whodunnit).to eq(admin.id.to_s)
        expect([version.reify.hint, definition.reload.hint]).to eq(['Old hint', 'New hint'])
      ensure
        PaperTrail.enabled = false
      end

      it 're-renders the form with the error when the hint is too long' do
        definition = create(:housing_attribute_definition, group: unit_group, hint: 'Keep me')

        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { hint: 'a' * 501 } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include('is too long')
        expect(definition.reload.hint).to eq('Keep me')
      end

      it 'renders the hint field with its help text and escapes a stored hint' do
        definition = create(:housing_attribute_definition, group: unit_group, hint: '<b>bold</b>')

        get edit_admin_housing_attribute_definition_path(definition)

        expect(response.body).to include('&lt;b&gt;bold&lt;/b&gt;')
        expect(response.body).not_to include('<b>bold</b>')
        input = page.at_css("input[name=\"#{hint_param}\"]")
        expect([input['maxlength'], input['value']]).to eq([HousingAttributeDefinition::HINT_MAX_LENGTH.to_s, '<b>bold</b>'])
        expect(response.body).to include("One line, up to #{HousingAttributeDefinition::HINT_MAX_LENGTH} characters. Shown under the field on vacancy submissions. Do not enter client information.")
      end
    end

    describe 'GET new applicability' do
      it 'preselects the active match routes and nothing else' do
        inactive = create(:provider_route, active: false)

        get new_admin_housing_attribute_definition_path

        offered = response_page.css("select[name='housing_attribute_definition[applicabilities][match_route_id][]'] option").map { _1['value'] }
        expect(offered).to include(route.id.to_s, inactive.id.to_s)
        expect(applicability_selected('match_route_id')).to eq([route.id.to_s])
        expect(applicability_selected('program_type')).to eq([])
        expect(applicability_selected('building_id')).to eq([])
      end

      it 'selects no route on the edit form of an attribute with nothing chosen' do
        get edit_admin_housing_attribute_definition_path(create(:housing_attribute_definition, group: unit_group))

        expect(applicability_selected('match_route_id')).to eq([])
      end

      it 'keeps every route cleared when a new attribute posted with none fails to save' do
        post admin_housing_attribute_definitions_path, params: {
          housing_attribute_definition: { name: '', group_id: unit_group.id, value_type: 'none', applicabilities: { match_route_id: [''] } },
        }

        expect(response).to render_template(:new)
        expect(applicability_selected('match_route_id')).to eq([])
      end
    end

    describe 'allow multiple values' do
      let(:checkbox_name) { 'housing_attribute_definition[allow_multiple]' }
      let(:heating) { create(:housing_attribute_definition, :with_values, :allow_multiple, name: 'Heating', group: unit_group) }

      it 'saves the choice on create' do
        post admin_housing_attribute_definitions_path, params: {
          housing_attribute_definition: {
            name: 'Pets', group_id: unit_group.id, value_type: 'list', active: '1', allow_multiple: '1',
            definition_values_attributes: { '1' => { value: 'Cat', sort_order: 0, active: '1' } }
          },
        }

        expect(HousingAttributeDefinition.find_by!(name: 'Pets').allow_multiple).to be(true)
      end

      it 'offers the checkbox on a list attribute and not on a free-text one' do
        get edit_admin_housing_attribute_definition_path(heating)
        expect(response_page.at_css("input[type=checkbox][name='#{checkbox_name}']")['checked']).to eq('checked')

        get edit_admin_housing_attribute_definition_path(create(:housing_attribute_definition, :free_text, group: unit_group))
        expect(response_page.at_css("input[type=checkbox][name='#{checkbox_name}']")).to be_nil
      end

      it 'shows why it cannot be turned off and keeps it on' do
        building = create(:building)
        heating.definition_values.each { |value| create(:housing_attribute, housingable: building, definition: heating, definition_value: value) }

        patch admin_housing_attribute_definition_path(heating), params: { housing_attribute_definition: { allow_multiple: '0' } }

        expect(response).to render_template(:edit)
        expect(response.body).to include('Allow multiple values cannot be turned off')
        expect(heating.reload.allow_multiple).to be(true)
      end
    end

    describe 'POST create' do
      it 'saves values sent under a large integer key, as the Add value button generates' do
        expect do
          post admin_housing_attribute_definitions_path, params: {
            housing_attribute_definition: {
              name: 'Pets', group_id: unit_group.id, value_type: 'list', active: '1',
              definition_values_attributes: { '1796737599767' => { value: 'Cats', sort_order: 0, active: '1' } }
            },
          }
        end.to change(HousingAttributeDefinitionValue, :count).by(1)

        expect(HousingAttributeDefinition.find_by!(name: 'Pets').definition_values.map(&:value)).to eq(['Cats'])
      end

      it 're-renders the form with an error, creating nothing, when two new values differ only by case' do
        expect do
          post admin_housing_attribute_definitions_path, params: {
            housing_attribute_definition: {
              name: 'Pets', group_id: unit_group.id, value_type: 'list', active: '1',
              definition_values_attributes: { '1' => { value: 'Cat', sort_order: 0, active: '1' }, '2' => { value: 'cat', sort_order: 0, active: '1' } }
            },
          }
        end.not_to change(HousingAttributeDefinition, :count)

        expect(response).to render_template(:new)
        expect(response.body).to include('Values repeat: cat')
      end

      it 'creates a definition with values and applicability' do
        expect do
          post admin_housing_attribute_definitions_path, params: {
            housing_attribute_definition: {
              name: 'Bedrooms', group_id: unit_group.id, sort_order: 1, value_type: 'list', active: '1',
              definition_values_attributes: {
                '0' => { value: 'One', sort_order: 1, active: '1' },
                '1' => { value: 'Two', sort_order: 2, active: '1' },
              },
              applicabilities: { match_route_id: [route.id.to_s], program_type: ['Project-Based'] }
            },
          }
        end.to change(HousingAttributeDefinition, :count).by(1)

        definition = HousingAttributeDefinition.find_by!(name: 'Bedrooms')
        expect(definition.definition_values.ordered.map(&:value)).to eq(['One', 'Two'])
        expect(applicability_pairs(definition)).to contain_exactly(['match_route_id', route.id.to_s], ['program_type', 'Project-Based'])
        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
      end

      it 're-renders the form without creating when the name is blank' do
        expect do
          post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: '', group_id: unit_group.id, value_type: 'none' } }
        end.not_to change(HousingAttributeDefinition, :count)
        expect(response).to render_template(:new)
      end

      it 're-renders the posted applicabilities when the name is blank' do
        post admin_housing_attribute_definitions_path, params: {
          housing_attribute_definition: {
            name: '', group_id: unit_group.id, value_type: 'none',
            applicabilities: { match_route_id: [route.id.to_s], program_type: ['Project-Based'] }
          },
        }

        expect(applicability_selected('match_route_id')).to eq([route.id.to_s])
        expect(applicability_selected('program_type')).to eq(['Project-Based'])
      end

      it 'creates a free-text attribute in the chosen group' do
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Rent', group_id: unit_group.id, value_type: 'text', active: '1' } }

        created = HousingAttributeDefinition.find_by!(name: 'Rent')
        expect([created.value_type, created.group]).to eq(['text', unit_group])
        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
      end

      it 'rejects a deleted group' do
        gone = create(:housing_attribute_group).tap(&:destroy)
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Rent', group_id: gone.id, value_type: 'text' } }

        expect(HousingAttributeDefinition.find_by(name: 'Rent')).to be_nil
        expect(page.text).to include('has been deleted')
      end

      it 're-renders with an error and creates nothing when Sort order is blank' do
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Rent', group_id: unit_group.id, value_type: 'text', sort_order: '' } }

        expect(response).to have_http_status(:ok)
        expect(page.at_css('.housing_attribute_definition_sort_order').text).to include("can't be blank")
        expect(page.text).not_to include('is not a number')
        expect(HousingAttributeDefinition.find_by(name: 'Rent')).to be_nil
      end

      it 're-renders with an error and creates nothing when Sort order is out of range' do
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Rent', group_id: unit_group.id, value_type: 'text', sort_order: '3000000000' } }

        expect(response).to have_http_status(:ok)
        expect(page.text).to include('must be less than or equal to 1000000')
        expect(HousingAttributeDefinition.find_by(name: 'Rent')).to be_nil
      end
    end

    describe 'GET edit and index types' do
      it 'shows the type as text on edit, with no type input' do
        definition = create(:housing_attribute_definition, :free_text, group: unit_group)
        get edit_admin_housing_attribute_definition_path(definition)

        expect(page.at_css("[name='housing_attribute_definition[value_type]']")).to be_nil
        expect(page.text).to include('Free text')
      end

      it 'shows each type in the index Type column' do
        create(:housing_attribute_definition, name: 'A none', group: unit_group, sort_order: 1)
        create(:housing_attribute_definition, :with_values, name: 'B list', group: unit_group, sort_order: 2)
        create(:housing_attribute_definition, :free_text, name: 'C text', group: unit_group, sort_order: 3)
        get admin_housing_attribute_definitions_path

        rows = page.css('tbody tr').map { |tr| tr.css('td').first(2).map { |td| td.text.strip } }
        expect(rows).to include(['A none', 'No value'], ['B list', 'List of values'], ['C text', 'Free text'])
      end
    end

    describe 'PATCH update' do
      let!(:definition) { create(:housing_attribute_definition, name: 'Parking', group: unit_group) }

      it 're-renders the posted applicabilities, not the stored ones, when the save fails' do
        create(:housing_attribute_definition, name: 'Taken', group: unit_group)
        create(:housing_attribute_applicability, definition: definition, field: 'match_route_id', value: route.id.to_s)

        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: { name: 'Taken', applicabilities: { match_route_id: [''], program_type: ['Project-Based'] } },
        }

        expect(applicability_selected('match_route_id')).to eq([])
        expect(applicability_selected('program_type')).to eq(['Project-Based'])
        expect(applicability_pairs(definition)).to eq([['match_route_id', route.id.to_s]])
      end

      it 're-renders the stored applicabilities when the failed save posted none' do
        create(:housing_attribute_definition, name: 'Taken', group: unit_group)
        create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')

        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { name: 'Taken' } }

        expect(applicability_selected('program_type')).to eq(['Project-Based'])
      end

      it 'clearing a field removes its restriction' do
        create(:housing_attribute_applicability, definition: definition, field: 'match_route_id', value: route.id.to_s)
        create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')

        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: { applicabilities: { match_route_id: [''], program_type: ['Project-Based'] } },
        }

        expect(applicability_pairs(definition)).to contain_exactly(['program_type', 'Project-Based'])
      end

      it 'leaves restrictions alone when the form sends no applicabilities' do
        create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')

        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { name: 'Parking 2' } }

        expect(applicability_pairs(definition)).to contain_exactly(['program_type', 'Project-Based'])
      end

      it 'drops an unknown applicability field' do
        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: { applicabilities: { funding_source_id: ['1'] } },
        }

        expect(HousingAttributeApplicability.where(field: 'funding_source_id')).to be_empty
        expect(definition.applicabilities.reload).to be_empty
      end

      it 'records a version when a restriction is removed' do
        PaperTrail.enabled = true
        row = create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')

        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: { applicabilities: { program_type: [''] } },
        }

        version = PaperTrail::Version.where(item_type: 'HousingAttributeApplicability', item_id: row.id, event: 'destroy').last
        expect(version).to be_present
        expect(version.whodunnit).to eq(admin.id.to_s)
      ensure
        PaperTrail.enabled = false
      end

      it 'saves a new value sent under a large integer key, as the Add value button generates' do
        definition.update_column(:value_type, 'list')

        expect do
          patch admin_housing_attribute_definition_path(definition), params: {
            housing_attribute_definition: { definition_values_attributes: { '1796737599767' => { value: 'Garage', sort_order: 0, active: '1' } } },
          }
        end.to change { definition.definition_values.count }.by(1)

        expect(definition.definition_values.reload.map(&:value)).to eq(['Garage'])
      end

      it 'renames, reorders and deactivates values without destroying them' do
        definition.update_column(:value_type, 'list')
        one = create(:housing_attribute_definition_value, definition: definition, value: 'One', sort_order: 1)

        expect do
          patch admin_housing_attribute_definition_path(definition), params: {
            housing_attribute_definition: { definition_values_attributes: { '0' => { id: one.id, value: 'Uno', sort_order: 5, active: '0' } } },
          }
        end.not_to change(HousingAttributeDefinitionValue, :count)

        expect(one.reload).to have_attributes(value: 'Uno', sort_order: 5, active: false)
      end

      it 're-renders edit and changes nothing when an applicability value is invalid' do
        create(:housing_attribute_applicability, definition: definition, field: 'program_type', value: 'Project-Based')
        unknown_route_id = (MatchRoutes::Base.maximum(:id) || 0) + 1000

        patch admin_housing_attribute_definition_path(definition), params: {
          housing_attribute_definition: {
            name: 'Parking 2', applicabilities: { match_route_id: [unknown_route_id.to_s], program_type: ['Tenant-Based'] }
          },
        }

        expect(response).to render_template(:edit)
        expect(response.body).to include('is not a valid value for this field')
        expect(definition.reload.name).to eq('Parking')
        expect(applicability_pairs(definition)).to contain_exactly(['program_type', 'Project-Based'])
      end

      it 'ignores a posted type on update' do
        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { name: 'Parking Lot', value_type: 'list' } }

        expect([definition.reload.name, definition.value_type]).to eq(['Parking Lot', 'none'])
      end
    end
  end
  describe 'GET usage' do
    let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }
    let(:one) { definition.definition_values.find_by!(value: 'One') }
    let(:building) { create(:building, name: 'Maple Court') }
    let(:unit) { create(:unit, name: 'A1', building: building) }
    let(:user) { create(:user) }
    def page
      Nokogiri::HTML(response.body)
    end

    def sign_in_with(**permissions)
      user.roles << create(:role, name: 'usage', can_manage_config: true, **permissions)
      sign_in user
    end

    def holding_draft(owner)
      create(:vacancy_submission, user: owner).tap do |vs|
        units = [{ 'housing_attributes' => [{ 'definition_id' => definition.id, 'definition_value_id' => one.id }] }]
        vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
      end
    end

    def cells(css)
      page.css("table.jUsage #{css}").map { _1.text.strip }
    end

    before do
      create(:housing_attribute, housingable: unit, definition: definition, definition_value: one)
      create(:housing_attribute, housingable: building, definition: definition, definition_value: one)
    end

    it 'links units and buildings when the user may view them, and shows the building column and held value' do
      sign_in_with(can_view_units: true, can_view_buildings: true)
      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.at_css("td.jName a[href='#{edit_unit_path(unit)}']").text).to eq('A1')
      expect(page.at_css("td.jName a[href='#{building_path(building)}']").text).to eq('Maple Court')
      expect(page.at_css("td.jBuilding a[href='#{building_path(building)}']").text).to eq('Maple Court')
      expect(cells('td.jValues')).to eq(['One', 'One'])
    end

    it 'shows the total record count and labels a retired held value' do
      sign_in_with
      retired = create(:housing_attribute_definition_value, definition: definition, value: 'Old', active: false)
      create(:housing_attribute, housingable: create(:unit, name: 'Z9', building: building), definition: definition, definition_value: retired)

      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.at_css('p').text).to eq('3 records')
      expect(cells('td.jValues')).to contain_exactly('One', 'One', 'Old (retired)')
    end

    it 'lists units and buildings by name without links when the user may not view them' do
      sign_in_with
      get usage_admin_housing_attribute_definition_path(definition)

      expect(cells('td.jName')).to eq(['Maple Court', 'A1'])
      expect(cells('td.jBuilding')).to eq(['—', 'Maple Court'])
      expect(page.css('table.jUsage td a')).to be_empty
    end

    it 'links only units when the user may view units but not buildings' do
      sign_in_with(can_view_units: true)
      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.css('table.jUsage td a').map { _1['href'] }).to eq([edit_unit_path(unit)])
    end

    it 'links only buildings when the user may view buildings but not units' do
      sign_in_with(can_view_buildings: true)
      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.css('table.jUsage td a').map { _1['href'] }).to eq([building_path(building), building_path(building)])
      expect(cells('td.jName')).to eq(['Maple Court', 'A1'])
    end

    it 'links a visible submission and lists one outside visible_by without a link' do
      sign_in_with(can_add_vacancies: true)
      own = holding_draft(user)
      other = holding_draft(create(:user))
      expect(VacancySubmission.visible_by(user)).to contain_exactly(own)

      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.at_css("td.jName a[href='#{vacancy_submission_path(own)}']").text).to eq("Vacancy submission ##{own.id}")
      expect(cells('td.jName')).to include("Vacancy submission ##{other.id}")
      expect(page.at_css("a[href='#{vacancy_submission_path(other)}']")).to be_nil
    end

    it 'links a submission for a user who can only view it' do
      sign_in_with(can_view_all_vacancy_submissions: true)
      other = holding_draft(create(:user))
      other.update_column(:status, 'awaiting_approval')

      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.at_css("td.jName a[href='#{vacancy_submission_path(other)}']").text).to eq("Vacancy submission ##{other.id}")
    end

    describe 'building cell of a vacancy submission row' do
      let(:elm) { create(:building, name: 'Elm House') }

      def submission_cell
        page.css('table.jUsage tbody tr').find { _1.at_css('td.jType').text == 'Vacancy submission' }.at_css('td.jBuilding')
      end

      def holding_units_in(*buildings)
        pair = { 'definition_id' => definition.id, 'definition_value_id' => one.id }
        create(:vacancy_submission, user: user).tap do |vs|
          units = buildings.map { |b| { 'building_id' => b.id, 'housing_attributes' => [pair] } }
          vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
        end
      end

      it 'links each distinct building when the user may view buildings' do
        sign_in_with(can_view_buildings: true, can_add_vacancies: true)
        holding_units_in(building, elm, building)

        get usage_admin_housing_attribute_definition_path(definition)

        expect(submission_cell.css('a').map { [_1.text, _1['href']] }).to eq([['Elm House', building_path(elm)], ['Maple Court', building_path(building)]])
      end

      it 'shows building names without links when the user may not view buildings' do
        sign_in_with(can_add_vacancies: true)
        holding_units_in(building, elm)

        get usage_admin_housing_attribute_definition_path(definition)

        expect(submission_cell.text.strip).to eq('Elm House, Maple Court')
        expect(submission_cell.css('a')).to be_empty
      end

      it 'shows a dash when the holding units have no building' do
        sign_in_with(can_view_buildings: true, can_add_vacancies: true)
        create(:vacancy_submission, user: user).tap do |vs|
          units = [{ 'housing_attributes' => [{ 'definition_id' => definition.id, 'definition_value_id' => one.id }] }]
          vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
        end

        get usage_admin_housing_attribute_definition_path(definition)

        expect(submission_cell.text.strip).to eq('—')
      end
    end

    it 'links an agency colleague submission for a user who can review vacancies' do
      agency = create(:agency)
      user.update!(agency: agency)
      colleague = create(:user, agency: agency)
      sign_in_with(can_review_vacancies: true)
      colleague_draft = holding_draft(colleague)
      outsider_draft = holding_draft(create(:user))
      expect(VacancySubmission.visible_by(user)).to contain_exactly(colleague_draft)

      get usage_admin_housing_attribute_definition_path(definition)

      expect(page.at_css("td.jName a[href='#{vacancy_submission_path(colleague_draft)}']").text).to eq("Vacancy submission ##{colleague_draft.id}")
      expect(page.at_css("a[href='#{vacancy_submission_path(outsider_draft)}']")).to be_nil
    end

    it "shows a visible submission's free text and buildings and hides those of one the user cannot see" do
      agency = create(:agency)
      user.update!(agency: agency)
      sign_in_with(can_review_vacancies: true)
      rent = create(:housing_attribute_definition, :free_text, name: 'Rent')
      text_draft = lambda do |owner, text, building|
        create(:vacancy_submission, user: owner).tap do |vs|
          units = [{ 'building_id' => building.id, 'housing_attributes' => [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => text }] }]
          vs.update_column(:draft_data, vs.draft_data.merge('units' => units))
        end
      end
      colleague_draft = text_draft.call(create(:user, agency: agency), '$900', create(:building, name: 'Colleague Place'))
      outsider_draft = text_draft.call(create(:user), '$1,200', create(:building, name: 'Outsider Place'))
      expect(VacancySubmission.visible_by(user)).to contain_exactly(colleague_draft)

      get usage_admin_housing_attribute_definition_path(rent)

      rows = page.css('table.jUsage tr').to_h { |row| [row.at_css('td.jName')&.text&.strip, [row.at_css('td.jBuilding')&.text&.strip, row.at_css('td.jValues')&.text&.strip]] }
      expect(rows.slice("Vacancy submission ##{colleague_draft.id}", "Vacancy submission ##{outsider_draft.id}")).to eq(
        "Vacancy submission ##{colleague_draft.id}" => ['Colleague Place', '$900'],
        "Vacancy submission ##{outsider_draft.id}" => ['Hidden', 'Hidden'],
      )
      expect(response.body).not_to include('$1,200')
      expect(response.body).not_to include('Outsider Place')
    end

    it 'hides and does not link a submission from a user with program permissions alone' do
      sign_in_with(can_view_programs: true)
      own = holding_draft(user)
      get usage_admin_housing_attribute_definition_path(definition)

      expect(cells('td.jName')).to include("Vacancy submission ##{own.id}")
      expect(cells('td.jBuilding')).to include('Hidden')
      expect(page.at_css("a[href='#{vacancy_submission_path(own)}']")).to be_nil
    end

    it 'pages the list 50 at a time, ordered by type then name' do
      sign_in_with
      create_list(:unit, 49, building: building).each_with_index do |extra, index|
        extra.update!(name: format('B%02d', index + 1))
        create(:housing_attribute, housingable: extra, definition: definition, definition_value: one)
      end

      get usage_admin_housing_attribute_definition_path(definition)
      expect(cells('td.jName').size).to eq(50)
      expect(cells('td.jName').first).to eq('Maple Court')

      get usage_admin_housing_attribute_definition_path(definition, page: 2)
      expect(cells('td.jName')).to eq(['B49'])
      expect(page.at_css('p').text).to eq('51 records')
    end

    it 'escapes HTML in unit, building and value names' do
      sign_in_with
      unit.update!(name: '<b>x</b>')
      building.update!(name: '<b>x</b>')
      one.update!(value: '<b>x</b>')

      get usage_admin_housing_attribute_definition_path(definition)

      expect(cells('td.jName')).to eq(['<b>x</b>', '<b>x</b>'])
      expect(cells('td.jValues')).to eq(['<b>x</b>', '<b>x</b>'])
      expect(page.css('table.jUsage b')).to be_empty
    end

    it 'escapes HTML in free text' do
      sign_in_with
      rent = create(:housing_attribute_definition, :free_text, name: 'Rent')
      create(:housing_attribute, housingable: unit, definition: rent, text_value: '<b>$1,200</b>')

      get usage_admin_housing_attribute_definition_path(rent)

      expect(cells('td.jValues')).to eq(['<b>$1,200</b>'])
      expect(page.css('table.jUsage b')).to be_empty
    end

    it 'treats a malformed or huge page param as a normal page' do
      sign_in_with

      get usage_admin_housing_attribute_definition_path(definition), params: { page: [2] }
      expect(response).to have_http_status(:ok)
      expect(cells('td.jName')).to eq(['Maple Court', 'A1'])

      get usage_admin_housing_attribute_definition_path(definition), params: { page: '9' * 25 }
      expect(response).to have_http_status(:ok)
      expect(cells('td.jName')).to eq(['Maple Court', 'A1'])
    end

    it 'lists a unit whose building is gone with a dash in the Building column' do
      sign_in_with(can_view_units: true, can_view_buildings: true)
      Building.where(id: building.id).delete_all

      get usage_admin_housing_attribute_definition_path(definition)

      expect(cells('td.jName')).to eq(['A1'])
      expect(cells('td.jBuilding')).to eq(['—'])
      expect(page.css('td.jBuilding a')).to be_empty
    end
  end
end
