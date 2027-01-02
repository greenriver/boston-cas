###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Contact linked to an invited user', type: :request do
  let(:agency) { create(:agency) }
  let(:admin) { create(:user).tap { |u| u.roles << create(:role, can_edit_users: true) } }
  let(:email) { 'shared@greenriver.com' }

  def invite(address, agency_id: agency.id, role_ids: [''], phone: '')
    sign_in admin
    post user_invitation_path, params: {
      user: {
        agency_id: agency_id,
        role_ids: role_ids,
        contact_attributes: { first_name: 'Ann', last_name: 'Vited', phone: phone, email: address },
      },
    }
    User.find_by(email: address.downcase)
  end

  def deliver_to(address)
    mail = Mail.new(to: address, from: 'cas@example.com', subject: 'Vacancy update', body: 'Hello')
    Mail::DatabaseDelivery.new({}).deliver!(mail)
  end

  describe "with the email of another user's contact" do
    let(:other) { create(:user).tap { |u| u.contact.update_columns(email: email) } }

    it 'gives the invitee their own contact and leaves the other user theirs' do
      contact = other.contact
      original_name = contact.first_name

      invitee = invite(email)

      expect(contact.reload.user_id).to eq(other.id)
      expect(contact.first_name).to eq(original_name)
      expect(invitee.contact.id).not_to eq(contact.id)
      expect(invitee.contact.email).to eq(email)
    end
  end

  it 'links an unlinked contact whose email differs only in case' do
    unlinked = create(:contact, email: 'Shared@GreenRiver.com')

    invitee = invite(email)

    expect(invitee.contact.id).to eq(unlinked.id)
    expect(unlinked.reload.email).to eq(email)
    expect(Contact.where('LOWER(email) = ?', email).count).to eq(1)
    expect { deliver_to(invitee.email) }.to change(Message.where(contact_id: unlinked.id), :count).by(1)
  end

  it "gives another user's contact its own login address, so each person gets only their own mail" do
    other = create(:user, email: 'other@greenriver.com')
    other.contact.update_columns(email: 'Shared@GreenRiver.com')

    invitee = invite(email)

    expect(other.contact.reload.email).to eq('other@greenriver.com')
    expect { deliver_to(email) }.to change(Message, :count).by(1)
    expect(Message.last.contact_id).to eq(invitee.contact.id)
    expect { deliver_to(other.email) }.to change(Message, :count).by(1)
    expect(Message.last.contact_id).to eq(other.contact.id)
  end

  describe 'that is refused' do
    def contact_rows
      Contact.order(:id).pluck(:id, :user_id, :first_name, :last_name, :email, :updated_at)
    end

    it 'for a missing agency, creates and renames no contact' do
      create(:contact, email: email)
      admin

      expect { invite(email, agency_id: '') }.not_to(change { contact_rows })

      expect(User.find_by(email: email)).to be_nil
      expect(response.body).to include('Please correct the following errors')
      expect(response.body).to include(email)
    end

    it "for an active user's address, leaves their name, agency and contact alone" do
      active = create(:user, email: email, first_name: 'Original', contact: create(:contact, email: email))
      admin

      expect { invite(email) }.not_to(change { [contact_rows, active.reload.first_name, active.agency_id] })

      expect(response.body).to include('has already been taken')
    end

    describe 'for an active user who holds a role' do
      let(:held) { create(:role, name: 'held role') }
      let!(:active) { create(:user, email: email).tap { |u| u.roles << held } }

      it 'keeps that role when another is posted, and redraws the form with the posted one ticked' do
        posted = create(:role, name: 'posted role')

        invite(email, role_ids: ['', posted.id.to_s])

        expect(active.reload.role_ids).to eq([held.id])
        expect(response.body).to include('has already been taken')
        ticked = Nokogiri::HTML(response.body).css("input[name='user[role_ids][]'][checked]").map { |box| box['value'] }
        expect(ticked).to eq([posted.id.to_s])
      end

      it 'keeps that role when none is posted' do
        invite(email)

        expect(active.reload.role_ids).to eq([held.id])
        expect(response.body).to include('has already been taken')
      end
    end
  end

  it 'gives a pending user the posted role and sends them one invitation' do
    held = create(:role, name: 'held role')
    posted = create(:role, name: 'posted role')
    pending = User.invite!({ email: email, first_name: 'Ann', last_name: 'Vited', agency: agency }, admin)
    pending.roles << held
    ActionMailer::Base.deliveries.clear

    invite(email, role_ids: ['', posted.id.to_s])

    expect(pending.reload.role_ids).to eq([posted.id])
    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[email]])
  end

  it 'gives a new user the posted role and sends them one invitation' do
    posted = create(:role, name: 'posted role')
    admin
    ActionMailer::Base.deliveries.clear

    invitee = invite(email, role_ids: ['', posted.id.to_s])

    expect(invitee.role_ids).to eq([posted.id])
    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[email]])
  end

  describe 'when the invitation email cannot be sent' do
    def fail_delivery
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::ReadTimeout)
    end

    it 'leaves no account or contact for a new address' do
      fail_delivery

      expect { invite(email) }.to raise_error(Net::ReadTimeout)

      expect(User.find_by(email: email)).to be_nil
      expect(Contact.where(email: email)).to be_empty
    end

    it "keeps a pending user's role and earlier invitation" do
      held = create(:role, name: 'held role')
      posted = create(:role, name: 'posted role')
      pending = User.invite!({ email: email, first_name: 'Ann', last_name: 'Vited', agency: agency }, admin)
      pending.roles << held
      earlier_token = pending.reload.invitation_token
      fail_delivery

      expect { invite(email, role_ids: ['', posted.id.to_s]) }.to raise_error(Net::ReadTimeout)

      expect(pending.reload.role_ids).to eq([held.id])
      expect(pending.invitation_token).to eq(earlier_token)
    end
  end

  it 'leaves no contact behind when linking fails, and links one on the next invitation' do
    allow_any_instance_of(Contact).to receive(:update!).and_wrap_original do |original, *args|
      original.call(*args)
      raise ActiveRecord::StatementInvalid
    end

    expect { invite(email) }.to raise_error(ActiveRecord::StatementInvalid)
    expect(Contact.where(email: email)).to be_empty

    allow_any_instance_of(Contact).to receive(:update!).and_call_original
    invitee = invite(email)

    expect(invitee.contact.email).to eq(email)
  end

  it "keeps the invited user's own contact when an unlinked contact has the same email" do
    unlinked = create(:contact, email: email)
    own = create(:contact, email: email)
    pending = User.invite!({ email: email, first_name: 'Ann', last_name: 'Vited', agency: agency, contact: own }, admin)

    invite(email)

    expect(pending.reload.contact.id).to eq(own.id)
    expect(unlinked.reload.user_id).to be_nil
  end

  it "stores the login address on a pending user's own contact, so mail reaches it" do
    own = create(:contact, email: 'old@greenriver.com')
    User.invite!({ email: email, first_name: 'Ann', last_name: 'Vited', agency: agency, contact: own }, admin)

    invitee = invite(email)

    expect(invitee.contact.id).to eq(own.id)
    expect(own.reload.email).to eq(email)
    expect { deliver_to(email) }.to change(Message.where(contact_id: own.id), :count).by(1)
  end

  describe 'phone number' do
    it 'is saved on a new contact' do
      expect(invite(email, phone: '555-0100').contact.phone).to eq('555-0100')
    end

    it 'replaces the number on an unlinked contact' do
      unlinked = create(:contact, email: email, phone: '555-0199')

      invite(email, phone: '555-0100')

      expect(unlinked.reload).to have_attributes(user_id: User.find_by(email: email).id, phone: '555-0100')
    end

    it 'keeps the number on an unlinked contact when left blank' do
      unlinked = create(:contact, email: email, phone: '555-0199')

      invite(email, phone: '')

      expect(unlinked.reload).to have_attributes(user_id: User.find_by(email: email).id, phone: '555-0199')
    end
  end

  describe 'with an administrative role, which asks for a password first' do
    let(:password) { Digest::SHA256.hexdigest('abcd1234abcd') }
    let(:admin_role) { create(:role, can_edit_users: true) }

    def request_invitation
      sign_in admin
      post confirm_users_invitations_path, params: {
        user: {
          agency_id: agency.id,
          role_ids: ['', admin_role.id.to_s],
          contact_attributes: { first_name: 'Ann', last_name: 'Vited', phone: '555-0100', email: email },
        },
      }
    end

    def confirm_with_password(entered)
      form = Nokogiri::HTML(response.body).at_css(%(form[action="#{user_invitation_path}"]))
      pairs = form.css('input[name]').map { |input| [input['name'], input['value'].to_s] }
      fields = Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
      fields['user']['confirmation_password'] = entered
      post user_invitation_path, params: fields
    end

    it 'saves the phone number after a wrong password is corrected' do
      request_invitation
      confirm_with_password('wrong')
      expect(User.find_by(email: email)).to be_nil

      confirm_with_password(password)

      invitee = User.find_by(email: email)
      expect(invitee.contact.phone).to eq('555-0100')
      expect(invitee.roles).to contain_exactly(admin_role)
    end

    it 'leaves a rejected password out of the redrawn page' do
      request_invitation
      confirm_with_password('rejected-password')

      expect(response.body).to include('Incorrect password')
      expect(response.body).not_to include('rejected-password')
      password_inputs = Nokogiri::HTML(response.body).css('input[name="user[confirmation_password]"]')
      expect(password_inputs.map { |input| input['type'] }).to eq(['password'])
    end

    it 'shows the incorrect password message on the redrawn page only' do
      request_invitation
      confirm_with_password('wrong')
      expect(response.body).to include('Incorrect password')

      get admin_users_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('Incorrect password')
    end
  end
end
