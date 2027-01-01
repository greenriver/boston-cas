###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class UsersController < ApplicationController
    # This controller is namespaced to prevent
    # route collision with Devise

    before_action :authenticate_user!
    before_action :require_can_edit_users!, except: [:stop_impersonating]
    before_action :set_user, only: [:edit, :confirm, :update, :destroy, :impersonate, :expire_password]
    before_action :require_can_become_other_users!, only: [:impersonate]

    helper_method :sort_column, :sort_direction

    def index
      # Handle search queries
      handle_search_query
      return if performed?

      filter_data
    end

    def search
      @search_query = ClientSearchQuery.find_by(id: params[:id])
      return handle_invalid_query('Search query not found') if @search_query.nil?

      @search_query.touch

      filter_data

      render :index
    end

    private def filter_data
      @users = user_scope
      @inactive_users = User.inactive
      if @search_query.present? && @search_query.query_params[:q].present?
        @query = @search_query.query_params[:q] # for the search form
        @users = @users.text_search(@search_query.query_params[:q])
        @inactive_users = @inactive_users.text_search(@search_query.query_params[:q])
      end

      # sort / paginate
      @users = @users
        .reorder(sort_column => sort_direction)
        .page(params[:page]).per(25)

      # count number of active/closed matches per user
      user_ids = @users.map(&:id)
      @active_matches = Contact.where(user_id: user_ids).
        joins(:matches).merge(ClientOpportunityMatch.active).
        group(:user_id).count
      @closed_matches = Contact.where(user_id: user_ids).
        joins(:matches).merge(ClientOpportunityMatch.closed).
        group(:user_id).count
    end

    private def handle_invalid_query(message)
      flash[:error] = message
      redirect_to admin_users_path
      return
    end

    def edit
      offer_unlinked_contact
      @user.build_contact unless @user.contact
      @client_contacts = Client.where(id: ClientContact.where(contact_id: @user.contact).select(:client_id))
      @subgrantee_contacts = Subgrantee.where(id: SubgranteeContact.where(contact_id: @user.contact).select(:subgrantee_id))
      @building_contacts = Building.where(id: BuildingContact.where(contact_id: @user.contact).select(:building_id))
      @opportunity_contacts = Opportunity.where(id: OpportunityContact.where(contact_id: @user.contact).select(:opportunity_id))
    end

    def confirm
      return update unless adding_admin?

      # The confirmation page carries the contact fields forward only when the user has a contact object.
      @user.build_contact unless @user.contact
    end

    def impersonate
      become = User.find(params[:become_id].to_i)
      impersonate_user(become)
      redirect_to root_path
    end

    def stop_impersonating
      stop_impersonating_user
      redirect_to root_path
    end

    def update
      if adding_admin?
        unless current_user.valid_password?(confirmation_params[:confirmation_password])
          flash[:error] = 'User not updated. Incorrect password'
          @user.build_contact unless @user.contact
          render :confirm
          return
        end
      end

      if save_user
        redirect_to({ action: :index }, notice: 'User updated')
      else
        flash[:error] = 'Please review the form problems below'
        render :edit
      end
    end

    def destroy
      @user.update(active: false)
      redirect_to({ action: :index }, notice: 'User deactivated')
    end

    def reactivate
      @user = User.inactive.find(params[:id].to_i)
      pass = Devise.friendly_token(50)
      @user.update(active: true, password: pass, password_confirmation: pass)
      @user.send_reset_password_instructions
      redirect_to({ action: :index }, notice: "User #{@user.name} re-activated")
    end

    def expire_password
      msg = if @user.force_password_reset!
        { notice: "User #{@user.email} has been logged out and will need to change their password on next login." }
      else
        { warn: "Unable to expire password for #{@user.email}, password expiration is disabled" }
      end
      redirect_to({ action: :index }, **msg)
    end

    private

    # The contact to link is looked up here rather than taken from the form, which can be stale.
    def save_user
      User.transaction do
        @user.lock!
        linking = params.dig(:user, :contact_attributes).present? && @user.contact.nil?
        offer_unlinked_contact(Contact.lock) if linking
        @user.assign_attributes(user_params)
        match_contact_email_to_login
        raise ActiveRecord::Rollback unless @user.save

        @user.reclaim_email_from_other_users_contacts
        true
      end
    end

    # Sets the association without saving it; `@user.contact =` would write the link immediately.
    def offer_unlinked_contact(scope = Contact.all)
      return if @user.contact

      contact = scope.unlinked_with_email(@user.email).first
      @user.association(:contact).target = contact if contact
    end

    # Mail delivery matches the address exactly, and the login is stored in lower case.
    def match_contact_email_to_login
      login = @user.email_in_database
      @user.contact.email = login if @user.contact&.email.to_s.casecmp?(login)
    end

    def adding_admin?
      existing_roles = @user.user_roles
      existing_roles.each do |role|
        # User is already an admin, so we aren't adding anything
        return false if role.administrative?
      end

      assigned_roles = user_params[:role_ids] || []
      added_role_ids = assigned_roles - existing_roles.pluck(:role_id)
      added_role_ids.reject(&:empty?).each do |id|
        role = Role.find(id.to_i)
        if role.administrative?
          @admin_role_name = role.role_name
          return true
        end
      end
      return false
    end

    def user_scope
      User.active.order(last_name: :asc, first_name: :asc)
    end

    def user_params
      permitted = params.require(:user).permit(
        :first_name,
        :last_name,
        :email,
        :receive_initial_notification,
        :receive_vacancy_submission_emails,
        :agency_id,
        :exclude_from_directory,
        :exclude_phone_from_directory,
        role_ids: [],
        contact_attributes: [:first_name, :last_name, :phone, :email, :role],
        requirements_attributes: [:id, :rule_id, :positive, :variable, :_destroy],
      )
      assignable_requirements(permitted)
    end

    def sanitized_search_params
      params.permit(:direction, :sort).to_h.symbolize_keys
    end
    helper_method :sanitized_search_params

    def confirmation_params
      params.require(:user).permit(
        :confirmation_password,
      )
    end

    def sort_column
      user_scope.column_names.include?(params[:sort]) ? params[:sort] : 'last_name'
    end

    def sort_direction
      ['asc', 'desc'].include?(params[:direction]) ? params[:direction] : 'asc'
    end

    def set_user
      @user = user_scope.find params[:id].to_i
    end

    def handle_search_query
      return unless params[:q].present?

      search_params = ActionController::Parameters.new({ q: params[:q] })
      permitted_params = ClientSearchQuery.permit_params(search_params)
      return unless permitted_params.present?

      @search_query = ClientSearchQuery.find_or_create_by_params(permitted_params, user: current_user)
      return if @search_query.errors.any?

      # Redirect to the search query URL if this is a GET request
      redirect_to admin_user_search_query_path(@search_query) if request.get? || request.head?
    end
  end
end
