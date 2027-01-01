###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ImmediateMailer, type: :mailer do
  def message_for(contact)
    create(:message, contact: contact)
  end

  def send_immediately(message, address = message.contact.email)
    -> { described_class.immediate(message, address).deliver_now }
  end

  describe '.immediate' do
    it 'sends when the recipient has an active user' do
      contact = create(:contact, email: 'active@example.com')
      create(:user, contact: contact)

      expect(&send_immediately(message_for(contact))).to change { ActionMailer::Base.deliveries.size }.by(1)
    end

    it 'does not send when the recipient has an inactive user' do
      contact = create(:contact, email: 'inactive@example.com')
      create(:user, contact: contact, active: false)

      expect(&send_immediately(message_for(contact))).not_to(change { ActionMailer::Base.deliveries.size })
    end

    it 'does not send when the recipient contact has no user' do
      contact = create(:contact, email: 'no-user@example.com')

      expect(&send_immediately(message_for(contact))).not_to(change { ActionMailer::Base.deliveries.size })
    end

    it 'does not send when the message contact has been deleted' do
      contact = create(:contact, email: 'deleted@example.com')
      create(:user, contact: contact)
      message = message_for(contact)
      contact.destroy
      create(:user, contact: create(:contact, email: 'deleted@example.com'))

      expect(&send_immediately(message.reload, 'deleted@example.com')).not_to(change { ActionMailer::Base.deliveries.size })
    end
  end

  describe 'database delivery to an address held by several contacts' do
    let(:address) { 'shared@example.com' }

    def deliver
      mail = Mail.new(to: address, from: 'cas@example.com', subject: 'Match update', body: 'Hello')
      Mail::DatabaseDelivery.new({}).deliver!(mail)
    end

    {
      'an unlinked contact' => -> { create(:contact, email: address) },
      "an inactive user's contact" => -> { create(:user, active: false, contact: create(:contact, email: address)) },
    }.each do |duplicate, build_duplicate|
      it "still sends to the active user when #{duplicate} is older" do
        instance_exec(&build_duplicate)
        recipient = create(:user, contact: create(:contact, email: address))

        expect { deliver }.to change { ActionMailer::Base.deliveries.size }.by(1)
        expect(Message.sole.contact_id).to eq(recipient.contact.id)
      end
    end
  end
end
