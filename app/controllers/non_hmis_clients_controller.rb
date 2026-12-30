###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'xlsxtream'
class NonHmisClientsController < ApplicationController
  include AjaxModalRails::Controller
  include MatchShow
  include Search
  before_action :load_client, only: [:show, :edit, :update, :new_assessment, :destroy, :shelter_location]
  before_action :require_can_edit_this_client!, only: [:edit, :update, :new_assessment, :destroy]
  before_action :load_neighborhoods
  before_action :load_contacts, only: [:new, :edit]
  before_action :set_active_filter, only: [:index, :search]
  around_action :with_skip_build_assessment_if_missing, only: [:index, :search]

  helper_method :non_hmis_client_search_queries_path

  def index
    # Handle search queries
    handle_search_query
    return if performed?

    filter_data
  end

  # This allows us to skip the build_assessment_if_missing method in the non_hmis_client model
  # which calls some attributes that are explicitly not loaded in the index action so sort will work
  private def with_skip_build_assessment_if_missing
    Current.skip_build_assessment_if_missing = true
    yield
  ensure
    Current.skip_build_assessment_if_missing = nil
  end

  def search
    @search_query = ClientSearchQuery.find(params[:id])
    return handle_invalid_query('Search query not found') if @search_query.nil?

    @search_query.touch

    filter_data

    render :index
  end

  private def handle_search_query
    return unless params[:q]&.strip.present?

    # When someone searches, capture the full context including filters
    # Make sure we capture the current state from the page, not just URL params
    permitted_params = ClientSearchQuery.permit_params(ActionController::Parameters.new(search_params))
    return unless permitted_params.present?

    @search_query = ClientSearchQuery.find_or_create_by_params(permitted_params, user: current_user)
    return if @search_query.errors.any?

    redirect_to search_path if request.get?
  rescue ActiveRecord::RecordInvalid
    # Handle validation errors gracefully
  end

  private def search_params
    # Setup some instance variables for sorting
    sorter
    {
      q: params[:q] || @search_query&.query_params&.[](:q),
      assessment: params[:assessment],
      available: params[:available],
      agency: params[:agency],
      family_member: params[:family_member],
      cohort: params[:cohort],
      sort: @column,
      direction: @direction,
    }.compact
  end

  def sanitized_search_params
    search_params.to_h.symbolize_keys.except(:q)
  end
  helper_method :sanitized_search_params

  private def handle_invalid_query(message)
    flash[:error] = message
    redirect_to non_hmis_client_index_path
    return
  end

  def filter_data
    # sort
    sort_order = sorter
    @sorted_by = sort_options.select do |m|
      m[:column] == @column && m[:direction] == @direction
    end.first&.try(:[], :title)
    # construct query
    @search = search_setup(scope: :text_search)
    @query = @search_string || @search_query&.query_params&.[](:q) # for the search form
    @non_hmis_clients = @search

    # filter
    @non_hmis_clients = @non_hmis_clients.where(agency: Agency.where(name: clean_agency)) if clean_agency.present?
    @non_hmis_clients = @non_hmis_clients.where('active_cohort_ids @> ?', clean_cohort) if clean_cohort.present?
    @non_hmis_clients = @non_hmis_clients.where(available: clean_available) unless clean_available.nil?
    @non_hmis_clients = @non_hmis_clients.family_member(clean_family_member) unless clean_family_member.nil?
    @non_hmis_clients = @non_hmis_clients.joins(:non_hmis_assessments).merge(NonHmisAssessment.where(type: clean_assessment)) if clean_assessment.present?

    respond_to do |format|
      format.html do
        # paginate
        @page = params[:page].presence || 1
        @non_hmis_clients = @non_hmis_clients.joins(:agency) if @column == 'agencies.name'
        @non_hmis_clients = @non_hmis_clients.reorder(sort_order).page(@page.to_i).per(25)

        # To avoid issues with DISTINCT and ORDER BY, the sort expression must be in the SELECT list.
        # We also want to exclude JSON columns as postgres gets really confused.
        a_t = NonHmisClient.arel_table
        columns = NonHmisClient.diet_columns.map do |col|
          a_t[col]
        end

        sort_expression = sort_order.split(/ASC|DESC/i).first.strip
        select_args = [Arel.sql(sort_expression)] + columns

        @non_hmis_clients = @non_hmis_clients.select(*select_args)
      end
      format.xlsx do
        download
      end
    end
  end

  private def search_scope
    client_source
  end

  def download
    io = StringIO.new
    xlsx = Xlsxtream::Workbook.new(io)
    xlsx.write_worksheet client_type do |sheet|
      sheet << client_source.new.download_headers
      seen = Set.new
      download_clients.each do |client|
        next if seen.include?(client.id)

        sheet << client.download_data
        seen << client.id
      end
    end
    xlsx.close
    send_data(
      io.string,
      filename: "#{client_type}.xlsx",
      type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    )
  end

  def current_assessment_limited
    @modal_size = :lg
    @assessment = NonHmisAssessment.where(type: assessment_type).find(params[:id].to_i)
    @non_hmis_client = @assessment.non_hmis_client
    find_match
    not_authorized! unless can_view_limited_assessment?
  end

  private def download_clients
    return @non_hmis_clients.order(updated_at: :desc) unless pathways_enabled?

    @non_hmis_clients.joins(:non_hmis_assessments).merge(NonHmisAssessment.where(type: assessment_type).order(entry_date: :desc))
  end

  def new
    @non_hmis_client = client_source.new(agency_id: current_user.agency&.id)
    @contact_id = current_user.contact&.id
  end

  def show
    @shelter_names = ShelterHistory.shelter_locations
    a_t = NonHmisAssessment.arel_table
    sort_string = Arel.sql(a_t[:entry_date].desc.to_sql + ' NULLS LAST, ' + a_t[:updated_at].desc.to_sql)
    @assessments = @non_hmis_client.non_hmis_assessments.order(sort_string)
    return unless params[:assessment_id] && pathways_enabled?

    render :assessment
  end

  def edit
    @contact_id = @non_hmis_client.contact_id
  end

  def shelter_location
    if shelter_location_params[:shelter_name].present?
      @non_hmis_client.update(shelter_location_params)
      @non_hmis_client.current_assessment&.update(shelter_location_params)
      @non_hmis_client.shelter_histories.create(shelter_location_params.merge(user_id: current_user.id))
    end
    respond_with(@non_hmis_client, location: path_for_non_hmis_client)
  end

  private def add_shelter_history(opts)
    shelter_opts = opts.slice('shelter_name')
    return unless shelter_opts[:shelter_name].present?

    @non_hmis_client.assign_attributes(shelter_opts)
    @non_hmis_client.shelter_histories.create({ shelter_name: @non_hmis_client.shelter_name, user_id: current_user.id }) if @non_hmis_client.attribute_changed?(:shelter_name)
  end

  def sorter
    @column = params[:sort]
    @direction = params[:direction]

    if @column.blank?
      if pathways_enabled?
        if can_manage_identified_clients?
          @column = 'assessment_score'
        else
          @column = 'assessed_at'
        end
      else
        @column = 'non_hmis_clients.days_homeless_in_the_last_three_years'
      end
      @direction = 'desc'
      sort_string = "#{@column} #{@direction}"
    else
      sort_string = sort_options.select do |m|
        m[:column] == @column && m[:direction] == @direction
      end.try(:first).try(:[], :order) || sort_options.first.try(:[], :order)
    end

    sort_string += ' NULLS LAST' if ApplicationRecord.connection.adapter_name == 'PostgreSQL'
    sort_string
  end

  def load_client
    @non_hmis_client = client_source.find(params[:id].to_i)
    @assessment = load_assessment || @non_hmis_client.current_assessment
  rescue Exception
    client = NonHmisClient.find params[:id].to_i
    redirect_to polymorphic_path([action_name.to_sym, :imported_client], id: params[:id]) if client.type == 'ImportedClient'
  end

  def load_assessment
    NonHmisAssessment.find(params[:assessment_id].to_i) if params[:assessment_id]
  end

  def load_neighborhoods
    @neighborhoods = Neighborhood.order(:name).pluck(:id, :name)
  end

  def load_contacts
    @contacts = {}
    user_scope = User.active.joins(:contact).order(:email)
    # If we can edit all clients, or manage a specific set of de-identified clients, then we can access all agencies
    if ! can_edit_all_clients? && ! can_manage_all_identified_clients? && ! can_manage_all_deidentified_clients?
      if current_user.agency.present?
        user_scope = user_scope.where(agency_id: current_user.agency.id)
      else
        # if the current user doesn't have an agency, they can only assign this client to themselves
        user_scope = user_scope.where(id: current_user.id)
      end
    end
    user_scope.each do |user|
      agency_name = user.agency&.name || 'Unknown'
      @contacts[agency_name] ||= []
      @contacts[agency_name] << ["#{user.first_name} #{user.last_name} | #{user.email}", user.contact&.id]
    end
  end

  def agency_id_for_contact(contact_id)
    return unless contact_id.present?

    contact = Contact.find(contact_id.to_i)
    contact.user&.agency_id
  end

  def set_active_filter
    @active_filter = filter_terms.map { |k| params[k].present? }.any?
  end

  def clean_agency
    NonHmisClient.possible_agencies.
      detect { |m| m.downcase == params[:agency]&.downcase }
  end

  def clean_cohort
    return nil unless Warehouse::Base.enabled?

    NonHmisClient.possible_cohorts.keys.detect { |m| m.to_i == params[:cohort]&.to_i }.to_s
  end

  def clean_available
    [true, false].detect { |m| m.to_s == params[:available] }
  end

  def clean_family_member
    [true, false].detect { |m| m.to_s == params[:family_member] }
  end

  def clean_assessment
    NonHmisAssessment.known_assessment_types.detect { |klass_name| params[:assessment] == klass_name }
  end

  def clean_client_params(dirty_params)
    dirty_params[:active_cohort_ids] = dirty_params[:active_cohort_ids]&.reject(&:blank?)&.map(&:to_i)
    dirty_params[:active_cohort_ids] = nil if dirty_params[:active_cohort_ids].blank?
    if dirty_params[:gender].present?
      NonHmisClient::HUD_GENDERS.keys.each do |gender|
        dirty_params[gender] = dirty_params[:gender].include?(gender.to_s)
      end
      dirty_params.delete(:gender)
    end

    if dirty_params[:race].present?
      NonHmisClient::HUD_RACES.keys.each do |race|
        dirty_params[race] = dirty_params[:race].include?(race.to_s)
      end
      dirty_params.delete(:race)
    end

    if can_edit_all_clients? || can_manage_all_identified_clients? || can_manage_all_deidentified_clients?
      contact_agency_id = agency_id_for_contact(dirty_params[:contact_id])
      dirty_params[:agency_id] = contact_agency_id if contact_agency_id.present?
    else
      dirty_params[:agency_id] = current_user.agency_id
    end

    dirty_params[:available] = ['1', 'true'].include?(dirty_params[:available]) if dirty_params[:available].present?
    dirty_params[:shelter_name] = dirty_params.dig(:client_assessments_attributes, '0', :shelter_name)

    return dirty_params
  end

  private def pathways_enabled?
    assessment_type&.include?('Pathways')
  end

  # Called from the action: access_context is set by a subclass before_action, which runs after this class's callbacks.
  private def find_match
    return if can_view_all_covid_pathways? || params[:match_id].blank?

    @match = access_context.match_scope.find(params[:match_id].to_i)
  end

  # Users who can open the client directly see any of its assessments.
  # Everyone else is limited to COVID assessments.
  private def can_view_limited_assessment?
    return false if @non_hmis_client.blank?
    return true if can_access_non_hmis_client_directly?
    return false unless @assessment.type.in?(NonHmisAssessment.limited_assessment_types)
    # COVID pathways viewers see every client's COVID assessments, so match_id is not checked for them.
    return true if can_view_all_covid_pathways?

    match_reveals_assessment_client?
  end

  # Same rule as the show page: entry permission plus the visibility scope.
  private def can_access_non_hmis_client_directly?
    return false unless can_enter_clients?

    client_source.exists?(id: @non_hmis_client.id)
  end

  private def can_enter_clients?
    raise NotImplementedError.new("#{self.class} must define can_enter_clients?")
  end

  private def match_reveals_assessment_client?
    return false if @match.blank?

    @match.client&.non_hmis_client&.id == @non_hmis_client.id && @match.show_client_info_to?(current_contact)
  end

  private def require_can_edit_this_client!
    not_authorized! unless @non_hmis_client&.editable_by?(current_user)
  end

  private def shelter_location_params
    params.require(:non_hmis_client).permit(
      :shelter_name,
    )
  end
end
