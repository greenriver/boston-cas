###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Linking a contact from the admin user form', type: :request do
  let(:password) { Digest::SHA256.hexdigest('abcd1234abcd') }
  let(:admin) { create(:user).tap { |u| u.roles << create(:role, can_edit_users: true) } }
  let(:user) { create(:user, email: 'person@greenriver.com', contact: nil) }

  before { sign_in admin }

  def contact_rows
    Contact.order(:id).pluck(:id, :user_id, :email, :updated_at)
  end

  # The fields a browser would send from the form that submits to the user.
  def user_form_fields(action = admin_user_path(user))
    form = Nokogiri::HTML(response.body).at_css(%(form[action="#{action}"]))
    fields = form.css('input[name], select[name]').filter_map do |input|
      next if ['submit', 'checkbox', 'radio'].include?(input['type']) && !input['checked']

      value = input.name == 'select' ? input.at_css('option[selected]')&.[]('value') : input['value']
      [input['name'], value.to_s]
    end
    Rack::Utils.parse_nested_query(URI.encode_www_form(fields))
  end

  def offered_contact_id
    Nokogiri::HTML(response.body).at_css('input[name="user[contact_attributes][id]"]')&.[]('value')
  end

  def deliver_to(address)
    mail = Mail.new(to: address, from: 'cas@example.com', subject: 'Vacancy update', body: 'Hello')
    Mail::DatabaseDelivery.new({}).deliver!(mail)
  end

  def submit(contact_attributes, role_ids: [''])
    post confirm_admin_user_path(user), params: {
      user: { agency_id: user.agency_id, role_ids: role_ids, contact_attributes: contact_attributes },
    }
  end

  def attributes_for_contact(contact)
    { id: contact.id, first_name: contact.first_name, last_name: contact.last_name, email: contact.email }
  end

  describe 'opening the edit page' do
    it 'offers an unlinked contact with the same email without saving anything' do
      unlinked = create(:contact, email: 'Person@GreenRiver.com')
      user

      expect { get edit_admin_user_path(user) }.not_to(change { contact_rows })

      expect(offered_contact_id).to eq(unlinked.id.to_s)
    end

    it "does not offer or change another user's contact with the same email" do
      create(:user, contact: create(:contact, email: user.email))

      expect { get edit_admin_user_path(user) }.not_to(change { contact_rows })

      expect(response).to have_http_status(:ok)
      expect(offered_contact_id).to be_nil
    end
  end

  describe 'saving the form' do
    it 'links the unlinked contact' do
      unlinked = create(:contact, email: 'Person@GreenRiver.com')

      submit(attributes_for_contact(unlinked))

      expect(response).to redirect_to(admin_users_path)
      expect(unlinked.reload.user_id).to eq(user.id)
    end

    it 'stores the login address on the linked contact, so mail reaches it' do
      unlinked = create(:contact, email: 'Person@GreenRiver.com')

      submit(attributes_for_contact(unlinked))

      expect(unlinked.reload.email).to eq('person@greenriver.com')
      expect(user.reload.unconfirmed_email).to be_nil
      expect { deliver_to(user.email) }.to change(Message.where(contact_id: unlinked.id), :count).by(1)
    end

    it "gives the user their own contact when another user's contact id is posted" do
      other = create(:user, email: 'other@greenriver.com', contact: create(:contact, email: user.email))
      linked = other.contact

      submit(attributes_for_contact(linked))

      expect(linked.reload.user_id).to eq(other.id)
      expect(Contact.where(user_id: user.id).ids).not_to include(linked.id)
      expect(Contact.where(user_id: user.id).count).to eq(1)
      expect(linked.email).to eq('other@greenriver.com')
      expect { deliver_to(user.email) }.to change(Message, :count).by(1)
      expect(Message.last.contact_id).to eq(user.reload.contact.id)
      expect { deliver_to(other.email) }.to change(Message, :count).by(1)
      expect(Message.last.contact_id).to eq(linked.id)
    end

    it "corrects another user's contact when an existing contact is changed to the login address" do
      own = create(:contact, user: user, email: 'old@greenriver.com')
      other = create(:user, email: 'other@greenriver.com', contact: create(:contact, email: user.email))

      submit(attributes_for_contact(own).merge(email: user.email))

      expect(response).to redirect_to(admin_users_path)
      expect(own.reload.email).to eq(user.email)
      expect(other.contact.reload.email).to eq('other@greenriver.com')
    end

    it 'stores the login address when an existing contact email is retyped with capitals' do
      own = create(:contact, user: user, email: user.email)

      submit(attributes_for_contact(own).merge(email: 'Person@GreenRiver.com'))

      expect(response).to redirect_to(admin_users_path)
      expect(own.reload.email).to eq('person@greenriver.com')
      expect(user.reload.unconfirmed_email).to be_nil
      expect { deliver_to(user.email) }.to change(Message.where(contact_id: own.id), :count).by(1)
    end

    it 'changes no roles when the save is refused' do
      own = create(:contact, user: user, email: user.email)
      held = create(:role, name: 'held role')
      picked = create(:role, name: 'picked role')
      user.roles << held

      submit(attributes_for_contact(own).merge(last_name: ''), role_ids: ['', picked.id.to_s])

      expect(response.body).to include('Please review the form problems below')
      expect(user.reload.roles).to contain_exactly(held)
      checkbox = Nokogiri::HTML(response.body).at_css(%(input[name="user[role_ids][]"][value="#{picked.id}"]))
      expect(checkbox['checked']).to eq('checked')
    end

    it 'does not link an unlinked contact with another address when its id is posted' do
      elsewhere = create(:contact, email: 'elsewhere@greenriver.com')

      submit(attributes_for_contact(elsewhere).merge(email: user.email))

      expect(elsewhere.reload.user_id).to be_nil
      expect(elsewhere.email).to eq('elsewhere@greenriver.com')
      expect(Contact.where(user_id: user.id).count).to eq(1)
    end

    it 'leaves a contact with whoever was linked to it after the page loaded' do
      offered = create(:contact, email: user.email)
      get edit_admin_user_path(user)
      fields = user_form_fields(confirm_admin_user_path(user))
      other = create(:user, contact: nil)
      offered.update!(user: other)

      post confirm_admin_user_path(user), params: fields

      expect(response).to redirect_to(admin_users_path)
      expect(offered.reload.user_id).to eq(other.id)
      expect(Contact.where(user_id: user.id).count).to eq(1)
      expect(Contact.where(user_id: user.id).ids).not_to include(offered.id)
    end

    it 'keeps a contact the user gained after the page loaded' do
      get edit_admin_user_path(user)
      fields = user_form_fields(confirm_admin_user_path(user))
      fields['user']['contact_attributes'].merge!('first_name' => 'Ann', 'last_name' => 'Vited', 'email' => user.email)
      gained = create(:contact, user: user, email: user.email)

      post confirm_admin_user_path(user), params: fields

      expect(response).to redirect_to(admin_users_path)
      expect(Contact.where(user_id: user.id).ids).to eq([gained.id])
      expect(gained.reload.first_name).to eq('Ann')
    end
  end

  describe 'granting an administrative role, which asks for a password first' do
    let(:admin_role) { create(:role, can_edit_users: true) }

    def confirm_with_password
      fields = user_form_fields
      fields['user']['confirmation_password'] = password
      post admin_user_path(user), params: fields
    end

    it 'links the offered contact after the confirmation step' do
      unlinked = create(:contact, email: user.email)

      submit(attributes_for_contact(unlinked), role_ids: ['', admin_role.id.to_s])
      confirm_with_password

      expect(unlinked.reload.user_id).to eq(user.id)
      expect(user.reload.roles).to contain_exactly(admin_role)
    end

    it 'creates the typed contact after the confirmation step' do
      submit({ first_name: 'Ann', last_name: 'Vited', email: user.email }, role_ids: ['', admin_role.id.to_s])
      confirm_with_password

      expect(Contact.where(user_id: user.id).pluck(:first_name, :email)).to eq([['Ann', user.email]])
    end

    it 'keeps the typed contact when a wrong password is corrected' do
      submit({ first_name: 'Ann', last_name: 'Vited', email: user.email }, role_ids: ['', admin_role.id.to_s])
      fields = user_form_fields
      fields['user']['confirmation_password'] = 'wrong'
      post admin_user_path(user), params: fields

      confirm_with_password

      expect(Contact.where(user_id: user.id).pluck(:first_name, :email)).to eq([['Ann', user.email]])
    end
  end
end
