###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin users: vacancy submission email setting', type: :request do
  let(:admin) { create(:user, roles: [create(:role, name: 'user admin', can_edit_users: true)]) }
  let(:target) { create(:user) }

  before { sign_in admin }

  # The edit form posts to the confirm step, which saves unless an administrative role is added.
  def submit_form(setting, role_ids: [''])
    post confirm_admin_user_path(target), params: { user: { vacancy_submission_emails: setting, role_ids: role_ids } }
  end

  def hidden_user_fields
    Nokogiri::HTML(response.body).css("input[type='hidden'][name^='user[']").each_with_object([]) do |input, pairs|
      pairs << [input['name'], input['value']]
    end
  end

  def selected_setting
    get edit_admin_user_path(target)
    select = Nokogiri::HTML(response.body).at_css("select[name='user[vacancy_submission_emails]']")
    expect(select.css('option').map { |option| option['value'] }).to eq(['all', 'assigned', 'none'])
    select.css('option[selected]').map { |option| option['value'] }
  end

  it 'shows "all" for a new account' do
    expect(selected_setting).to eq(['all'])
  end

  it 'shows the setting the account has' do
    target.update!(vacancy_submission_emails: 'assigned')

    expect(selected_setting).to eq(['assigned'])
  end

  it 'saves each setting' do
    ['assigned', 'none', 'all'].each do |setting|
      submit_form(setting)

      expect(target.reload.vacancy_submission_emails).to eq(setting)
    end
  end

  it 'keeps the stored setting when sent one that is not listed' do
    target.update!(vacancy_submission_emails: 'none')

    submit_form('some')

    expect(target.reload.vacancy_submission_emails).to eq('none')
  end

  it 'keeps the setting off through the password confirmation for an administrative role' do
    role = create(:role, name: 'role editor', can_edit_roles: true)
    submit_form('none', role_ids: ['', role.id.to_s])
    expect(target.reload.vacancy_submission_emails).to eq('all')

    password = Digest::SHA256.hexdigest('abcd1234abcd')
    body = URI.encode_www_form(hidden_user_fields + [['user[confirmation_password]', password], ['_method', 'patch']])
    post admin_user_path(target), params: body, headers: { 'CONTENT_TYPE' => 'application/x-www-form-urlencoded' }

    expect(target.reload.vacancy_submission_emails).to eq('none')
    expect(target.roles).to contain_exactly(role)
  end
end
