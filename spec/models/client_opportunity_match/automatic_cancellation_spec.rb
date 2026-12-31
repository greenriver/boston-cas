###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ClientOpportunityMatch, type: :model do
  # allow_multiple_active_matches sends succeeded! down the path that cancels
  # other active matches on the opportunity instead of destroying them.
  let!(:route) { create(:default_route, allow_multiple_active_matches: true) }
  let(:user) { create(:user) }
  let(:opportunity) { create(:opportunity) }
  let!(:successful_match) { create(:client_opportunity_match, opportunity: opportunity, match_route: route, active: false) }

  before do
    opportunity.sub_program.program.update!(match_route: route)
    successful_match.activate!(user: user)
  end

  def require_explanation_for(reason_name, decision)
    reason = create(:match_decision_reason, name: reason_name)
    create(
      :match_decision_reason_assignment,
      route: route,
      match_decision_reason: reason,
      kind: MatchDecisionReasonAssignment::KIND_CANCEL,
      decision_type: decision.class.name,
      requires_explanation: true,
    )
    reason
  end

  describe '#succeeded!' do
    it 'cancels another active match on the opportunity when the route requires an explanation for the reason' do
      other_match = create(:client_opportunity_match, opportunity: opportunity, match_route: route, active: false)
      other_match.activate!(user: user)
      decision = other_match.current_decision
      reason = require_explanation_for(MatchDecisionReasons::Base::VACANCY_FILLED_NAME, decision)
      expect(decision.cancel_reasons_not_other_requiring_explanation).to include(reason.name)

      successful_match.succeeded!(user: user)

      decision.reload
      expect(other_match.reload.closed_reason).to eq('canceled')
      expect(decision.status).to eq('canceled')
      expect(decision.administrative_cancel_reason).to eq(reason)
      expect(decision.administrative_cancel_reason_other_explanation).to be_nil
    end

    it 'cancels a match that another request activated on the opportunity before the lock was granted' do
      create(:match_decision_reason, name: MatchDecisionReasons::Base::VACANCY_FILLED_NAME)
      other_match = create(:client_opportunity_match, opportunity: opportunity, match_route: route, active: false)
      allow_any_instance_of(Opportunity).to receive(:lock!).and_wrap_original do |lock, *args|
        ClientOpportunityMatch.find(other_match.id).activate!(user: user)
        lock.call(*args)
      end

      successful_match.succeeded!(user: user)

      closed_match = ClientOpportunityMatch.find_by(id: other_match.id)
      expect(closed_match).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
      expect(opportunity.reload.active_matches).to be_empty
    end

    it "cancels the client's match on another opportunity when the route requires an explanation for the reason" do
      other_match = create(:client_opportunity_match, client: successful_match.client, match_route: route, active: false)
      other_match.activate!(user: user)
      decision = other_match.current_decision
      reason = require_explanation_for(MatchDecisionReasons::Base::CLIENT_HOUSED_ELSEWHERE_NAME, decision)
      expect(decision.cancel_reasons_not_other_requiring_explanation).to include(reason.name)

      successful_match.succeeded!(user: user)

      decision.reload
      expect(other_match.reload.closed_reason).to eq('canceled')
      expect(decision.status).to eq('canceled')
      expect(decision.administrative_cancel_reason).to eq(reason)
      expect(decision.administrative_cancel_reason_other_explanation).to be_nil
    end
  end
end
