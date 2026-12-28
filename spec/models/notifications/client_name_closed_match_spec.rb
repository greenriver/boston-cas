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

  def match_contact(type = :shelter_agency_contacts, **permissions)
    user = create(:user)
    user.roles << create(:role, **permissions) if permissions.any?
    user.contact.tap { |contact| match.public_send(type) << contact }
  end

  # Each action starts from a freshly loaded match and records its event, as each request does.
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
    decision.record_action_event!(contact: rejecter)
    decision.run_status_callback!
  end

  def cancel
    respond('canceled', administrative_cancel_reason_id: cancel_reason.id)
  end

  def park(status: 'canceled', **attributes)
    decision = current_step
    decision.assign_attributes(status: status, **attributes)
    decision.save!(validate: false)
    decision.record_action_event!(contact: rejecter)
    client.unavailable(contact_id: rejecter.id, cancel_specific: decision.match, expires_at: Date.current + 1.week, user: rejecter.user, match: decision.match)
  end

  def cancel_email_line(contact)
    email_line(contact, Notifications::MatchCanceled)
  end

  def email_line(contact, notification_class)
    notification = Notifications::Base.where(client_opportunity_match_id: match.id, recipient_id: contact.id).order(:id).last
    expect(notification).to be_a(notification_class)

    [notification.client_reference_label, notification.client_reference]
  end

  let(:hidden) { ['Client Name', '(name hidden)'] }
  let(:full_name) { ['Client Name', 'Zelda Quimby'] }
  # What a contact with no access to the client is sent.
  let(:withheld) { ['Client Name', "(name withheld — #{match.id})"] }

  def reject_at(step_name)
    start(step_name)
    decision = current_step
    decision.assign_attributes(status: 'declined', decline_reason_id: MatchDecisionReasons::All.create!(name: 'Unit not suitable').id)
    # Not every route's first client step offers a decline.
    decision.save!(validate: false)
    decision.record_action_event!(contact: rejecter)
    ClientOpportunityMatch.find(match.id).rejected!
    Notifications::MatchRejected.create_for_match!(ClientOpportunityMatch.find(match.id))
  end

  def reopen
    ClientOpportunityMatch.find(match.id).reopen!(rejecter)
  end

  def step_back_to(step_name)
    route.class.match_steps_for_reporting.size.times do
      break if current_step.class.name == step_name # rubocop:disable Style/ClassEqualityComparison

      respond('back')
    end
    expect(current_step.class.name).to eq(step_name)
  end

  def succeed
    decision = match.public_send(route.success_decision)
    decision.initialize_decision!
    decision.update_columns(status: 'confirmed')
    decision.record_action_event!(contact: rejecter)
    ClientOpportunityMatch.find(match.id).succeeded!
    Notifications::MatchSuccessConfirmed.create_for_match!(ClientOpportunityMatch.find(match.id))
  end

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

      it 'names the client to a shelter contact when rejected at the first client step' do
        reject_at(first_client_step)

        expect(email_line(shelter, Notifications::MatchRejected)).to eq(full_name)
      end

      it 'names the client to a shelter contact when closed as success' do
        succeed

        expect(email_line(shelter, Notifications::MatchSuccessConfirmed)).to eq(full_name)
      end
    end
  end

  describe 'MatchRoutes::Fourteen, rejected after contact types get their own reveal steps' do
    let(:route) { MatchRoutes::Fourteen.first }
    let(:decline_reason) { MatchDecisionReasons::All.create!(name: 'Unit not suitable') }
    let(:hsp) { match_contact(:hsp_contacts) }
    let(:hsa) { match_contact(:housing_subsidy_admin_contacts) }
    let(:approving_hsp) { match_contact(:hsp_contacts, can_view_all_clients: true, can_approve_matches: true) }
    # On the match as both the shelter agency and the housing search provider.
    let(:shelter_hsp) { match_contact.tap { |contact| match.hsp_contacts << contact } }

    before do
      [hsp, hsa, approving_hsp, shelter_hsp]
      start('MatchDecisions::Fourteen::FourteenInitiateMatch')
      respond('accepted')
    end

    def decline
      respond('declined', decline_reason_id: decline_reason.id)
    end

    def step_back_to_acknowledgement
      respond('back') until current_step.is_a?(MatchDecisions::Fourteen::FourteenMatchAcknowledgement)
    end

    def decline_at_acknowledgement_and_confirm
      decline
      respond('decline_confirmed')
    end

    def rejected_email_line(contact)
      email_line(contact, Notifications::MatchRejected)
    end

    context 'closed before the eligibility screening step, after an overridden decline there' do
      before do
        respond('acknowledged')
        respond('accepted')
        decline
        respond('decline_overridden')
        step_back_to_acknowledgement
        decline_at_acknowledgement_and_confirm
      end

      it 'hides the name from a housing search provider' do
        expect(rejected_email_line(hsp)).to eq(withheld)
      end

      it 'names the client to the shelter agency and to a provider who can view all clients' do
        expect(rejected_email_line(shelter)).to eq(full_name)
        expect(rejected_email_line(approving_hsp)).to eq(full_name)
      end

      it 'names the client to a shelter agency contact who is also the housing search provider' do
        expect(rejected_email_line(shelter_hsp)).to eq(full_name)
      end
    end

    context 'closed before the subsidy administrator step, after an overridden decline there' do
      before do
        respond('acknowledged')
        respond('accepted')
        respond('accepted')
        decline
        respond('decline_overridden')
        step_back_to_acknowledgement
        decline_at_acknowledgement_and_confirm
      end

      it 'hides the name from a housing subsidy administrator' do
        expect(rejected_email_line(hsa)).to eq(withheld)
      end
    end

    context 'rejected at the last step, after an overridden decline at acknowledgement' do
      before do
        decline
        respond('decline_overridden')
        # Client review, eligibility screening, subsidy administrator screening, offer unit.
        4.times { respond('accepted') }
        respond('rejected')
      end

      it 'names the client to the housing search provider and subsidy administrator' do
        expect(rejected_email_line(hsp)).to eq(full_name)
        expect(rejected_email_line(hsa)).to eq(full_name)
      end
    end

    context 'rejected at eligibility screening' do
      before do
        respond('acknowledged')
        respond('accepted')
        decline
        respond('decline_confirmed')
      end

      it 'names the client to the housing search provider' do
        expect(rejected_email_line(hsp)).to eq(full_name)
      end

      it 'hides the name from the subsidy administrator' do
        expect(rejected_email_line(hsa)).to eq(withheld)
      end
    end

    context 'rejected at the last step, reopened, then declined at acknowledgement' do
      before do
        respond('acknowledged')
        4.times { respond('accepted') }
        respond('rejected')
        reopen
        step_back_to('MatchDecisions::Fourteen::FourteenMatchAcknowledgement')
        decline_at_acknowledgement_and_confirm
      end

      it 'hides the name from the housing search provider and subsidy administrator' do
        expect(rejected_email_line(hsp)).to eq(withheld)
        expect(rejected_email_line(hsa)).to eq(withheld)
      end

      it 'names the client to the shelter agency' do
        expect(rejected_email_line(shelter)).to eq(full_name)
      end

      it 'names the client to the housing search provider when next rejected at the last step' do
        reopen
        respond('acknowledged')
        4.times { respond('accepted') }
        respond('rejected')

        expect(rejected_email_line(hsp)).to eq(full_name)
        expect(rejected_email_line(hsa)).to eq(full_name)
      end
    end

    context 'closed with no response since the last step was rejected and the match reopened' do
      before do
        respond('acknowledged')
        4.times { respond('accepted') }
        respond('rejected')
        reopen
        ClientOpportunityMatch.find(match.id).rejected!
        Notifications::MatchRejected.create_for_match!(ClientOpportunityMatch.find(match.id))
      end

      it 'hides the name from the housing search provider' do
        expect(rejected_email_line(hsp)).to eq(hidden)
      end
    end
  end

  describe 'MatchRoutes::Four, after an overridden shelter decline' do
    let(:route) { MatchRoutes::Four.first }
    let(:first_step) { 'MatchDecisions::Four::MatchRecommendationDndStaff' }
    let(:decline_reason) { MatchDecisionReasons::All.create!(name: 'Unit not suitable') }

    before do
      start(first_step)
      respond('accepted')
      respond('declined', decline_reason_id: decline_reason.id)
      respond('decline_overridden')
    end

    it 'hides the name from a shelter contact when rejected at the last step, reopened, then declined at the first step' do
      respond('accepted')
      respond('no_hearing')
      respond('completed')
      respond('rejected')
      expect(email_line(shelter, Notifications::Four::MatchRejected)).to eq(full_name)

      reopen
      step_back_to(first_step)
      respond('declined', decline_reason_id: decline_reason.id)

      expect(email_line(shelter, Notifications::Four::MatchRejected)).to eq(hidden)
    end

    it 'hides the name from a shelter contact when closed with no response since a step back to the first step' do
      step_back_to(first_step)
      ClientOpportunityMatch.find(match.id).canceled!
      Notifications::Four::MatchCanceled.create_for_match!(ClientOpportunityMatch.find(match.id))

      expect(cancel_email_line(shelter)).to eq(hidden)
    end

    it 'hides the name from a shelter contact when the first step is declined with a park date' do
      step_back_to(first_step)
      park(status: 'declined', decline_reason_id: decline_reason.id)

      expect(cancel_email_line(shelter)).to eq(hidden)
    end
  end

  # Canceling at Record Voucher Date leaves no event, so the last event is still the step back or reopen.
  describe 'MatchRoutes::Nine, canceled at Record Voucher Date' do
    let(:route) { MatchRoutes::Nine.first }

    before do
      start('MatchDecisions::Nine::NineMatchRecommendation')
      respond('accepted')
    end

    it 'names the client to a shelter contact after a step back to that step' do
      respond('accepted', rfta_submitted: true)
      respond('back')
      expect(current_step).to be_a(MatchDecisions::Nine::NineRecordVoucherDate)
      cancel

      expect(cancel_email_line(shelter)).to eq(full_name)
    end

    it 'names the client to a shelter contact after a reopen' do
      cancel
      reopen
      cancel

      expect(cancel_email_line(shelter)).to eq(full_name)
    end
  end

  describe 'MatchRoutes::Four, declined at its first step' do
    let(:route) { MatchRoutes::Four.first }

    before do
      start('MatchDecisions::Four::MatchRecommendationDndStaff')
      respond('declined')
    end

    it 'hides the name from a shelter contact' do
      expect(email_line(shelter, Notifications::Four::MatchRejected)).to eq(hidden)
    end

    it 'names the client to contacts who can reject or approve matches' do
      expect(email_line(rejecter, Notifications::Four::MatchRejected)).to eq(full_name)
      expect(email_line(approver, Notifications::Four::MatchRejected)).to eq(full_name)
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
        park(administrative_cancel_reason_id: cancel_reason.id)

        expect(cancel_email_line(shelter)).to eq(hidden)
      end
    end
  end
end
