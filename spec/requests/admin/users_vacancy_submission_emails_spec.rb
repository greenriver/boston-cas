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
    post confirm_admin_user_path(target), params: { user: { receive_vacancy_submission_emails: setting, role_ids: role_ids } }
  end

  def hidden_user_fields
    Nokogiri::HTML(response.body).css("input[type='hidden'][name^='user[']").each_with_object([]) do |input, pairs|
      pairs << [input['name'], input['value']]
    end
  end

  it 'offers the setting under Additional Options, ticked for a new account' do
    get edit_admin_user_path(target)

    checkbox = Nokogiri::HTML(response.body).at_css("input[type='checkbox'][name='user[receive_vacancy_submission_emails]']")
    expect(checkbox['checked']).to eq('checked')
    expect(response.body).to include('Receive vacancy submission emails')
  end

  it 'leaves the setting unticked for an account that has turned it off' do
    target.update!(receive_vacancy_submission_emails: false)

    get edit_admin_user_path(target)

    checkbox = Nokogiri::HTML(response.body).at_css("input[type='checkbox'][name='user[receive_vacancy_submission_emails]']")
    expect(checkbox).to be_present
    expect(checkbox['checked']).to be_nil
  end

  it 'turns the setting off and back on' do
    expect { submit_form('0') }.to change { target.reload.receive_vacancy_submission_emails }.from(true).to(false)
    expect { submit_form('1') }.to change { target.reload.receive_vacancy_submission_emails }.from(false).to(true)
  end

  it 'keeps the setting off through the password confirmation for an administrative role' do
    role = create(:role, name: 'role editor', can_edit_roles: true)
    submit_form('0', role_ids: ['', role.id.to_s])
    expect(target.reload.receive_vacancy_submission_emails).to be(true)

    password = Digest::SHA256.hexdigest('abcd1234abcd')
    body = URI.encode_www_form(hidden_user_fields + [['user[confirmation_password]', password], ['_method', 'patch']])
    post admin_user_path(target), params: body, headers: { 'CONTENT_TYPE' => 'application/x-www-form-urlencoded' }

    expect(target.reload.receive_vacancy_submission_emails).to be(false)
    expect(target.roles).to contain_exactly(role)
  end
end
