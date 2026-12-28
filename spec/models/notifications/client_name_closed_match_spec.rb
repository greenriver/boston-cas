###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Notifications::Base, 'client name in emails about closed matches', type: :model do
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:voucher) { create(:voucher, sub_program: sub_program) }
  let(:opportunity) { create(:opportunity, voucher: voucher) }
  let(:client) { create(:client, first_name: 'Zelda', last_name: 'Quimby', housing_release_status: 'Full HAN Release') }
  let(:match) { create(:client_opportunity_match, match_route: route, opportunity: opportunity, client: client) }
  let(:cancel_reason) { MatchDecisionReasons::AdministrativeCancel.create!(name: 'Vacancy withdrawn') }

  let(:shelter) { match_contact }
  let(:rejecter) { match_contact(can_view_all_clients: true, can_reject_matches: true) }
  let(:approver) { match_contact(can_view_all_clients: true, can_approve_matches: true) }

  before do
    route.update!(send_notifications: false)
    [shelter, rejecter, approver]
  end

  def match_contact(permissions = nil)
    user = create(:user)
    user.roles << create(:role, **permissions) if permissions
    user.contact.tap { |contact| match.shelter_agency_contacts << contact }
  end

  # Each action starts from a freshly loaded match, as each request does.
  def current_step
    ClientOpportunityMatch.find(match.id).current_decision
  end

  def start(step_name)
    match.decisions.find_by!(type: step_name).initialize_decision!
  end

  def respond(status, **attributes)
    decision = current_step
    decision.assign_attributes(status: status, **attributes)
    # Skips the response form's field requirements; the status callbacks still run.
    decision.save!(validate: false)
    decision.run_status_callback!
  end

  def cancel
    respond('canceled', administrative_cancel_reason_id: cancel_reason.id)
  end

  def park
    decision = current_step
    decision.update!(status: 'canceled', administrative_cancel_reason_id: cancel_reason.id)
    client.unavailable(contact_id: rejecter.id, cancel_specific: decision.match, expires_at: Date.current + 1.week, user: rejecter.user, match: decision.match)
  end

  def cancel_email_line(contact)
    notification = Notifications::Base.where(client_opportunity_match_id: match.id, recipient_id: contact.id).order(:id).last
    expect(notification).to be_a(Notifications::MatchCanceled)

    [notification.client_reference_label, notification.client_reference]
  end

  let(:hidden) { ['Client Name', '(name hidden)'] }
  let(:full_name) { ['Client Name', 'Zelda Quimby'] }

  MatchRoutes::Base.all_routes.each do |route_class|
    describe route_class.name do
      let(:route) { route_class.first }

      steps = route_class.match_steps_for_reporting
      first_client_step = route_class.new.first_client_step

      steps.keys.select { |name| steps[name] < steps[first_client_step] }.each do |step_name|
        context "canceled at #{step_name.demodulize}" do
          before do
            start(step_name)
            cancel
          end

          it 'hides the name from a shelter contact' do
            expect(cancel_email_line(shelter)).to eq(hidden)
          end

          it 'names the client to contacts who can reject or approve matches' do
            expect(cancel_email_line(rejecter)).to eq(full_name)
            expect(cancel_email_line(approver)).to eq(full_name)
          end
        end
      end

      context 'canceled at the first client step' do
        before do
          start(first_client_step)
          cancel
        end

        it 'names the client to a shelter contact and to contacts who can reject or approve matches' do
          expect(cancel_email_line(shelter)).to eq(full_name)
          expect(cancel_email_line(rejecter)).to eq(full_name)
          expect(cancel_email_line(approver)).to eq(full_name)
        end
      end
    end
  end

  # Overriding a decline leaves the decline review step with a status, past the
  # first client step, after the match has been stepped back to its first step.
  {
    MatchRoutes::Default => ['accepted', 'declined', 'decline_overridden'],
    MatchRoutes::Four => ['accepted', 'declined', 'decline_overridden'],
    MatchRoutes::Thirteen => ['accepted', 'acknowledged', 'declined', 'decline_overridden'],
    MatchRoutes::Fourteen => ['accepted', 'declined', 'decline_overridden'],
  }.each do |route_class, responses|
    describe "#{route_class.name} stepped back to its first step after an overridden decline" do
      let(:route) { route_class.first }
      let(:first_step) { route_class.match_steps.keys.first }

      before do
        start(first_step)
        responses.each { |status| respond(status) }
        route_class.match_steps_for_reporting.size.times do
          break if current_step.class.name == first_step # rubocop:disable Style/ClassEqualityComparison

          respond('back')
        end

        expect(current_step.class.name).to eq(first_step)
        expect(route.on_or_after_first_client_step?(ClientOpportunityMatch.find(match.id).furthest_decision)).to be(true)
      end

      it 'hides the name from a shelter contact when canceled' do
        cancel

        expect(cancel_email_line(shelter)).to eq(hidden)
      end

      it 'hides the name from a shelter contact when the client is parked' do
        park

        expect(cancel_email_line(shelter)).to eq(hidden)
      end
    end
  end
end
