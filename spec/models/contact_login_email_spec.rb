###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Contact, 'email of a linked contact', type: :model do
  let(:user) { create(:user, email: 'login@greenriver.com', contact: nil) }

  it 'replaces an address typed for a linked contact with the login' do
    contact = create(:contact, user: user, email: user.email)

    contact.update!(email: 'typed@greenriver.com', phone: '555-0100')

    expect(contact.reload).to have_attributes(email: 'login@greenriver.com', phone: '555-0100')
  end

  it 'takes the login when an unlinked contact is linked' do
    contact = create(:contact, email: 'elsewhere@greenriver.com')

    contact.update!(user: user)

    expect(contact.reload.email).to eq('login@greenriver.com')
  end

  it 'corrects an old mismatch when validations are skipped' do
    contact = create(:contact, user: user)
    contact.update_columns(email: 'old@greenriver.com')

    contact.save!(validate: false)

    expect(contact.reload.email).to eq('login@greenriver.com')
  end

  it 'needs no typed address when linked' do
    contact = Contact.new(first_name: 'Ann', last_name: 'Vited', user: user)

    expect(contact.save).to be(true)
    expect(contact.reload.email).to eq('login@greenriver.com')
  end

  it 'uses the stored login while a typed one is unsaved' do
    contact = create(:contact, user: user)
    user.email = 'unsaved@greenriver.com'

    contact.update!(user: user, phone: '555-0100')

    expect(contact.reload.email).to eq('login@greenriver.com')
  end

  it 'keeps the typed address of a contact without a user' do
    contact = create(:contact, email: 'before@greenriver.com')

    contact.update!(email: 'after@greenriver.com')

    expect(contact.reload.email).to eq('after@greenriver.com')
  end

  it 'still requires an address for a contact without a user' do
    contact = build(:contact, email: '')

    expect(contact).not_to be_valid
    expect(contact.errors.attribute_names).to eq([:email])
  end
end
