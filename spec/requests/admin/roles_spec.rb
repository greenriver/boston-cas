###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin::Roles', type: :request do
  let!(:admin_role) { create(:admin_role) }
  let!(:admin) { create(:user) }

  before do
    admin.roles << admin_role
    sign_in admin
  end

  describe 'GET admin_roles' do
    let!(:role) { create(:role, name: 'Case Manager', can_view_reports: true, can_view_buildings: false) }
    let(:form) do
      get admin_roles_path
      Nokogiri::HTML(response.body).at_css("[data-controller='role-manager'] form")
    end

    def action_on(selector)
      form.at_css(selector)['data-action']
    end

    it 'connects the form, search box and role toggles to the role manager' do
      expect(form['action']).to eq(batch_update_admin_roles_path)
      expect(form['data-action']).to eq('submit->role-manager#disableUnchangedFields')
      expect(action_on("[data-role-manager-target='searchInput']").split).to contain_exactly(
        'keyup->role-manager#searchPermissions', 'keydown.enter->role-manager#preventSubmit'
      )
      expect(action_on("[data-role-manager-target='roleToggle'][data-role-manager-role-value='#{role.id}']")).to eq('change->role-manager#toggleColumn')
      expect(form.css("[data-role-manager-target='changeCount']").size).to eq(2)
      expect(form.css("[data-role-manager-target='changeButton'] input[type='submit']").size).to eq(2)
    end

    it "renders each permission in its role's column with an unchecked fallback and a change handler" do
      column = form.at_css("[data-role-manager-target='roleColumn'][data-role-manager-role-value='#{role.id}']")

      { can_view_reports: 'checked', can_view_buildings: nil }.each do |permission, checked|
        fallback, checkbox = column.css("input[name='role[#{role.id}][#{permission}]']").to_a
        expect([fallback['type'], fallback['value']]).to eq(['hidden', '0'])
        expect([checkbox['type'], checkbox['value'], checkbox['checked']]).to eq(['checkbox', '1', checked])
        expect(checkbox['data-role-manager-target']).to eq('individualPermission')
        expect(checkbox['data-action']).to eq('role-manager#updateState')

        row = checkbox.ancestors('.form-check').first
        expect(row.at_css('label').text).to eq(permission.to_s.humanize)
        expect(row.css('.input-status').size).to eq(1)
        expect(row.ancestors("[data-role-manager-target='subCategoryWrapper']").size).to eq(1)
      end
    end
  end

  describe 'PATCH batch_update_admin_roles' do
    let!(:role) { create(:role, name: 'Changed', can_view_reports: false, can_view_buildings: true) }
    let!(:untouched_role) { create(:role, name: 'Untouched', can_view_reports: false, can_view_buildings: true) }

    it 'updates only the posted permissions and leaves unposted permissions and other roles unchanged' do
      role.update!(can_view_full_ssn: true)

      patch batch_update_admin_roles_path,
            params: { role: { role.id.to_s => { can_view_reports: '1', can_view_buildings: '0' } } }

      expect(response).to redirect_to(admin_roles_path)
      expect(flash[:notice]).to eq('Roles updated successfully.')
      expect(role.reload.slice(:can_view_reports, :can_view_buildings, :can_view_full_ssn)).to eq(
        'can_view_reports' => true, 'can_view_buildings' => false, 'can_view_full_ssn' => true,
      )
      expect(untouched_role.reload.slice(:can_view_reports, :can_view_buildings)).to eq('can_view_reports' => false, 'can_view_buildings' => true)
    end

    it 'rolls back every posted role and shows an alert when a posted role does not exist' do
      missing_id = Role.maximum(:id) + 1

      patch batch_update_admin_roles_path, params: {
        role: {
          role.id.to_s => { can_view_reports: '1' },
          missing_id.to_s => { can_view_reports: '1' },
          untouched_role.id.to_s => { can_view_reports: '1' },
        },
      }

      expect(response).to redirect_to(admin_roles_path)
      expect(flash[:alert]).to start_with('Update failed: ')
      expect(role.reload.can_view_reports).to be(false)
      expect(untouched_role.reload.can_view_reports).to be(false)
    end

    it 'redirects without changing any role when no role is posted' do
      patch batch_update_admin_roles_path

      expect(response).to redirect_to(admin_roles_path)
      expect(role.reload.slice(:can_view_reports, :can_view_buildings)).to eq('can_view_reports' => false, 'can_view_buildings' => true)
    end

    it 'ignores unpermitted attributes like name' do
      original_name = role.name
      patch batch_update_admin_roles_path,
            params: { role: { role.id.to_s => { can_view_reports: '1', name: 'hacked' } } }

      expect(response).to redirect_to(admin_roles_path)
      expect(role.reload.name).to eq(original_name)
      expect(role.can_view_reports).to be(true)
    end

    it 'redirects to root with an alert and changes nothing when the user cannot edit roles' do
      limited_user = create(:user)
      limited_user.roles << create(:role)
      sign_in limited_user

      patch batch_update_admin_roles_path, params: { role: { role.id.to_s => { can_view_reports: '1' } } }

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq('Sorry you are not authorized to do that.')
      expect(role.reload.can_view_reports).to be(false)
    end
  end
end
