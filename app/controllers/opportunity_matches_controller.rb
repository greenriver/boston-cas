###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class OpportunityMatchesController < ApplicationController
  include ConfirmedMatchCancellation

  before_action :authenticate_user!
  before_action :find_opportunity!
  before_action :require_access_to_opportunity!
  before_action :require_can_activate_matches!, only: [:create, :update]
  before_action :set_heading
  before_action :set_show_confidential_names

  def index
    clients_for_route = Client.available_for_matching(@opportunity.match_route)
    @actives = @opportunity.active_matches.map(&:client).compact
    @availables = @opportunity.matching_clients(clients_for_route)
    @matches = (@actives + @availables).uniq
    @sub_program = @opportunity.sub_program
    @program = @sub_program.program
    @exporter = PrioritizedClientsExporter.new(
      active_matches: @actives,
      available_matches: @availables,
      opportunity: @opportunity,
      current_user: current_user,
      confidential_override: show_confidential_names?,
    )

    respond_to do |format|
      format.html
      format.csv do
        return not_authorized! unless current_user.can_activate_matches?

        send_data @exporter.to_csv, filename: "prioritized-clients-#{@opportunity.id}-#{Time.now.strftime('%Y-%m-%d')}.csv"
      end
    end
  end

  def closed
    @matches = @opportunity.closed_matches
    @match_state = :closed_matches
    @opportunities = @opportunity.class.where(id: @opportunity.id)
    @sub_program = @opportunity.sub_program
    @program = @sub_program.program
    @match_ids = @matches.pluck(:id)
  end

  def create
    return not_authorized! unless @opportunity.match_route.allow_multiple_active_matches

    client_ids_to_activate = params[:checkboxes]&.select { |_key, value| value == '1' }&.keys&.map(&:to_i)

    # Eligibility is checked under the lock so that simultaneous requests can't activate the same client twice.
    @opportunity.with_lock do
      eligible_client_ids(client_ids_to_activate || []).each do |client_id|
        match = ClientOpportunityMatch.where(client_id: client_id, opportunity_id: @opportunity, closed: false).
          first_or_create(create_match_attributes(client_id))
        match.activate!(touch_referral_event: @opportunity.match_route.auto_initialize_event?, user: current_user)
      end
    end
    redirect_to opportunity_matches_path(@opportunity)
  end

  def update
    client_id = params[:id].to_i

    # Eligibility is checked under the lock so that simultaneous requests can't each leave a match active.
    match = @opportunity.with_lock do
      next unless eligible_client_ids([client_id]).include?(client_id)

      unless @opportunity.match_route.allow_multiple_active_matches
        next redirect_for_changed_matches(opportunity_matches_path(@opportunity)) if unconfirmed_active_matches?

        @opportunity.active_matches.each do |active_match|
          MatchEvents::DecisionAction.create(match_id: active_match.id, decision_id: active_match.current_decision.id, action: :canceled, contact_id: current_user.contact&.id)
          active_match.poached!
        end
      end

      new_match = ClientOpportunityMatch.create(create_match_attributes(client_id))
      new_match.activate!(touch_referral_event: @opportunity.match_route.auto_initialize_event?, user: current_user)
      new_match
    end
    return if performed?
    return not_authorized! unless match

    redirect_to match_path match
  end

  def create_match_attributes(client_id)
    client = Client.find(client_id)

    universe_state = {
      requirements: @opportunity.requirements_for_archive,
      services: @opportunity.services_for_archive,
      opportunity: @opportunity.opportunity_details.opportunity_for_archive,
      client: client.prepare_for_archive,
    }

    return {
      opportunity: @opportunity,
      client: client,
      match_route: @opportunity.match_route,
      universe_state: universe_state,
    }
  end

  helper_method :prioritized_column_labels, :prioritized_column_values, :match_routes, :active_client_ids

  def prioritized_column_labels
    @exporter.prioritized_column_labels
  end

  def prioritized_column_values(client)
    @exporter.prioritized_column_values(client)
  end

  def match_routes(client)
    @exporter.match_routes(client)
  end

  def active_client_ids
    @exporter.active_client_ids
  end

  def show_confidential_names?
    @show_confidential_names
  end
  helper_method :show_confidential_names?

  private

  def require_access_to_opportunity!
    not_authorized! unless @opportunity.show_alternate_clients_to?(current_user) &&
        @opportunity.visible_by?(current_user)
  end

  def can_activate_match?
    @opportunity.match_activatable_by?(current_user)
  end
  helper_method :can_activate_match?

  def require_can_activate_matches!
    not_authorized! unless can_activate_match?
  end

  def set_show_confidential_names
    @show_confidential_names = can_view_client_confidentiality? && params[:confidential_override].present?
  end

  # Call under the vacancy's lock: the before_action's check can be out of date by the time the lock is granted.
  def eligible_client_ids(requested_ids)
    return [] unless can_activate_match?

    eligible = @opportunity.matching_clients(Client.available_for_matching(@opportunity.match_route)).
      where(id: requested_ids).pluck(:id)
    eligible - @opportunity.active_matches.pluck(:client_id)
  end

  def find_opportunity!
    @opportunity = Opportunity.find params[:opportunity_id]
  end

  def set_heading
    @heading = 'Eligible Clients for Vacancy'
  end
end
