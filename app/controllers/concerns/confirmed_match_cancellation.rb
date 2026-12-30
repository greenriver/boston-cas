###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# For pages where activating a match cancels the vacancy's other active matches.
module ConfirmedMatchCancellation
  extend ActiveSupport::Concern

  # Call under the vacancy's lock.
  private def unconfirmed_active_matches?
    @opportunity.active_matches.where.not(id: Array(params[:confirmed_match_ids])).exists?
  end

  private def redirect_for_changed_matches(path)
    redirect_to(path, alert: "The active matches on vacancy #{@opportunity.id} have changed. No matches were changed.")
  end
end
