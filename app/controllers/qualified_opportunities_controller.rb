###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class QualifiedOpportunitiesController < ApplicationController
  include ConfirmedMatchCancellation

  before_action :authenticate_user!
  before_action :set_client
  before_action :require_this_clients_viewable!
  before_action :require_this_client_editable!, only: [:update]
  before_action :set_opportunity, only: [:update]
  before_action :require_can_activate_match!, only: [:update]

  def index
    @client_active_opportunity_ids = @client.active_matches.
      joins(:opportunity).
      pluck(Opportunity.arel_table[:id].as('id').to_sql)
    @opportunities = opportunity_scope.select do |opportunity|
      client_qualifies_for?(opportunity) && ! @client_active_opportunity_ids.include?(opportunity.id)
    end
    accessible_matches = ClientOpportunityMatch.active.accessible_by_user(current_user)
    @viewable_match_ids = accessible_matches.where(id: @client.active_matches.select(:id)).
      or(accessible_matches.where(opportunity_id: @opportunities.map(&:id))).
      pluck(:id).to_set
  end

  def update
    # Locked so that simultaneous requests can't each activate a match for this client.
    match = @opportunity.with_lock do
      existing_match = @opportunity.active_matches.find_by(client_id: @client.id)
      next existing_match if existing_match
      # The before_action's check can be out of date by the time the lock is granted.
      next unless @opportunity.match_activatable_by?(current_user) && client_qualifies_for?(@opportunity)

      unless @opportunity.match_route.allow_multiple_active_matches
        next redirect_for_changed_matches(client_qualified_opportunities_path(@client)) if unconfirmed_active_matches?

        cancel_other_matches
      end
      activate_match
    end
    return if performed?
    return redirect_to(match_path(match)) if match

    redirect_to(
      client_qualified_opportunities_path(@client),
      alert: "#{@client.full_name} can no longer be matched to vacancy #{@opportunity.id}. No matches were changed.",
    )
  end

  private def client_qualifies_for?(opportunity)
    client_available_on?(opportunity.match_route) && opportunity.matches_client?(@client)
  end

  # Client.available_for_matching would also exclude clients who are active in another match on
  # the route, and this page lets staff activate those.
  private def client_available_on?(route)
    @client_available_on ||= {}
    @client_available_on.fetch(route.id) do |route_id|
      @client_available_on[route_id] = Client.available.available_as_candidate(route).exists?(@client.id)
    end
  end

  private def cancel_other_matches
    @opportunity.active_matches.each do |active_match|
      MatchEvents::DecisionAction.create(match_id: active_match.id, decision_id: active_match.current_decision.id, action: :canceled, contact_id: current_user.contact&.id)
      active_match.poached!
    end
  end

  private def activate_match
    universe_state = {
      requirements: @opportunity.requirements_for_archive,
      services: @opportunity.services_for_archive,
      opportunity: @opportunity.opportunity_details.opportunity_for_archive,
      client: @client.prepare_for_archive,
    }
    match = @client.candidate_matches.create(
      opportunity: @opportunity,
      client: @client,
      match_route: @opportunity.match_route,
      universe_state: universe_state,
    )
    match.activate!(touch_referral_event: @opportunity.match_route.auto_initialize_event?, user: current_user)
    match
  end

  def set_client
    @client = client_scope.find params[:client_id].to_i
  end

  def set_opportunity
    @opportunity = opportunity_scope.find params[:id].to_i
  end

  def opportunity_scope
    Opportunity.available_for_poaching.joins(sub_program: :program).
      merge(Program.where(match_route_id: MatchRoutes::Base.active.select(:id))).
      order(Program.arel_table[:name].asc, SubProgram.arel_table[:name].asc, id: :asc)
  end

  def client_scope
    Client.accessible_by_user(current_user)
  end

  def require_this_clients_viewable!
    not_authorized! unless @client.accessible_by_user?(current_user)
  end

  def require_this_client_editable!
    not_authorized! unless @client.editable_by?(current_user)
  end

  def require_can_activate_match!
    not_authorized! unless @opportunity.match_activatable_by?(current_user)
  end
end
