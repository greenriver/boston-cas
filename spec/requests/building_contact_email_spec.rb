###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Email on the building contact form', type: :request do
  let(:editor) { create(:user).tap { |u| u.roles << create(:role, can_view_contacts: true, can_edit_contacts: true) } }
  let(:building) { create(:building) }

  before { sign_in editor }

  def building_contact_for(contact)
    BuildingContact.create!(building: building, contact: contact)
  end

  def email_box
    Nokogiri::HTML(response.body).at_css('input[name="building_contact[contact_attributes][email]"]')
  end

  def save_email(building_contact, email)
    patch building_contact_path(building, building_contact), params: {
      building_contact: { contact_attributes: { id: building_contact.contact_id, email: email, phone: '555-0100' } },
    }
  end

  it 'shows the login for a linked contact that holds another address, without letting it be edited' do
    user = create(:user, email: 'login@greenriver.com')
    user.contact.update_columns(email: 'old@greenriver.com')

    get edit_building_contact_path(building, building_contact_for(user.contact))

    expect(email_box['value']).to eq('login@greenriver.com')
    expect(email_box['disabled']).to eq('disabled')
    expect(response.body).to include('This is the email the user signs in with')
  end

  it "saves a linked contact's other details and keeps the login email" do
    user = create(:user, email: 'login@greenriver.com')

    save_email(building_contact_for(user.contact), 'typed@greenriver.com')

    expect(user.contact.reload).to have_attributes(email: 'login@greenriver.com', phone: '555-0100')
    expect(user.reload).to have_attributes(email: 'login@greenriver.com', unconfirmed_email: nil)
  end

  it 'edits the email of a contact without a user' do
    contact = create(:contact, email: 'before@greenriver.com')
    building_contact = building_contact_for(contact)

    get edit_building_contact_path(building, building_contact)
    expect(email_box['disabled']).to be_nil
    expect(response.body).not_to include('This is the email the user signs in with')

    save_email(building_contact, 'after@greenriver.com')
    expect(contact.reload.email).to eq('after@greenriver.com')
  end
end
