###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe NotificationsMailer, 'client name in rendered notification emails', type: :mailer do
  views = Rails.root.join('app/views/notifications_mailer')

  # Notification classes whose mail cannot be built.
  unsendable = {
    'Notifications::CriminalHearingScheduledHousingSubsidyAdmin' => 'has a template but no mailer method',
    'Notifications::HousingSubsidyAdminAcceptedMatchDevelopmentOfficer' => 'has a template but no mailer method',
    'Notifications::HousingSubsidyAdminDeclinedMatchHsp' => 'has a mailer method but no template',
  }

  # [route, step] pairs whose route or step rule keeps the name out of the email.
  withheld_by_rule = []

  templates = Dir[views.join('[^_]*.haml')].to_h { |path| [File.basename(path).split('.').first, path] }
  shows_client_line = ->(type) { templates.key?(type) && File.read(templates[type]).match?(/client_details|client_reference|client_name_for_contact/) }
  # Some classes prefix their type with a route number, so it can't be read off the class name.
  type_of = ->(klass) { klass.new.notification_type }
  sendable = ->(klass) { NotificationsMailer.action_methods.include?(type_of.call(klass)) && templates.key?(type_of.call(klass)) }

  notification_classes = Dir[Rails.root.join('app/models/notifications/**/*.rb')].
    map { |path| path.delete_prefix("#{Rails.root.join('app/models')}/").delete_suffix('.rb').camelize.constantize }.
    select { |klass| klass < Notifications::Base && shows_client_line.call(type_of.call(klass)) }

  open_shared = [Notifications::ProgressUpdateSubmitted]
  closed_shared = {
    'canceled' => [Notifications::MatchCanceled],
    'rejected' => [Notifications::MatchDeclined, Notifications::MatchRejected],
    'success' => [Notifications::MatchSuccessConfirmed, Notifications::MatchSuccessConfirmedDevelopmentOfficer],
  }

  let(:route) { MatchRoutes::Default.first }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:voucher) { create(:voucher, sub_program: sub_program) }
  let(:opportunity) { create(:opportunity, voucher: voucher) }
  let(:client) { create(:client, first_name: 'Zelda', last_name: 'Quimby', housing_release_status: 'Full HAN Release') }
  let(:match) { create(:client_opportunity_match, match_route: route, opportunity: opportunity, client: client) }
  # Has access to the name at every step, so only the setting, the route or step rule, and confidentiality withhold it.
  # This contact is exempt from the first-client-step rule, which client_name_closed_match_spec covers.
  let(:viewer) do
    user = create(:user)
    user.roles << create(:role, can_view_all_clients: true, can_reject_matches: true)
    user.contact
  end

  before { route.update!(send_notifications: false) }

  def set_config(**attributes)
    (Config.first || Config.create!).update!(attributes)
  end

  # Renders from a freshly loaded notification, as the delivery job does.
  def body_of(notification_id, decision_id: nil)
    notification = Notifications::Base.find(notification_id)
    notification.decision_id_for_delivery = decision_id
    described_class.public_send(notification.notification_type, notification).body.decoded.dup.force_encoding('UTF-8')
  end

  def expect_client_line(notification, expected, context:, decision_id: nil)
    body = body_of(notification.id, decision_id: decision_id)
    label = "#{context}, #{notification.class.name}"

    expect(body).to include(expected), "#{label}: expected #{expected.inspect}, got #{body[/^.*Client (Name|Identifier):.*$/].inspect}"
    expect(body.scan(/Zelda|Quimby/)).to eq([]), "#{label}: the body names the client" unless expected.include?('Zelda')
  rescue StandardError => e
    raise "#{label}: #{e.class}: #{e.message}"
  end

  def expect_name_rules(notifications, context:, decision_id: nil, withheld: false)
    withheld_line = "Client Name: (name withheld — #{match.id})"
    check = ->(expected, setting) do
      notifications.each { |notification| expect_client_line(notification, expected, context: "#{context}, #{setting}", decision_id: decision_id) }
    end

    set_config(include_client_name_in_notifications: true)
    check.call(withheld ? withheld_line : 'Client Name: Zelda Quimby', 'setting on')

    set_config(include_client_name_in_notifications: false)
    check.call(withheld_line, 'setting off')

    set_config(include_client_name_in_notifications: true)
    client.update!(confidential: true)
    check.call('Client Name: (name hidden)', 'confidential client')
    client.update!(confidential: false)
  end

  def create_notifications(classes)
    classes.map { |klass| klass.create!(match: match, recipient: viewer) }
  end

  MatchRoutes::Base.all_routes.each do |route_class|
    describe route_class.name do
      let(:route) { route_class.first }

      route_class.match_steps_for_reporting.each_key do |step_name|
        it "applies the name rules to the emails at #{step_name.demodulize}", :aggregate_failures do
          decision = match.decisions.find_by!(type: step_name)
          decision.initialize_decision!(send_notifications: false)
          context = "#{route_class.name}, #{step_name}"
          withheld = withheld_by_rule.include?([route_class.name, step_name])

          step_classes = Array(decision.notifications_for_this_step).select { |klass| notification_classes.include?(klass) && sendable.call(klass) }
          expect_name_rules(create_notifications(step_classes + open_shared), context: context, decision_id: decision.id, withheld: withheld)

          # Emails about closed matches are sent without a decision id, so the step comes from the last response.
          decision.decision_action_events.create!(match: match, contact: viewer, action: 'canceled')
          closed_shared.each do |closed_reason, classes|
            match.update!(active: false, closed: true, closed_reason: closed_reason)
            expect_name_rules(create_notifications(classes), context: "#{context}, closed as #{closed_reason}", withheld: withheld)
          end
        end
      end
    end
  end

  describe 'every email that shows the client line' do
    # A class namespaced for a route is rendered on that route; the rest on the default route.
    notification_classes.reject { |klass| unsendable.key?(klass.name) }.group_by do |klass|
      namespace = klass.name.split('::')[1..-2].first
      namespace && MatchRoutes.const_defined?(namespace, false) ? MatchRoutes.const_get(namespace) : MatchRoutes::Default
    end.each do |route_class, classes|
      context "on #{route_class.name}" do
        let(:route) { route_class.first }

        it 'applies the name rules', :aggregate_failures do
          first_step = route_class.match_steps.keys.first
          match.decisions.find_by!(type: first_step).initialize_decision!(send_notifications: false)

          expect_name_rules(create_notifications(classes), context: route_class.name, withheld: withheld_by_rule.include?([route_class.name, first_step]))
        end
      end
    end

    it 'lists as unsendable only classes that exist and cannot be sent', :aggregate_failures do
      unsendable.each do |name, reason|
        klass = name.safe_constantize

        expect(klass).not_to be_nil, "#{name} no longer exists (listed because it #{reason})"
        expect(sendable.call(klass)).to be(false), "#{name} can be sent now (listed because it #{reason})" if klass
      end
    end

    it 'has a mailer method for every class not listed as unsendable' do
      missing = notification_classes.reject { |klass| sendable.call(klass) }.map(&:name) - unsendable.keys

      expect(missing).to eq([])
    end
  end

  describe 'templates' do
    it 'print the client name only through the client details partials' do
      direct = /client_name_for_contact|client&?\.(full_name|name\b|first_name|last_name)/
      offenders = Dir[views.join('**/*')].
        select { |path| File.file?(path) && !File.basename(path).start_with?('_client_details') }.
        select { |path| File.read(path).match?(direct) }.
        map { |path| File.basename(path) }

      expect(offenders).to eq([])
    end
  end

  describe 'a match canceled before or at its first client step' do
    let(:shelter) { create(:user).contact.tap { |contact| match.shelter_agency_contacts << contact } }
    let(:cancel_reason) { MatchDecisionReasons::AdministrativeCancel.create!(name: 'Vacancy withdrawn') }

    def cancel_at(step_name)
      shelter
      match.decisions.find_by!(type: step_name).initialize_decision!
      decision = ClientOpportunityMatch.find(match.id).current_decision
      decision.assign_attributes(status: 'canceled', administrative_cancel_reason_id: cancel_reason.id)
      # Skips the response form's field requirements; the status callbacks still run.
      decision.save!(validate: false)
      decision.record_action_event!(contact: viewer)
      decision.run_status_callback!
    end

    def cancel_email
      Notifications::MatchCanceled.where(client_opportunity_match_id: match.id, recipient_id: shelter.id).order(:id).last
    end

    [MatchRoutes::Default, MatchRoutes::Four, MatchRoutes::Thirteen, MatchRoutes::Fourteen].each do |route_class|
      context "on #{route_class.name}" do
        let(:route) { route_class.first }

        steps = route_class.match_steps_for_reporting
        first_client_step = route_class.new.first_client_step

        steps.keys.select { |name| steps[name] < steps[first_client_step] }.each do |step_name|
          it "gives the shelter contact \"(name hidden)\" when canceled at #{step_name.demodulize}" do
            cancel_at(step_name)

            expect_client_line(cancel_email, 'Client Name: (name hidden)', context: "#{route_class.name}, #{step_name}")
          end
        end

        it 'gives the shelter contact the name when canceled at the first client step' do
          cancel_at(first_client_step)

          expect_client_line(cancel_email, 'Client Name: Zelda Quimby', context: "#{route_class.name}, #{first_client_step}")
        end
      end
    end
  end
end
