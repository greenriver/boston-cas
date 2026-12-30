###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Match activation is limited to the eligible client list', type: :request do
  let!(:contact) { create :macbeth }
  let!(:user) { create :user, contact: contact }
  let!(:prioritization_scheme) { create :priority_days_homeless }
  let!(:route) do
    route = MatchRoutes::Default.first
    route.update(match_prioritization: prioritization_scheme)
    route
  end
  let!(:match) { create :client_opportunity_match, active: false, match_route: route }
  let!(:project_client) { create :project_client, client_id: match.client.id }
  let(:opportunity) { match.opportunity }
  let(:eligible_client) { match.client }
  let!(:ineligible_client) do
    client = create :client, available: false
    create :project_client, client_id: client.id
    client
  end
  let!(:rejected_client) do
    client = create :client, available: true
    create :project_client, client_id: client.id
    RejectedMatch.create!(client_id: client.id, opportunity_id: opportunity.id)
    client
  end
  let!(:other_eligible_client) do
    client = create :client, available: true
    create :project_client, client_id: client.id
    client
  end
  let!(:role) do
    create :role,
           can_see_all_alternate_matches: true,
           can_edit_assigned_programs: true,
           can_view_assigned_programs: true,
           can_activate_matches: true
  end

  before(:each) do
    sign_in user
    EntityViewPermission.create(entity: match.program, agency: user.agency, editable: true)
    user.roles << role
  end

  def eligible_ids
    opportunity.matching_clients(Client.available_for_matching(route)).pluck(:id)
  end

  it 'starts with the eligible list excluding unavailable and rejected clients and the user seeing no clients' do
    expect(eligible_ids).to include(eligible_client.id, other_eligible_client.id)
    expect(eligible_ids).not_to include(ineligible_client.id, rejected_client.id)
    expect(Client.available_for_matching(route).pluck(:id)).to include(rejected_client.id)
    expect(Client.visible_by(user)).to be_empty
  end

  # Runs the block just before the controller gets the vacancy's lock, as if another request had held it.
  def while_waiting_for_the_lock
    allow_any_instance_of(Opportunity).to receive(:with_lock).and_wrap_original do |with_lock, *args, &block|
      yield
      with_lock.call(*args, &block)
    end
  end

  def fill_vacancy
    filled_by = create(:client_opportunity_match, opportunity: Opportunity.find(opportunity.id), match_route: route)
    filled_by.activate!
    filled_by.succeeded!
  end

  context 'when the route allows multiple active matches' do
    before { route.update!(allow_multiple_active_matches: true) }

    it 'leaves a match alone when another request activated it first' do
      while_waiting_for_the_lock do
        match.activate!
        match.match_recommendation_dnd_staff_decision.update_columns(status: 'accepted')
      end

      post opportunity_matches_path(opportunity), params: { checkboxes: { eligible_client.id.to_s => '1' } }

      expect(match.match_recommendation_dnd_staff_decision.reload.status).to eq('accepted')
      expect(ClientOpportunityMatch.where(client: eligible_client, opportunity: opportunity)).to contain_exactly(match)
    end

    it 'activates no one when another match filled the vacancy first' do
      while_waiting_for_the_lock { fill_vacancy }

      post opportunity_matches_path(opportunity), params: { checkboxes: { other_eligible_client.id.to_s => '1' } }

      expect(ClientOpportunityMatch.where(client: other_eligible_client)).to be_empty
      expect(opportunity.reload.active_matches).to be_empty
    end

    it 'does not activate a match for an available client rejected for the opportunity' do
      expect do
        post opportunity_matches_path(opportunity), params: { checkboxes: { rejected_client.id.to_s => '1' } }
      end.not_to(change { ClientOpportunityMatch.where(client: rejected_client, opportunity: opportunity).count })
    end

    it 'activates only the eligible client when posted together with a rejected client' do
      post opportunity_matches_path(opportunity), params: { checkboxes: { eligible_client.id.to_s => '1', rejected_client.id.to_s => '1' } }

      expect(ClientOpportunityMatch.find_by(client: eligible_client, opportunity: opportunity)&.active).to eq(true)
      expect(ClientOpportunityMatch.where(client: rejected_client, opportunity: opportunity)).to be_empty
    end

    it 'activates a match for a client on the eligible list' do
      post opportunity_matches_path(opportunity), params: { checkboxes: { eligible_client.id.to_s => '1' } }

      expect(ClientOpportunityMatch.find_by(client: eligible_client, opportunity: opportunity)&.active).to eq(true)
    end
  end

  context 'when the route allows a single active match' do
    it 'does not activate matches through the checkbox form' do
      post opportunity_matches_path(opportunity), params: { checkboxes: { eligible_client.id.to_s => '1' } }

      expect(match.reload.active).to eq(false)
    end

    it 'keeps the current active match when the requested client is available but rejected for the opportunity' do
      match.activate!
      patch opportunity_match_path(opportunity, rejected_client.id)

      expect(response).to redirect_to(root_path)
      expect(match.reload.active).to eq(true)
      expect(ClientOpportunityMatch.where(client: rejected_client)).to be_empty
    end

    it 'keeps the current active match when the requested client is unavailable for matching' do
      match.activate!
      patch opportunity_match_path(opportunity, ineligible_client.id)

      expect(response).to redirect_to(root_path)
      expect(match.reload.active).to eq(true)
      expect(ClientOpportunityMatch.where(client: ineligible_client)).to be_empty
    end

    it 'leaves the active match untouched when the requested client already holds it' do
      route.update!(should_prevent_multiple_matches_per_client: false)
      match.activate!
      patch opportunity_match_path(opportunity, eligible_client.id)

      expect(response).to redirect_to(root_path)
      expect(match.reload.active).to eq(true)
      expect(match.closed_reason).to be_nil
      expect(ClientOpportunityMatch.where(client: eligible_client, opportunity: opportunity).count).to eq(1)
    end

    def activate_button(client)
      Nokogiri::HTML(response.body).at_css(%(a[data-method="patch"][href^="#{opportunity_match_path(opportunity, client.id)}"]))
    end

    it 'cancels the current active match and activates the requested eligible client' do
      match.activate!
      get opportunity_matches_path(opportunity)
      patch activate_button(other_eligible_client)['href']

      expect(match.reload.closed_reason).to eq('canceled')
      expect(ClientOpportunityMatch.find_by(client: other_eligible_client, opportunity: opportunity)&.active).to eq(true)
    end

    it 'names every active match that will be canceled in the activate warning' do
      match.activate!
      second_match = create(:client_opportunity_match, opportunity: opportunity, match_route: route, active: true)
      get opportunity_matches_path(opportunity)

      expect(activate_button(other_eligible_client)['data-confirm']).
        to include("(name withheld — #{match.id})", "(name withheld — #{second_match.id})")
    end

    it 'changes nothing when a match was activated after the page showed none' do
      while_waiting_for_the_lock { match.activate! }

      patch opportunity_match_path(opportunity, other_eligible_client.id)

      expect(response).to redirect_to(opportunity_matches_path(opportunity))
      expect(flash[:alert]).to eq("The active matches on vacancy #{opportunity.id} have changed. No matches were changed.")
      expect(opportunity.reload.active_matches).to contain_exactly(match)
      expect(ClientOpportunityMatch.where(client: other_eligible_client)).to be_empty
    end

    it 'refuses the client when another request activated the same client first' do
      first_match = nil
      while_waiting_for_the_lock do
        first_match = create(:client_opportunity_match, client: other_eligible_client, opportunity: opportunity, match_route: route)
        first_match.activate!
      end

      patch opportunity_match_path(opportunity, other_eligible_client.id)

      expect(response).to redirect_to(root_path)
      expect(ClientOpportunityMatch.where(client: other_eligible_client, opportunity: opportunity)).to contain_exactly(first_match)
      expect(first_match.reload).to have_attributes(active: true, closed: false)
    end

    it 'refuses the client when another match filled the vacancy first' do
      while_waiting_for_the_lock { fill_vacancy }

      patch opportunity_match_path(opportunity, other_eligible_client.id)

      expect(response).to redirect_to(root_path)
      expect(ClientOpportunityMatch.where(client: other_eligible_client)).to be_empty
      expect(opportunity.reload.active_matches).to be_empty
    end

    it 'keeps the current active match when activating the requested client fails' do
      match.activate!
      allow_any_instance_of(MatchDecisions::MatchRecommendationDndStaff).
        to receive(:initialize_decision!).and_raise('activation failed')

      expect do
        patch opportunity_match_path(opportunity, other_eligible_client.id, confirmed_match_ids: [match.id])
      end.to raise_error('activation failed')

      expect(match.reload).to have_attributes(active: true, closed: false, closed_reason: nil)
      expect(match.decision_actions.count).to eq(0)
      expect(ClientOpportunityMatch.where(client: other_eligible_client, opportunity: opportunity).count).to eq(0)
    end

    it 'withholds the current active client name in the activate warning' do
      match.activate!
      get opportunity_matches_path(opportunity)

      expect(response.body).to include("cancel the current match involving (name withheld — #{match.id})")
      expect(response.body).not_to include(eligible_client.name)
    end

    it 'withholds the client name in the warning about its active matches elsewhere on the route' do
      route.update!(should_prevent_multiple_matches_per_client: false)
      create(:client_opportunity_match, client: other_eligible_client, match_route: route).activate!
      get opportunity_matches_path(opportunity)

      expect(response.body).to include("cancel all other active matches for (name withheld) on the #{route.title}")
      expect(response.body).not_to include(other_eligible_client.name)
    end
  end

  context 'when signed out' do
    before { sign_out user }

    it 'redirects to sign in for a missing opportunity id' do
      get opportunity_matches_path(opportunity_id: Opportunity.maximum(:id) + 1)
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe 'the CSV export' do
    context 'when the user has the activate matches permission' do
      it 'returns the export content' do
        get opportunity_matches_path(opportunity, format: :csv)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include('Remote ID')
      end

      it 'returns the export content when the voucher is unavailable' do
        opportunity.voucher.update!(available: false)
        get opportunity_matches_path(opportunity, format: :csv)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include('Remote ID')
      end
    end

    context 'when the user lacks the activate matches permission' do
      before { role.update!(can_activate_matches: false) }

      it 'redirects to root without the export content' do
        get opportunity_matches_path(opportunity, format: :csv)

        expect(response).to redirect_to(root_path)
        expect(response.body).not_to include('Remote ID')
      end
    end
  end
end
