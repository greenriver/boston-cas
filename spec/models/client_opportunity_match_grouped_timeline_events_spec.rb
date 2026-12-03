###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ClientOpportunityMatch, type: :model do
  describe '#grouped_timeline_events' do
    include ActiveJob::TestHelper

    let(:route) { MatchRoutes::Default.first.tap { |r| r.update!(send_notifications: false) } }
    let(:match) { create(:client_opportunity_match, match_route: route) }
    let(:author) { create(:contact) }
    let(:contact_x) { create(:contact).tap { |c| create(:user, contact: c) } }
    let(:contact_y) { create(:contact).tap { |c| create(:user, contact: c) } }
    let(:contact_w) { create(:contact).tap { |c| create(:user, contact: c) } }
    let(:contact_z) { create(:contact).tap { |c| create(:user, contact: c) } }

    around do |example|
      travel_to(Time.zone.local(2026, 3, 4, 9, 0, 0)) { example.run }
    end

    def add_note(text)
      create(:match_note, match: match, contact: author, note: text)
    end

    def email_note(text, *recipients)
      recipients.each do |contact|
        Notifications::NoteSent.create_for_match!(match_id: match.id, contact_id: contact.id, note: text)
      end
    end

    def fresh_rows
      described_class.find(match.id).grouped_timeline_events
    end

    def note_sent_rows
      fresh_rows.select { |row| row.name == 'Note sent' }
    end

    it 'gives each note on the same day its own row listing only that note\'s recipients' do
      add_note('first')
      travel 1.second
      email_note('first', contact_x, contact_y)
      travel_to(Time.zone.local(2026, 3, 4, 12, 0, 0))
      create(:match_note, match: create(:client_opportunity_match, match_route: route), contact: author)
      travel_to(Time.zone.local(2026, 3, 4, 13, 0, 0))
      email_note('first', contact_w)
      travel_to(Time.zone.local(2026, 3, 4, 14, 0, 0))
      note_b = add_note('second')
      travel 1.second
      email_note('second', contact_z)

      rows = note_sent_rows

      expect(rows.map { |row| row.contacts.map(&:id) }).to contain_exactly(
        contain_exactly(contact_x.id, contact_y.id, contact_w.id),
        [contact_z.id],
      )
      row_b = rows.find { |row| row.contacts == [contact_z] }
      expect(row_b.timestamp).to be > note_b.created_at
    end

    it 'keeps a deleted note\'s deliveries in their own row' do
      add_note('first')
      travel 1.second
      email_note('first', contact_x)
      travel 1.minute
      note_b = add_note('second')
      travel 1.second
      email_note('second', contact_y)
      note_b.remove_note!

      rows = note_sent_rows

      expect(rows.map { |row| row.contacts.map(&:id) }).to contain_exactly([contact_x.id], [contact_y.id])
    end

    it 'shows a single-recipient note as an ungrouped row naming the contact' do
      add_note('only')
      travel 1.second
      email_note('only', contact_x)

      rows = note_sent_rows

      expect(rows.size).to eq(1)
      expect(rows.first.grouped).to be(false)
      expect(rows.first.contact_display).to eq(contact_x.name)
    end

    it 'still collapses same-day deliveries of one non-note notification into one row' do
      add_note('earlier')
      travel 1.second
      [contact_x, contact_y].each do |contact|
        notification = Notifications::MatchInitiationForManualNotification.create!(match: match, recipient: contact)
        notification.record_delivery_event!
        travel 1.second
      end
      email_note('earlier', contact_z)

      rows = fresh_rows.select { |row| row.name == Notifications::MatchInitiationForManualNotification.new.event_label }

      expect(rows.size).to eq(1)
      expect(rows.first.grouped).to be(true)
      expect(rows.first.contacts).to contain_exactly(contact_x, contact_y)
      expect(note_sent_rows.map(&:contacts)).to eq([[contact_z]])
    end

    it 'keeps the contact of a note email whose notification row is missing, in its own date-keyed row' do
      add_note('first')
      travel 1.second
      email_note('first', contact_x)
      travel 1.second
      email_note('first', contact_y)
      Notifications::NoteSent.where(recipient_id: contact_y.id).delete_all

      rows = fresh_rows.select { |row| row.event.is_a?(MatchEvents::NotificationDelivery) }

      expect(rows.map { |row| row.contacts.map(&:id) }).to contain_exactly([contact_x.id], [contact_y.id])
    end
  end
end
