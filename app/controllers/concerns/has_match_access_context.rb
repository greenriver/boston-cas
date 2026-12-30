###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module HasMatchAccessContext
  extend ActiveSupport::Concern

  included do
    attr_accessor :match, :decision, :access_context
    helper MatchAccessContextsHelper

    delegate :current_contact,
             :match_scope,
             to: :access_context
  end

  def require_match_access_context!
    # build a MatchAccessContext from the current controller
    @access_context = MatchAccessContexts.build(self)
    @access_context.authenticate!
  end

  # Declare after find_match! and before find_decision!, so the decision and every check on it are read
  # after any request that held the vacancy has finished.
  private def with_vacancy_lock
    @match.opportunity.with_lock do
      @match.reload
      yield
    end
  end
end
