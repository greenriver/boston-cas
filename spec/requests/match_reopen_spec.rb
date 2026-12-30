###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Reopening a match', type: :request do
  let(:route) { MatchRoutes::Default.first }
  let(:user) { create :user }
  let(:role) { create(:role, can_view_all_matches: true, can_reject_matches: true, can_reopen_matches: true) }
  let(:opportunity) { create :opportunity }
  let!(:match) { create_match }

  before(:each) do
    route.update!(allow_multiple_active_matches: false)
    user.roles << role
    sign_in user
    close(match, :canceled!, 'canceled')
  end

  def create_match
    create(:client_opportunity_match, match_route: route, opportunity: opportunity, active: true).tap do |new_match|
      new_match.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)
    end
  end

  def close(open_match, transition, decision_status)
    open_match.match_recommendation_dnd_staff_decision.update_columns(status: decision_status)
    ClientOpportunityMatch.find(open_match.id).public_send(transition)
  end

  def expect_refusal
    expect(response).to redirect_to(match_path(match))
    expect(flash[:alert]).to eq('This match cannot be reopened.')
    expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
  end

  it 'reopens the match and takes the vacancy out of matching' do
    expect(opportunity.reload.available_candidate).to eq(true)

    get match_reopen_path(match)

    expect(response).to redirect_to(match_path(match))
    expect(match.reload).to have_attributes(active: true, closed: false, closed_reason: nil)
    expect(opportunity.reload.available_candidate).to eq(false)
  end

  it "reopens the vacancy's own successful match" do
    successful_match = create_match
    confirmation = successful_match.confirm_match_success_dnd_staff_decision
    confirmation.update_columns(status: 'confirmed')
    close(successful_match, :succeeded!, 'accepted')
    expect(successful_match.reload).to have_attributes(active: false, closed: true, closed_reason: 'success')

    get match_reopen_path(successful_match)

    expect(successful_match.reload).to have_attributes(active: true, closed: false, closed_reason: nil)
    expect(confirmation.reload.status).to eq('pending')
    expect(opportunity.reload.available_candidate).to eq(false)
  end

  it 'refuses a user who can open the match but not reopen it' do
    role.update!(can_reopen_matches: false)

    get match_reopen_path(match)

    expect(response).to redirect_to(root_path)
    expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
  end

  context 'when the client is active in a match on another vacancy' do
    before { create(:client_opportunity_match, match_route: route, client: match.client, active: true) }

    it 'refuses when the route allows one active match per client' do
      route.update!(should_prevent_multiple_matches_per_client: true)

      get match_reopen_path(match)

      expect_refusal
    end

    it 'reopens the match when the route allows several active matches per client' do
      route.update!(should_prevent_multiple_matches_per_client: false)

      get match_reopen_path(match)

      expect(match.reload).to have_attributes(active: true, closed: false, closed_reason: nil)
    end
  end

  it 'refuses when another match is active and the route allows one' do
    create_match

    get match_reopen_path(match)

    expect_refusal
  end

  [true, false].each do |allow_multiple|
    it "refuses when another match filled the vacancy with allow_multiple_active_matches #{allow_multiple}" do
      route.update!(allow_multiple_active_matches: allow_multiple)
      close(create_match, :succeeded!, 'accepted')

      get match_reopen_path(match)

      expect_refusal
    end
  end

  it 'refuses when another match fills the vacancy while the request waits for the lock' do
    allow_any_instance_of(Opportunity).to receive(:with_lock).and_wrap_original do |with_lock, *args, &block|
      close(create_match, :succeeded!, 'accepted')
      with_lock.call(*args, &block)
    end

    get match_reopen_path(match)

    expect_refusal
  end

  it 'explains on the match page that another match filled the vacancy' do
    close(create_match, :succeeded!, 'accepted')

    get match_path(match)

    expect(response.body).to include('This match cannot be reopened', 'Another match has filled this vacancy.')
  end
end
