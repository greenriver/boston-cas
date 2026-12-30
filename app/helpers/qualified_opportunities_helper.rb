###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module QualifiedOpportunitiesHelper
  def vacancy_match_label(match)
    "Match ID: #{match.id} (#{match.current_decision&.step_name || 'not started'})"
  end

  # Links only when the match page would open for this user.
  def link_to_viewable_match(match, label)
    viewable = current_contact.present? && @viewable_match_ids.include?(match.id) && (can_reject_matches? || match.on_or_after_first_client_step?)
    link_to_if viewable, label, match_path(match)
  end

  # nil when activating leaves every other match in place, so no dialog opens.
  def activation_confirmation(opportunity)
    return if opportunity.match_route.allow_multiple_active_matches
    return if opportunity.active_matches.empty?

    labels = opportunity.active_matches.map { |match| vacancy_match_label(match) }
    "Activate this match? These active matches on the vacancy will be canceled: #{labels.join(', ')}."
  end
end
