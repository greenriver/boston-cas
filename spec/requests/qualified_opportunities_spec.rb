###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Qualified opportunities', type: :request do
  let!(:active_route) do
    MatchRoutes::Default.first.tap do |r|
      r.update!(active: true)
      MatchRoutes::Base.where.not(id: r.id).update_all(active: false)
    end
  end
  let!(:inactive_route) { MatchRoutes::Four.first.tap { |r| r.update!(active: false) } }
  let!(:client) { create :client }
  let!(:active_route_opportunity) do
    create :opportunity, voucher: create(:voucher, sub_program: create(:sub_program, program: create(:program, match_route: active_route)))
  end
  let!(:inactive_route_opportunity) do
    create :opportunity, voucher: create(:voucher, sub_program: create(:sub_program, program: create(:program, match_route: inactive_route)))
  end
  let(:user) { create :user }

  def opportunity_link(opportunity)
    %(href="#{opportunity_matches_path(opportunity)}")
  end

  def parsed_table
    Nokogiri::HTML(response.body).at_css('table')
  end

  before(:each) { sign_in user }

  def activate_link(opportunity)
    %(href="#{client_qualified_opportunity_path(client, opportunity)}")
  end

  def activate_confirmation(opportunity)
    activate_button(opportunity)['data-confirm']
  end

  def activate_button(opportunity)
    Nokogiri::HTML(response.body).at_css(%(a[href^="#{client_qualified_opportunity_path(client, opportunity)}"]))
  end

  # Two active matches on one vacancy: the first is past its first step, the second is not.
  def create_other_matches
    advanced, unstarted = Array.new(2) do
      create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, client: create(:client, first_name: 'Zelda', last_name: 'Quimby'), active: true)
    end
    advanced.match_recommendation_dnd_staff_decision.update_columns(status: 'accepted')
    advanced.match_recommendation_shelter_agency_decision.initialize_decision!(send_notifications: false)
    unstarted.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)
    [advanced, unstarted]
  end

  context 'when the user can edit all clients and activate matches' do
    before(:each) { user.roles << create(:role, can_view_all_clients: true, can_edit_all_clients: true, can_activate_matches: true) }

    describe 'GET index' do
      it 'lists opportunities on active routes and omits those on inactive routes' do
        get client_qualified_opportunities_path(client_id: client.id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(opportunity_link(active_route_opportunity))
        expect(response.body).not_to include(opportunity_link(inactive_route_opportunity))
      end

      it 'offers activation only for vacancies whose voucher is available' do
        unavailable_opportunity = create(
          :opportunity,
          voucher: create(:voucher, available: false, sub_program: create(:sub_program, program: create(:program, match_route: active_route))),
        )

        get client_qualified_opportunities_path(client_id: client.id)

        expect(response.body).to include(activate_link(active_route_opportunity))
        expect(response.body).to include(opportunity_link(unavailable_opportunity))
        expect(response.body).not_to include(activate_link(unavailable_opportunity))
      end

      it 'activates without a confirmation when the vacancy has no active match' do
        get client_qualified_opportunities_path(client_id: client.id)

        expect(activate_confirmation(active_route_opportunity)).to be_nil
      end

      context 'when the vacancy has other active matches' do
        let!(:other_matches) { create_other_matches }
        let(:match_labels) do
          advanced, unstarted = other_matches
          [
            "Match ID: #{advanced.id} (#{advanced.match_recommendation_shelter_agency_decision.step_name})",
            "Match ID: #{unstarted.id} (#{unstarted.match_recommendation_dnd_staff_decision.step_name})",
          ]
        end

        def listed_matches
          parsed_table.css('.qualified-opportunity__match').map { |node| node.text.squish }
        end

        it 'lists each match with its current step and without the client name' do
          get client_qualified_opportunities_path(client_id: client.id)

          expect(listed_matches).to match_array(match_labels)
          expect(response.body).not_to match(/Zelda|Quimby/)
        end

        it 'links only the matches the user can open' do
          opened, unopened = other_matches
          opened.shelter_agency_contacts << user.contact

          get client_qualified_opportunities_path(client_id: client.id)

          expect(response.body).to include(%(href="#{match_path(opened)}"))
          expect(response.body).not_to include(%(href="#{match_path(unopened)}"))
        end

        it 'links a match before its first client step only for a user who can reject matches' do
          _advanced, unstarted = other_matches
          unstarted.shelter_agency_contacts << user.contact

          get client_qualified_opportunities_path(client_id: client.id)
          expect(response.body).not_to include(%(href="#{match_path(unstarted)}"))

          user.roles << create(:role, can_reject_matches: true)
          get client_qualified_opportunities_path(client_id: client.id)
          expect(response.body).to include(%(href="#{match_path(unstarted)}"))
        end

        it 'confirms which matches will be canceled when the route allows a single active match' do
          active_route.update!(allow_multiple_active_matches: false)

          get client_qualified_opportunities_path(client_id: client.id)

          expect(activate_confirmation(active_route_opportunity)).to include('will be canceled', *match_labels)
        end

        it 'activates without a confirmation when the route allows multiple active matches' do
          active_route.update!(allow_multiple_active_matches: true)

          get client_qualified_opportunities_path(client_id: client.id)

          expect(listed_matches).to match_array(match_labels)
          expect(activate_confirmation(active_route_opportunity)).to be_nil
        end
      end

      it "links only the client's own active matches that the user can open" do
        at_client_step, unstarted, not_a_contact = Array.new(3) { create(:client_opportunity_match, match_route: active_route, client: client, active: true) }
        [at_client_step, not_a_contact].each { |match| match.match_recommendation_shelter_agency_decision.initialize_decision!(send_notifications: false) }
        unstarted.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)
        [at_client_step, unstarted].each { |match| match.shelter_agency_contacts << user.contact }

        get client_qualified_opportunities_path(client_id: client.id)

        alert = Nokogiri::HTML(response.body).at_css('.alert-info')
        expect(alert.css('a').map { |link| link['href'] }).to eq([match_path(at_client_step)])
        expect(alert.text).to include("Match ID: #{unstarted.id}", "Match ID: #{not_a_contact.id}")
      end

      it 'lists no vacancies for an unavailable client' do
        client.update!(available: false)

        get client_qualified_opportunities_path(client_id: client.id)

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include(opportunity_link(active_route_opportunity))
      end

      it 'omits only the vacancies on a route the client is blocked from' do
        inactive_route.update!(active: true)
        create(:unavailable_as_candidate_for, client: client, match_route_type: active_route.type)

        get client_qualified_opportunities_path(client_id: client.id)

        expect(response.body).not_to include(opportunity_link(active_route_opportunity))
        expect(response.body).to include(opportunity_link(inactive_route_opportunity))
      end

      it 'omits the match route column when only one route is active' do
        get client_qualified_opportunities_path(client_id: client.id)

        headers = parsed_table.css('thead th').map(&:text)
        cells = parsed_table.css('tbody tr').first.css('td, th')
        expect(headers).not_to include('Match Route')
        expect(cells.size).to eq(headers.size)
      end

      context 'when more than one route is active' do
        before(:each) { MatchRoutes::ProviderOnly.first.update!(active: true) }

        it 'shows the match route title under the match route column' do
          get client_qualified_opportunities_path(client_id: client.id)

          headers = parsed_table.css('thead th').map(&:text)
          cells = parsed_table.css('tbody tr').first.css('td, th').map(&:text)
          expect(cells.size).to eq(headers.size)
          expect(cells[headers.index('Match Route')]).to eq(active_route.title)
        end
      end
    end

    describe 'PATCH update' do
      it 'creates a match for the client on an active-route opportunity' do
        expect do
          patch client_qualified_opportunity_path(client, active_route_opportunity)
        end.to change { ClientOpportunityMatch.where(client: client, opportunity: active_route_opportunity).count }.by(1)

        match = ClientOpportunityMatch.find_by!(client: client, opportunity: active_route_opportunity)
        expect(response).to redirect_to(match_path(match))
      end

      context 'when another client has an unstarted match on the opportunity' do
        let(:other_match) do
          create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, client: create(:client), active: true)
        end

        before(:each) { other_match.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false) }

        def activate(confirmed_match_ids: [other_match.id])
          patch client_qualified_opportunity_path(client, active_route_opportunity, confirmed_match_ids: confirmed_match_ids)
        end

        context 'when the route allows a single active match' do
          before(:each) { active_route.update!(allow_multiple_active_matches: false, should_cancel_other_matches: false) }

          it 'cancels the other match, records who canceled it, and leaves only the new match active' do
            activate

            expect(other_match.reload).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
            expect(other_match.decision_actions.pluck(:action, :contact_id, :decision_id)).
              to eq([['canceled', user.contact.id, other_match.match_recommendation_dnd_staff_decision.id]])
            expect(active_route_opportunity.reload.active_matches.map(&:client)).to eq([client])
          end

          it 'cancels the matches named in the confirmation when the link on the page is followed' do
            get client_qualified_opportunities_path(client_id: client.id)
            patch activate_button(active_route_opportunity)['href']

            expect(other_match.reload).to have_attributes(active: false, closed_reason: 'canceled')
            expect(active_route_opportunity.reload.active_matches.map(&:client)).to eq([client])
          end

          it 'changes nothing when an active match was not in the confirmation' do
            confirmed_match = create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, active: true)
            confirmed_match.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)

            activate(confirmed_match_ids: [confirmed_match.id])

            expect(response).to redirect_to(client_qualified_opportunities_path(client))
            expect(flash[:alert]).to eq("The active matches on vacancy #{active_route_opportunity.id} have changed. No matches were changed.")
            expect(active_route_opportunity.reload.active_matches).to contain_exactly(other_match, confirmed_match)
            expect(ClientOpportunityMatch.where(client: client)).to be_empty
          end

          it 'changes nothing when a match was activated after the page showed none' do
            activate(confirmed_match_ids: nil)

            expect(response).to redirect_to(client_qualified_opportunities_path(client))
            expect(active_route_opportunity.reload.active_matches).to contain_exactly(other_match)
          end

          it 'activates the client when a confirmed match has since closed' do
            closed_match = create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, active: false, closed: true, closed_reason: 'canceled')

            activate(confirmed_match_ids: [other_match.id, closed_match.id])

            expect(active_route_opportunity.reload.active_matches.map(&:client)).to eq([client])
          end

          it 'keeps the other match and the vacancy available when activation fails' do
            allow_any_instance_of(MatchDecisions::MatchRecommendationDndStaff).
              to receive(:initialize_decision!).and_raise('activation failed')

            expect { activate }.to raise_error('activation failed')

            expect(other_match.reload).to have_attributes(active: true, closed: false, closed_reason: nil)
            expect(other_match.decision_actions.count).to eq(0)
            expect(ClientOpportunityMatch.where(client: client).count).to eq(0)
            expect(Opportunity.available_for_poaching).to include(active_route_opportunity)
          end
        end

        context 'when the route allows multiple active matches' do
          let(:advanced_match) do
            create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, client: create(:client), active: true)
          end

          before(:each) do
            active_route.update!(allow_multiple_active_matches: true, should_cancel_other_matches: true)
            advanced_match.match_recommendation_dnd_staff_decision.update!(status: 'accepted')
            advanced_match.match_recommendation_shelter_agency_decision.initialize_decision!(send_notifications: false)
          end

          it 'keeps both the unstarted and the advanced match active' do
            activate(confirmed_match_ids: nil)

            expect(active_route_opportunity.reload.active_matches.map(&:client)).
              to contain_exactly(other_match.client, advanced_match.client, client)
            expect(MatchEvents::DecisionAction.where(match_id: [other_match.id, advanced_match.id]).count).to eq(0)
          end
        end
      end

      [true, false].each do |allow_multiple|
        it "opens the client's existing match when submitted again with allow_multiple_active_matches #{allow_multiple}" do
          active_route.update!(allow_multiple_active_matches: allow_multiple)
          patch client_qualified_opportunity_path(client, active_route_opportunity)
          match = ClientOpportunityMatch.find_by!(client: client, opportunity: active_route_opportunity)

          patch client_qualified_opportunity_path(client, active_route_opportunity)

          expect(response).to redirect_to(match_path(match))
          expect(ClientOpportunityMatch.where(client: client, opportunity: active_route_opportunity)).to contain_exactly(match)
          expect(match.reload).to have_attributes(active: true, closed: false)
        end
      end

      it "keeps the vacancy's active matches when the client no longer qualifies" do
        active_route.update!(allow_multiple_active_matches: false)
        other_matches = create_other_matches
        RejectedMatch.create!(client_id: client.id, opportunity_id: active_route_opportunity.id)

        patch client_qualified_opportunity_path(client, active_route_opportunity)

        expect(response).to redirect_to(client_qualified_opportunities_path(client))
        expect(flash[:alert]).to eq("#{client.full_name} can no longer be matched to vacancy #{active_route_opportunity.id}. No matches were changed.")
        expect(active_route_opportunity.reload.active_matches).to match_array(other_matches)
        expect(ClientOpportunityMatch.where(client: client)).to be_empty
      end

      {
        'is unavailable' => -> { client.update!(available: false) },
        "is blocked from the vacancy's route" => -> { create(:unavailable_as_candidate_for, client: client, match_route_type: active_route.type) },
      }.each do |description, make_unavailable|
        it "refuses a client who #{description} and keeps the vacancy's active matches" do
          active_route.update!(allow_multiple_active_matches: false)
          other_matches = create_other_matches
          instance_exec(&make_unavailable)

          patch client_qualified_opportunity_path(client, active_route_opportunity)

          expect(response).to redirect_to(client_qualified_opportunities_path(client))
          expect(active_route_opportunity.reload.active_matches).to match_array(other_matches)
          expect(ClientOpportunityMatch.where(client: client)).to be_empty
        end
      end

      it 'refuses the client when another match filled the vacancy while the request waited for the lock' do
        allow_any_instance_of(Opportunity).to receive(:with_lock).and_wrap_original do |with_lock, *args, &block|
          filled_by = create(:client_opportunity_match, match_route: active_route, opportunity: Opportunity.find(active_route_opportunity.id))
          filled_by.activate!
          filled_by.succeeded!
          with_lock.call(*args, &block)
        end

        patch client_qualified_opportunity_path(client, active_route_opportunity)

        expect(response).to redirect_to(client_qualified_opportunities_path(client))
        expect(flash[:alert]).to include("can no longer be matched to vacancy #{active_route_opportunity.id}")
        expect(ClientOpportunityMatch.where(client: client)).to be_empty
        expect(active_route_opportunity.reload.active_matches).to be_empty
      end

      it 'activates a client who is active in a match on another vacancy' do
        elsewhere = create(:client_opportunity_match, match_route: active_route, client: client, active: true)

        patch client_qualified_opportunity_path(client, active_route_opportunity)

        expect(ClientOpportunityMatch.active.where(client: client).map(&:opportunity)).
          to contain_exactly(elsewhere.opportunity, active_route_opportunity)
      end

      it "opens the client's existing match when that match blocks the client from the route" do
        active_route.update!(routes_parked_on_active_match: [active_route.type])
        patch client_qualified_opportunity_path(client, active_route_opportunity)
        match = ClientOpportunityMatch.find_by!(client: client, opportunity: active_route_opportunity)

        patch client_qualified_opportunity_path(client, active_route_opportunity)

        expect(response).to redirect_to(match_path(match))
      end

      it 'refuses an opportunity on an inactive route' do
        expect do
          patch client_qualified_opportunity_path(client, inactive_route_opportunity)
        end.not_to(change { ClientOpportunityMatch.count })

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  context 'when the user has no contact record' do
    let(:user) { create(:user, contact: nil) }

    before(:each) { user.roles << create(:role, can_view_all_clients: true, can_view_all_matches: true, can_reject_matches: true) }

    it "lists the vacancy's other matches without linking to them" do
      other_matches = create_other_matches

      get client_qualified_opportunities_path(client_id: client.id)

      expect(response.body).to include(opportunity_link(active_route_opportunity))
      other_matches.each do |match|
        expect(response.body).to include("Match ID: #{match.id}")
        expect(response.body).not_to include(%(href="#{match_path(match)}"))
      end
    end
  end

  context 'when the user can edit all clients but not activate matches' do
    before(:each) { user.roles << create(:role, can_view_all_clients: true, can_edit_all_clients: true) }

    it 'lists the vacancy without offering activation' do
      get client_qualified_opportunities_path(client_id: client.id)

      expect(response.body).to include(opportunity_link(active_route_opportunity))
      expect(response.body).not_to include(activate_link(active_route_opportunity))
    end

    it "refuses to create a match and keeps the vacancy's active match" do
      active_route.update!(allow_multiple_active_matches: false)
      other_match = create(:client_opportunity_match, match_route: active_route, opportunity: active_route_opportunity, client: create(:client), active: true)
      other_match.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)

      expect do
        patch client_qualified_opportunity_path(client, active_route_opportunity)
      end.not_to(change { ClientOpportunityMatch.where(client: client).count })

      expect(response).to redirect_to(root_path)
      expect(other_match.reload).to have_attributes(active: true, closed: false)
    end
  end

  context 'when the user can activate matches and view but not edit clients' do
    before(:each) { user.roles << create(:role, can_view_all_clients: true, can_activate_matches: true) }

    it 'refuses to create a match' do
      expect do
        patch client_qualified_opportunity_path(client, active_route_opportunity)
      end.not_to(change { ClientOpportunityMatch.count })

      expect(response).to redirect_to(root_path)
    end
  end

  context 'when the user cannot view clients' do
    before(:each) { user.roles << create(:role) }

    it 'does not render the client' do
      get client_qualified_opportunities_path(client_id: client.id)

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(opportunity_link(active_route_opportunity))
    end
  end
end
