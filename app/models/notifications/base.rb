###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Notifications
  class Base < ApplicationRecord
    self.table_name = 'notifications'

    has_paper_trail

    def self.model_name
      @_model_name ||= ActiveModel::Name.new(self, nil, 'notification') # rubocop:disable Naming/MemoizedInstanceVariableName
    end

    belongs_to :match, class_name: 'ClientOpportunityMatch', foreign_key: 'client_opportunity_match_id'

    belongs_to :recipient, class_name: 'Contact'
    delegate :name, to: :recipient, allow_nil: true, prefix: true
    has_many :notification_delivery_events, class_name: 'MatchEvents::NotificationDelivery', foreign_key: :notification_id

    attribute :decision_id_for_delivery, :integer

    validates :code, uniqueness: true

    before_validation :setup_code
    after_create :deliver

    def setup_code
      self.code ||= SecureRandom.urlsafe_base64
    end

    def to_param
      code
    end

    def deliver
      return unless match.match_route.send_notifications

      DeliverJob.perform_later(self, decision_id_for_delivery)
    end

    class DeliverJob < ActiveJob::Base
      def perform(notification, decision_id = nil)
        # The job reloads the record, which drops this virtual attribute.
        notification.decision_id_for_delivery = decision_id
        NotificationsMailer.send(notification.notification_type, notification).deliver_now
        notification.record_delivery_event!(decision_id: decision_id)
      end
    end
    private_constant :DeliverJob

    def to_partial_path
      "notifications/#{notification_type}"
    end

    def notification_type
      # prefix used for finding relevant information in other objects
      # e.g. mailer, match decisions
      self.class.to_s.demodulize.underscore
    end

    def decision
      notification_delivery_events.last&.decision
    end

    # Whether this email may name the client to its recipient. Every check must pass.
    def include_client_name?
      return false if match.client.blank?

      match.show_client_info_to?(recipient) &&
        revealed_by_closing_step? &&
        client_name_listed? &&
        Config.get(:include_client_name_in_notifications) &&
        step_includes_client_name?
    end

    def client_reference_label
      return 'Client Name' if include_client_name? || match.client.blank? || !client_name_listed?

      match.client.project_client&.non_hmis_client_identifier.present? ? 'Client Identifier' : 'Client Name'
    end

    # The client's name, or what stands in for it, for this email's recipient.
    def client_reference
      return match.client_reference_without_name if match.client.blank?
      return match.client_name_for_contact(recipient, hidden: true) unless client_name_listed?
      return match.client.full_name if include_client_name?

      match.client_reference_without_name
    end

    # The match list's rule, with two differences: contacts who can approve matches
    # are also exempt from waiting for the first client step, and closed matches are
    # held to it by the step they closed at.
    private def client_name_listed?
      return false if match.confidential?
      return true if recipient&.user_can_reject_matches? || recipient&.user_can_approve_matches?

      return match.current_decision.present? && match.client_name_listed_for?(recipient) unless match.closed?

      # With no known closing step, use the route's first step, which passes only on
      # routes where every step would.
      reached = closed_at_step || match.public_send(match.match_route.initial_decision)
      reached.present? && match.match_route.on_or_after_first_client_step?(reached)
    end

    # On a closed match, show_client_info_to? judges a contact type's reveal step
    # by furthest_decision, so apply that step again to where the match closed.
    private def revealed_by_closing_step?
      return true unless match.closed?
      return true if recipient.user_can_view_all_clients? || recipient.in?(match.shelter_agency_contacts)

      reveal_step = [:hsp_contacts, :housing_subsidy_admin_contacts, :ssp_contacts].filter_map do |contact_type|
        step = match.match_route.client_reveal_step_for(contact_type)
        step if step && recipient.in?(match.send(contact_type))
      end.first
      return true unless reveal_step

      reached = closed_at_step
      reached.present? && match.match_route.on_or_after_step?(reached, reveal_step)
    end

    # The step of the last response before the match closed. It is read from the
    # events because a step's own status and reasons outlive an override, a step
    # back, or a reopen. The step is unknown (nil) when the last event is a reopen
    # or a step back.
    private def closed_at_step
      last_event = match.events.where(type: ['MatchEvents::DecisionAction', 'MatchEvents::Reopened']).order(:id).last
      return if last_event.nil? || last_event.action == 'back'

      last_event.decision
    end

    private def step_includes_client_name?
      step = client_name_step
      return match.match_route.include_client_name_in_notifications_by_default? unless step

      step.include_client_name_in_notification_for?(recipient)
    end

    # The step whose rule applies. An email created with a decision id uses that
    # step, looked up through the match so that another match's id is ignored.
    # Declined, rejected, canceled and success emails have none. They use the current
    # step at delivery (after a decline with a review step, the review step), or,
    # once the match is closed, closed_at_step. With no step, the route's default
    # applies.
    private def client_name_step
      sending_step = match.decisions.find_by(id: decision_id_for_delivery) if decision_id_for_delivery

      sending_step || decision || match.current_decision || closed_at_step
    end

    def event_label
      # how should this notification be dislayed when shown in an event timeline?
      raise 'abstract method not implemented'
    end

    def record_delivery_event!(decision_id: nil)
      decision_id_to_use = decision_id || decision&.id
      notification_delivery_events.create!(match: match, contact: recipient, decision_id: decision_id_to_use)
    end

    def contacts_editable?
      false
    end

    def self.create_for_match!(match, decision_id: nil)
      notification_recipients_for(match).each do |contact|
        next unless contact.notification_recipient?

        create!(match: match, recipient: contact, decision_id_for_delivery: decision_id)
      end
    end

    def self.recreate_for_match! match, contact
      return unless contact.notification_recipient?

      create! match: match, recipient: contact
    end

    # Override in subclasses to specify which contact types receive this notification
    # Example: [:shelter_agency_contacts, :dnd_staff_contacts]
    def self.contact_types_for_notification
      []
    end

    # Override in subclasses whose recipient set can't be expressed as a plain
    # list of contact_types_for_notification associations (e.g. exclusions).
    def self.notification_recipients_for(match)
      contact_types_for_notification.flat_map { |contact_type| match.send(contact_type) }
    end

    # Used by views to display which contact types receive notifications
    def self.contact_types_for_this_notification
      contact_types_for_notification
    end

    def expired?
      expires_at.in_time_zone <= Time.current.in_time_zone
    end

    # override in base class
    def allows_registration?
      false
    end

    def registration_role
      nil
    end
  end
end
