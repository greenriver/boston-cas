###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'MatchHistory', type: :request do
  let(:route) { create(:default_route).tap { |r| r.update!(send_notifications: false) } }
  let(:match) { create(:client_opportunity_match, match_route: route) }
  let(:approver) { create(:user) }
  let(:approver_role) { create(:role, can_approve_matches: true, can_participate_in_matches: true) }
  let(:recipient) { create(:contact, first_name: 'Rhea', last_name: 'Recipient').tap { |c| create(:user, contact: c) } }
  let(:history_doc) { Nokogiri::HTML(response.body) }

  around do |example|
    travel_to(Time.zone.local(2026, 3, 4, 9, 0, 0)) { example.run }
  end

  before do
    approver.roles << approver_role
    ClientOpportunityMatchContact.create!(match: match, contact: approver.contact, dnd_staff: true)
    sign_in approver
  end

  it 'renders full-timestamp tooltips as plain text for note, progress update, and note-email rows' do
    create(:match_note, match: match, contact: approver.contact)
    travel_to(Time.zone.local(2026, 3, 4, 10, 0, 0))
    MatchProgressUpdates::Anyone.create!(
      match: match,
      contact: approver.contact,
      note: 'progress note',
      response: 'Client searching for unit',
      client_last_seen: Date.current,
      submitted_at: Time.current,
    )
    travel_to(Time.zone.local(2026, 3, 4, 11, 0, 0))
    Notifications::NoteSent.create_for_match!(match_id: match.id, contact_id: recipient.id, note: 'hello')

    get match_history_path(match)

    spans = history_doc.css('td.history--date span[data-bs-toggle="tooltip"]')
    zone = Time.zone.local(2026, 3, 4).strftime('%Z')
    # Two 9:00 rows: the note and the match's own creation event.
    expect(spans.map { |s| s['data-bs-title'] }).to contain_exactly(
      "03/04/2026 9:00:00 AM #{zone}",
      "03/04/2026 9:00:00 AM #{zone}",
      "03/04/2026 10:00:00 AM #{zone}",
      "03/04/2026 11:00:00 AM #{zone}",
    )
    expect(spans.map { |s| s['data-bs-html'] }).to all(be_nil)
    note_sent_row = history_doc.css('tr.history-row').find { |row| row.at_css('td.history--event-name')&.text&.include?('Note sent') }
    expect(note_sent_row.at_css('td.history--contact-name').text).to include('Rhea Recipient')
  end
end
