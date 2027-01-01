###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Contact email follows the user email', type: :request do
  let(:password) { Digest::SHA256.hexdigest('abcd1234abcd') }
  let(:user) { create(:user, email: 'before@greenriver.com', contact: create(:contact, email: 'before@greenriver.com')) }

  def change_email(to)
    patch account_email_path, params: { user: { email: to, current_password: password } }
  end

  def confirm_email
    get user_confirmation_path(confirmation_token: user.reload.confirmation_token)
  end

  before { sign_in user }

  def deliver_to(address)
    mail = Mail.new(to: address, from: 'cas@example.com', subject: 'Vacancy update', body: 'Hello')
    Mail::DatabaseDelivery.new({}).deliver!(mail)
  end

  it 'leaves the contact alone until the new address is confirmed, then moves it' do
    change_email('after@greenriver.com')

    expect(user.reload.unconfirmed_email).to eq('after@greenriver.com')
    expect(user.contact.reload.email).to eq('before@greenriver.com')

    confirm_email

    expect(user.reload.email).to eq('after@greenriver.com')
    expect(user.contact.reload.email).to eq('after@greenriver.com')
  end

  it 'moves a contact that is missing a required field' do
    user.contact.update_column(:last_name, nil)

    change_email('after@greenriver.com')
    confirm_email

    expect(user.reload.email).to eq('after@greenriver.com')
    expect(user.contact.reload.email).to eq('after@greenriver.com')
  end

  it 'confirms the new address for a user without a contact' do
    user.contact.destroy

    change_email('after@greenriver.com')
    confirm_email

    expect(user.reload.email).to eq('after@greenriver.com')
  end

  it "moves each of the user's contacts that had the old address" do
    second = create(:contact, user: user)
    second.update_columns(email: 'Before@GreenRiver.com')
    unrelated = create(:user).contact
    unrelated.update_columns(email: 'before@greenriver.com')

    change_email('after@greenriver.com')
    confirm_email

    expect([user.contact.reload.email, second.reload.email]).to eq(['after@greenriver.com', 'after@greenriver.com'])
    expect(unrelated.reload.email).to eq('before@greenriver.com')
  end

  it 'confirms the new address when a contact holding it points at a missing account' do
    dangling = create(:contact, email: 'after@greenriver.com', user_id: 0)

    change_email('after@greenriver.com')
    confirm_email

    expect(user.reload.email).to eq('after@greenriver.com')
    expect(dangling.reload.email).to eq('after@greenriver.com')
  end

  it 'records the user as the editor of the contact when the link is opened signed out' do
    change_email('after@greenriver.com')
    sign_out user
    PaperTrail.enabled = true

    confirm_email

    expect(user.contact.versions.pluck(:event, :whodunnit)).to eq([['update', user.id.to_s]])
  ensure
    PaperTrail.enabled = false
  end

  it 'keeps the old login when the contact cannot be saved' do
    change_email('after@greenriver.com')
    allow_any_instance_of(Contact).to receive(:save!).and_raise(ActiveRecord::StatementInvalid)

    expect { confirm_email }.to raise_error(ActiveRecord::StatementInvalid)

    expect(user.reload.email).to eq('before@greenriver.com')
  end

  describe "when another user's contact holds the new address" do
    let(:other) do
      create(:user, email: 'other@greenriver.com').tap { |u| u.contact.update_columns(email: 'after@greenriver.com') }
    end

    it 'gives that contact its own login address, so each person gets only their own mail' do
      other

      change_email('after@greenriver.com')
      confirm_email

      expect(other.contact.reload.email).to eq('other@greenriver.com')
      expect { deliver_to('after@greenriver.com') }.to change(Message, :count).by(1)
      expect(Message.last.contact_id).to eq(user.contact.id)
      expect { deliver_to('other@greenriver.com') }.to change(Message, :count).by(1)
      expect(Message.last.contact_id).to eq(other.contact.id)
    end

    it "changes nothing and logs ids only when the other user's login is the same address" do
      other.update_columns(email: 'After@GreenRiver.com')
      warnings = []
      allow(Rails.logger).to receive(:warn) { |message| warnings << message }

      change_email('after@greenriver.com')
      confirm_email

      expect(other.contact.reload.email).to eq('after@greenriver.com')
      expect(warnings.grep(/share an email address/)).to contain_exactly(
        "Users #{user.id} and #{other.id} share an email address; contact #{other.contact.id} is unchanged",
      )
    end

    it 'leaves an unlinked contact alone' do
      unlinked = create(:contact, email: 'after@greenriver.com')

      change_email('after@greenriver.com')
      confirm_email

      expect(unlinked.reload.email).to eq('after@greenriver.com')
    end
  end

  describe 'when an administrator changes the email on the user form' do
    let(:admin) { create(:user).tap { |u| u.roles << create(:role, can_edit_users: true) } }

    it "moves the contact, and corrects another user's contact holding the address, only once the user confirms it" do
      other = create(:user, email: 'other@greenriver.com')
      other.contact.update_columns(email: 'after@greenriver.com')
      sign_in admin

      patch admin_user_path(user), params: {
        user: {
          agency_id: user.agency_id,
          email: 'after@greenriver.com',
          contact_attributes: { first_name: 'Ann', last_name: 'Vited' },
        },
      }

      expect(user.reload.unconfirmed_email).to eq('after@greenriver.com')
      expect(user.contact.reload).to have_attributes(email: 'before@greenriver.com', first_name: 'Ann')
      expect(other.contact.reload.email).to eq('after@greenriver.com')

      get edit_admin_user_path(user)
      expect(response.body).to include('Waiting for the user to confirm a change to after@greenriver.com')
      email_box = Nokogiri::HTML(response.body).at_css('input[name="user[email]"]')
      expect(email_box['value']).to eq('before@greenriver.com')

      sign_in user
      confirm_email

      expect(user.reload.email).to eq('after@greenriver.com')
      expect(user.contact.reload.email).to eq('after@greenriver.com')
      expect(other.contact.reload.email).to eq('other@greenriver.com')
    end
  end
end
