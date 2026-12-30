###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Responding to a match that closes while the request waits for the vacancy', type: :request do
  let(:route) { MatchRoutes::Default.first }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:voucher) { create(:voucher, sub_program: sub_program) }
  let(:opportunity) { create(:opportunity, voucher: voucher) }
  let(:user) { create(:user).tap { |u| u.roles << create(:admin_role) } }
  let!(:match) { create(:client_opportunity_match, match_route: route, opportunity: opportunity) }
  let!(:other_match) { create(:client_opportunity_match, match_route: route, opportunity: opportunity) }
  let(:decision) { match.confirm_match_success_dnd_staff_decision }

  before do
    # Client#non_hmis? queries DataSource.non_hmis, which has no seed row in the test
    # database, so it raises NoMethodError on nil.id unless stubbed.
    allow_any_instance_of(Client).to receive(:non_hmis?).and_return(false)
    route.update!(allow_multiple_active_matches: true)
    create(:match_decision_reason, name: MatchDecisionReasons::Base::VACANCY_FILLED_NAME)
    decision.initialize_decision!(send_notifications: false)
    opportunity.update!(available_candidate: false)
    sign_in user
  end

  # Runs the block just before the first vacancy lock is granted, as if another request had held it.
  def while_waiting_for_the_lock
    waiting = true
    allow_any_instance_of(Opportunity).to receive(:lock!).and_wrap_original do |lock, *args|
      if waiting
        waiting = false
        yield
      end
      lock.call(*args)
    end
  end

  def respond_with(status)
    patch match_decision_path(match, 'confirm_match_success_dnd_staff'), params: { decision: { status: status } }
  end

  ['rejected', 'confirmed'].each do |status|
    it "leaves the match canceled and the vacancy filled when the response is #{status}" do
      while_waiting_for_the_lock { ClientOpportunityMatch.find(other_match.id).succeeded! }

      respond_with(status)

      expect(response).to redirect_to(match_path(match))
      expect(flash[:error]).to eq('Sorry, that match has already been closed.')
      expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
      expect(other_match.reload.closed_reason).to eq('success')
      expect(decision.reload.status).to eq('canceled')
      expect(MatchEvents::DecisionAction.where(match_id: match.id).pluck(:action)).to eq(['canceled'])
      expect(opportunity.reload).to have_attributes(available: false, available_candidate: false)
    end
  end

  it 'records the response when the match is still open once the lock is granted' do
    respond_with('rejected')

    expect(flash[:notice]).to eq('Thank you, your response has been entered.')
    expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'rejected')
    expect(decision.reload.status).to eq('rejected')
  end
end
