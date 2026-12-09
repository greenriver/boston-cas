###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin::HousingAttributeGroups', type: :request do
  let!(:group) { create(:housing_attribute_group, name: 'Unit', sort_order: 20) }
  let(:page) { Nokogiri::HTML(response.body) }

  context 'without can_manage_config' do
    before do
      user = create(:user)
      user.roles << create(:role, name: 'limited')
      sign_in user
    end

    it 'redirects every action to root and changes nothing' do
      get admin_housing_attribute_groups_path
      expect(response).to redirect_to(root_path)
      post admin_housing_attribute_groups_path, params: { housing_attribute_group: { name: 'Sneaky' } }
      expect(response).to redirect_to(root_path)
      patch admin_housing_attribute_group_path(group), params: { housing_attribute_group: { name: 'Changed' } }
      expect(response).to redirect_to(root_path)
      delete admin_housing_attribute_group_path(group)
      expect(response).to redirect_to(root_path)
      get new_admin_housing_attribute_group_path
      expect(response).to redirect_to(root_path)
      get edit_admin_housing_attribute_group_path(group)
      expect(response).to redirect_to(root_path)

      expect(HousingAttributeGroup.pluck(:name)).to eq(['Unit'])
    end
  end

  context 'with can_manage_config' do
    before do
      user = create(:user)
      user.roles << create(:role, name: 'config', can_manage_config: true)
      sign_in user
    end

    it 'lists groups in order with live attribute counts and Delete only on empty groups' do
      first = create(:housing_attribute_group, name: 'Funding', sort_order: 10)
      create(:housing_attribute_definition, group: group)
      create(:housing_attribute_definition, group: group).destroy
      get admin_housing_attribute_groups_path

      rows = page.css('tbody tr').map { |tr| tr.css('td').first(3).map { _1.text.strip } }
      expect(rows).to eq([['Funding', '10', '0'], ['Unit', '20', '1']])
      expect(page.css("tbody form input[name='_method'][value='delete']").size).to eq(1)
      expect(page.at_css("tbody form[action='#{admin_housing_attribute_group_path(first)}']")).not_to be_nil
    end

    it 'escapes markup in a group name' do
      create(:housing_attribute_group, name: '<b>Bold</b>', sort_order: 30)
      get admin_housing_attribute_groups_path

      expect(page.css('tbody td').map { _1.text.strip }).to include('<b>Bold</b>')
      expect(page.at_css('tbody b')).to be_nil
    end

    it 'creates and updates a group, and rejects a duplicate name ignoring case' do
      post admin_housing_attribute_groups_path, params: { housing_attribute_group: { name: 'Amenities', sort_order: '5' } }
      expect(flash[:notice]).to eq('Group created.')
      patch admin_housing_attribute_group_path(group), params: { housing_attribute_group: { name: 'Unit Features', sort_order: '1' } }
      expect([group.reload.name, group.sort_order]).to eq(['Unit Features', 1])

      post admin_housing_attribute_groups_path, params: { housing_attribute_group: { name: 'amenities' } }
      expect(HousingAttributeGroup.where('lower(name) = ?', 'amenities').count).to eq(1)
      expect(page.text).to include('has already been taken')
    end

    it 're-renders with an error and creates nothing when Sort order is blank' do
      post admin_housing_attribute_groups_path, params: { housing_attribute_group: { name: 'Amenities', sort_order: '' } }

      expect(response).to have_http_status(:ok)
      expect(page.at_css('.housing_attribute_group_sort_order').text).to include("can't be blank")
      expect(page.text).not_to include('is not a number')
      expect(HousingAttributeGroup.find_by(name: 'Amenities')).to be_nil
    end

    it 'marks Sort order required and keeps the submit label as the disable-with text on new and edit' do
      get new_admin_housing_attribute_group_path
      submit = page.at_css('input[type=submit]')
      expect([submit['value'], submit['data-disable-with']]).to eq(['Create Group', 'Create Group'])
      expect(page.at_css('.housing_attribute_group_sort_order label').text).to include('*')

      get edit_admin_housing_attribute_group_path(group)
      submit = Nokogiri::HTML(response.body).at_css('input[type=submit]')
      expect([submit['value'], submit['data-disable-with']]).to eq(['Save', 'Save'])
    end

    it 're-renders with an error and creates nothing when Sort order is out of range' do
      post admin_housing_attribute_groups_path, params: { housing_attribute_group: { name: 'Amenities', sort_order: '3000000000' } }

      expect(response).to have_http_status(:ok)
      expect(page.text).to include('must be less than or equal to 1000000')
      expect(HousingAttributeGroup.find_by(name: 'Amenities')).to be_nil
    end

    it 'deletes an empty group, including one whose only attribute was deleted' do
      create(:housing_attribute_definition, group: group).destroy
      delete admin_housing_attribute_group_path(group)

      expect(flash[:notice]).to eq('Group deleted.')
      expect(HousingAttributeGroup.find_by(id: group.id)).to be_nil
    end

    it 'refuses a group with a live attribute' do
      create(:housing_attribute_definition, group: group)
      delete admin_housing_attribute_group_path(group)

      expect(response).to redirect_to(admin_housing_attribute_groups_path)
      expect(flash[:alert]).to eq('Unit has attributes and cannot be deleted.')
      expect(HousingAttributeGroup.find_by(id: group.id)).to eq(group)
    end
  end
end
