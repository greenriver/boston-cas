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

  def applicability_pairs(definition)
    definition.applicabilities.reload.map { |row| [row.field, row.value] }
  end

  context 'without can_manage_config' do
    let!(:limited_user) { create(:user) }
    let!(:definition) { create(:housing_attribute_definition, name: 'Original', group_name: 'Amenities') }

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
        post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: 'Sneaky', group_name: 'Amenities' } }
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

    it 'redirects to root from merge_form' do
      get merge_form_admin_housing_attribute_definition_path(definition)
      expect(response).to redirect_to(root_path)
    end

    it 'redirects to root from merge without merging' do
      target = create(:housing_attribute_definition, name: 'Keeper')
      row = create(:housing_attribute, housingable: create(:building), definition: definition)

      post merge_admin_housing_attribute_definition_path(definition), params: { target_id: target.id }

      expect(response).to redirect_to(root_path)
      expect(HousingAttributeDefinition.find_by(id: definition.id)).to be_present
      expect(row.reload.definition_id).to eq(definition.id)
    end
  end

  context 'with can_manage_config' do
    before do
      admin.roles << admin_role
      sign_in admin
    end

    describe 'GET index' do
      it 'lists definitions under their group headings in order, with usage counts' do
        funding = create(:housing_attribute_definition, name: 'Voucher Source', group_name: 'Funding', sort_order: 1)
        amenity = create(:housing_attribute_definition, name: 'Dishwasher', group_name: 'Amenities', sort_order: 2)
        create(:housing_attribute_definition, name: 'Unused Thing', group_name: 'Amenities', sort_order: 3)
        building = create(:building)
        create(:housing_attribute, housingable: building, definition: amenity)
        create(:housing_attribute, housingable: create(:unit, building: building), definition: amenity)
        create(:housing_attribute, housingable: building, definition: funding)

        get admin_housing_attribute_definitions_path

        body = response.body
        expect(body.index('Funding')).to be < body.index('Amenities')
        expect(body.index('Voucher Source')).to be < body.index('Dishwasher')
        expect(body).to match(/Dishwasher.*?<td[^>]*>\s*2\s*<\/td>/m)
        expect(body).to match(/Unused Thing.*?<td[^>]*>\s*0\s*<\/td>/m)
      end

      it 'escapes HTML in definition and group names' do
        create(:housing_attribute_definition, name: '<script>alert(1)</script>', group_name: '<b>Grp</b>')

        get admin_housing_attribute_definitions_path

        expect(response.body).not_to include('<script>alert(1)</script>')
        expect(response.body).not_to include('<b>Grp</b>')
        expect(response.body).to include('&lt;script&gt;alert(1)&lt;/script&gt;')
      end
    end

    describe 'GET edit' do
      it 'generates integer keys for new value rows' do
        get edit_admin_housing_attribute_definition_path(create(:housing_attribute_definition, has_values: true))

        expect(response.body).to include('String(nextIndex++)')
        expect(response.body).not_to include("'new_'")
      end

      it 'escapes HTML in definition, value and group names' do
        definition = create(:housing_attribute_definition, name: '<script>alert(1)</script>', group_name: '<b>Grp</b>', has_values: true)
        create(:housing_attribute_definition_value, definition: definition, value: '<img src=x onerror=alert(2)>')

        get edit_admin_housing_attribute_definition_path(definition)

        expect(response.body).not_to include('<script>alert(1)</script>')
        expect(response.body).not_to include('<b>Grp</b>')
        expect(response.body).not_to include('<img src=x onerror=alert(2)>')
        expect(response.body).to include('&lt;img src=x onerror=alert(2)&gt;')
      end
    end

    describe 'POST create' do
      it 'saves values sent under a large integer key, as the Add value button generates' do
        expect do
          post admin_housing_attribute_definitions_path, params: {
            housing_attribute_definition: {
              name: 'Pets', group_name: 'Unit', has_values: '1', active: '1',
              definition_values_attributes: { '1796737599767' => { value: 'Cats', sort_order: 0, active: '1' } }
            },
          }
        end.to change(HousingAttributeDefinitionValue, :count).by(1)

        expect(HousingAttributeDefinition.find_by!(name: 'Pets').definition_values.map(&:value)).to eq(['Cats'])
      end

      it 'creates a definition with values and applicability' do
        expect do
          post admin_housing_attribute_definitions_path, params: {
            housing_attribute_definition: {
              name: 'Bedrooms', group_name: 'Unit', sort_order: 1, has_values: '1', active: '1',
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
          post admin_housing_attribute_definitions_path, params: { housing_attribute_definition: { name: '', group_name: 'Unit' } }
        end.not_to change(HousingAttributeDefinition, :count)
        expect(response).to render_template(:new)
      end
    end

    describe 'PATCH update' do
      let!(:definition) { create(:housing_attribute_definition, name: 'Parking', group_name: 'Unit') }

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
        definition.update!(has_values: true)

        expect do
          patch admin_housing_attribute_definition_path(definition), params: {
            housing_attribute_definition: { definition_values_attributes: { '1796737599767' => { value: 'Garage', sort_order: 0, active: '1' } } },
          }
        end.to change { definition.definition_values.count }.by(1)

        expect(definition.definition_values.reload.map(&:value)).to eq(['Garage'])
      end

      it 'renames, reorders and deactivates values without destroying them' do
        definition.update!(has_values: true)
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

      it 'refuses to change has_values while in use' do
        create(:housing_attribute, housingable: create(:building), definition: definition)

        patch admin_housing_attribute_definition_path(definition), params: { housing_attribute_definition: { has_values: '1' } }

        expect(definition.reload.has_values).to be(false)
        expect(response).to render_template(:edit)
        expect(response.body).to include('cannot change while the attribute is in use')
      end
    end

    describe 'merging' do
      let!(:source) { create(:housing_attribute_definition, name: 'Dish washer', group_name: 'Amenities') }
      let!(:target) { create(:housing_attribute_definition, name: 'Dishwasher', group_name: 'Amenities') }

      it 'links to the merge form from the edit page' do
        get edit_admin_housing_attribute_definition_path(source)

        expect(response.body).to include(merge_form_admin_housing_attribute_definition_path(source))
      end

      it 'lists active targets other than the source on the chooser' do
        create(:housing_attribute_definition, :inactive, name: 'Retired Thing')

        get merge_form_admin_housing_attribute_definition_path(source)

        expect(response.body).to include('Dishwasher')
        expect(response.body).not_to include('Retired Thing')
        expect(response.body).not_to match(/<option[^>]*>Dish washer<\/option>/)
      end

      it 'shows the number of rows losing a value before confirming' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        create_list(:unit, 3, building: create(:building)).each do |unit|
          create(:housing_attribute, housingable: unit, definition: valued, definition_value: valued.definition_values.first)
        end

        get merge_form_admin_housing_attribute_definition_path(valued), params: { target_id: target.id }

        expect(response.body).to include('3 rows will lose their value')
      end

      it 'asks for a target value when merging a value-less attribute into a valued one' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')

        get merge_form_admin_housing_attribute_definition_path(source), params: { target_id: valued.id }

        expect(response.body).to include('target_value_id')
        expect(response.body).to match(/<option[^>]*>One<\/option>/)
      end

      it 'merges the definition and redirects to the index' do
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source), params: { target_id: target.id }

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(row.reload.definition_id).to eq(target.id)
        expect(HousingAttributeDefinition.find_by(id: source.id)).to be_nil
      end

      it 'records a version naming the merging user on each moved row' do
        PaperTrail.enabled = true
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source), params: { target_id: target.id }

        version = PaperTrail::Version.where(item_type: 'HousingAttribute', item_id: row.id, event: 'update').last
        expect(version.whodunnit).to eq(admin.id.to_s)
      ensure
        PaperTrail.enabled = false
      end

      it 're-renders the merge form with the error' do
        retired = create(:housing_attribute_definition, :inactive, name: 'Retired Thing')
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source), params: { target_id: retired.id }

        expect(response).to render_template(:merge_form)
        expect(response.body).to include('Cannot merge into a deleted or inactive housing attribute.')
        expect(row.reload.definition_id).to eq(source.id)
      end

      it 're-renders the merge form when no target is given' do
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response).to render_template(:merge_form)
        expect(response.body).to include('Choose an attribute to merge into.')
        expect(row.reload.definition_id).to eq(source.id)
      end

      it 're-renders the merge form when no target value is given for a value merge' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        one = valued.definition_values.ordered.first
        row = create(:housing_attribute, housingable: create(:building), definition: valued, definition_value: one)

        post merge_admin_housing_attribute_definition_path(valued), params: { source_value_id: one.id }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).to include('Choose a value to merge into.')
        expect(row.reload.definition_value_id).to eq(one.id)
        expect(HousingAttributeDefinitionValue.find_by(id: one.id)).to be_present
      end

      it 're-renders the merge form when a value is needed and missing' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source), params: { target_id: valued.id }

        expect(response).to render_template(:merge_form)
        expect(response.body).to include('Choose a value')
        expect(row.reload.definition_id).to eq(source.id)
      end

      it 'merges one value into another' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        one, two = valued.definition_values.ordered.to_a
        row = create(:housing_attribute, housingable: create(:building), definition: valued, definition_value: one)

        post merge_admin_housing_attribute_definition_path(valued), params: { source_value_id: one.id, target_value_id: two.id }

        expect(response).to redirect_to(admin_housing_attribute_definitions_path)
        expect(row.reload.definition_value_id).to eq(two.id)
        expect(HousingAttributeDefinitionValue.find_by(id: one.id)).to be_nil
      end

      it 're-renders the merge form when the target value belongs to another definition' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        stray = create(:housing_attribute_definition, :with_values, name: 'Stray').definition_values.first
        row = create(:housing_attribute, housingable: create(:building), definition: source)

        post merge_admin_housing_attribute_definition_path(source), params: { target_id: valued.id, target_value_id: stray.id }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response).to render_template(:merge_form)
        expect(response.body).to include('The chosen value does not belong to Sized.')
        expect(row.reload.definition_id).to eq(source.id)
        expect(HousingAttributeDefinition.find_by(id: source.id)).to be_present
      end

      it 'refuses a value merge across definitions' do
        valued = create(:housing_attribute_definition, :with_values, name: 'Sized')
        stray = create(:housing_attribute_definition, :with_values, name: 'Stray').definition_values.first

        post merge_admin_housing_attribute_definition_path(valued), params: { source_value_id: valued.definition_values.first.id, target_value_id: stray.id }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).to include('Choose a value to merge into.')
        expect(valued.definition_values.count).to eq(2)
      end
    end
  end
end
