###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MatchDecisions::Nine::NineRecordVoucherDate, type: :model do
  let(:match) { create(:client_opportunity_match, match_route: MatchRoutes::Nine.first) }
  let(:decision) { match.nine_record_voucher_date_decision }
  let(:contact) { create(:user).contact }

  def recorded_events(status, rfta_submitted:)
    decision.assign_attributes(status: status, rfta_submitted: rfta_submitted)
    decision.record_action_event!(contact: contact)
    match.decision_actions.pluck(:action, :contact_id, :decision_id)
  end

  describe '#record_action_event!' do
    ['canceled', 'declined', 'back'].each do |status|
      it "records who responded #{status} when the RFTA box is not checked" do
        expect(recorded_events(status, rfta_submitted: '0')).to eq([[status, contact.id, decision.id]])
      end
    end

    it 'records nothing for an accept when the RFTA box is not checked' do
      expect(recorded_events('accepted', rfta_submitted: '0')).to eq([])
    end

    it 'records an accept when the RFTA box is checked' do
      expect(recorded_events('accepted', rfta_submitted: '1')).to eq([['accepted', contact.id, decision.id]])
    end
  end
end
