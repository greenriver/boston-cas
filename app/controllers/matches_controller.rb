###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class MatchesController < ApplicationController
  include HasMatchAccessContext
  include Decisions
  include MatchShow
  include AjaxModalRails::Controller
  include MatchBuildingAndUnit
  include ContactEditPermissions

  skip_before_action :authenticate_user!
  before_action :require_match_access_context!
  before_action :require_can_reopen_matches!, only: [:reopen]
  before_action :find_match!, only: [:show]
  before_action :prevent_page_caching

  def show
    prep_for_show
  end

  def history
    @match = match_scope.find(params[:match_id])
    @types = MatchRoutes::Base.match_steps
    render layout: false
  end

  def reopen
    @match = match_scope.find(params[:match_id])
    reopened = @match.opportunity.with_lock do
      next false unless @match.reload.can_be_reopened?

      @match.reopen!(current_contact, user: current_user)
      true
    end
    flash[:alert] = 'This match cannot be reopened.' unless reopened
    redirect_to match_path(@match)
  end

  def cant_edit_self?
    ! current_contact.user_can_edit_match_contacts? && hsa_can_edit_contacts?
  end
  helper_method :cant_edit_self?

  private

  def find_match!
    @match = match_scope.find(params[:id])
    # Prevent anyone other than an admin from seeing the DND initial review step
    raise ActiveRecord::RecordNotFound unless can_reject_matches? || @match.on_or_after_first_client_step?
  end

  def prevent_page_caching
    response.headers['Cache-Control'] = 'private, max-age=0, no-cache, no-store'
  end
end
