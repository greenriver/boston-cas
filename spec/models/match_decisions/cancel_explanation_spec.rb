###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'MatchDecisions cancel explanation requirement', type: :model do
  let!(:route) { create(:default_route) }
  let(:match) { create(:client_opportunity_match, match_route: route) }
  let(:decision) { MatchDecisions::MatchRecommendationDndStaff.create!(match: match) }
  let(:reason) { create(:match_decision_reason, name: 'Client Deceased') }

  before do
    create(
      :match_decision_reason_assignment,
      route: route,
      match_decision_reason: reason,
      kind: MatchDecisionReasonAssignment::KIND_CANCEL,
      decision_type: decision.class.name,
      requires_explanation: true,
    )
  end

  it 'rejects a blank explanation submitted from the cancel form' do
    decision.assign_attributes(status: 'canceled', administrative_cancel_reason: reason, administrative_cancel_reason_other_explanation: '')

    expect(decision.valid?).to be(false)
    expect(decision.errors[:administrative_cancel_reason_other_explanation]).to contain_exactly("must be filled in if choosing 'Client Deceased'")
  end

  it 'accepts an explanation that was never set, as automatic cancellations leave it' do
    decision.assign_attributes(status: 'canceled', administrative_cancel_reason: reason, administrative_cancel_reason_other_explanation: nil)

    expect(decision.valid?).to be(true)
  end
end
