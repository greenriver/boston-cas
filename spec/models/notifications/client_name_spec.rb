###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Notifications::Base, 'client name in emails', type: :model do
  include ActiveJob::TestHelper

  let(:route) { MatchRoutes::Default.first }
  let(:client) { create(:client, first_name: 'Zelda', last_name: 'Quimby', housing_release_status: 'Full HAN Release') }
  let(:match) { create(:client_opportunity_match, match_route: route, client: client) }

  let(:shelter) { contact_with.tap { |c| match.shelter_agency_contacts << c } }
  let(:outsider) { contact_with }
  let(:viewer) { contact_with(can_view_all_clients: true) }
  let(:rejecter) { contact_with(can_view_all_clients: true, can_reject_matches: true) }
  let(:approver) { contact_with(can_view_all_clients: true, can_approve_matches: true) }

  let(:dnd_step) { match.match_recommendation_dnd_staff_decision }
  let(:shelter_step) { match.match_recommendation_shelter_agency_decision }

  before { route.update!(send_notifications: false) }

  def contact_with(permissions = nil)
    user = create(:user)
    user.roles << create(:role, **permissions) if permissions
    user.contact
  end

  def reach(step)
    step.initialize_decision!(send_notifications: false)
  end

  def close(reason, step, action)
    step.decision_action_events.create!(match: match, contact: rejecter, action: action)
    match.update!(active: false, closed: true, closed_reason: reason)
  end

  def set_config(**attributes)
    (Config.first || Config.create!).update!(attributes)
  end

  def add_identifier
    create(:project_client, client_id: client.id, non_hmis_client_identifier: 'ID-77')
  end

  # Loads the match fresh, as a delivery job does.
  def notification_for(contact, klass: Notifications::OnBehalfOf, decision_id: nil)
    klass.create!(match: ClientOpportunityMatch.find(match.id), recipient: contact, decision_id_for_delivery: decision_id)
  end

  def include_name?(contact, **options)
    notification_for(contact, **options).include_client_name?
  end

  def client_line(contact)
    notification = notification_for(contact)
    [notification.client_reference_label, notification.client_reference]
  end

  def step_allows(step_class, &block)
    allow_any_instance_of(step_class).to receive(:include_client_name_in_notification_for?, &block)
  end

  def route_default_off
    allow_any_instance_of(MatchRoutes::Default).to receive(:include_client_name_in_notifications_by_default?).and_return(false)
  end

  context 'at the first client step' do
    before do
      reach(dnd_step)
      reach(shelter_step)
    end

    it 'includes the name for a contact with access to it' do
      expect(client_line(shelter)).to eq(['Client Name', 'Zelda Quimby'])
      expect(include_name?(shelter)).to be(true)
    end

    it 'withholds the name from a contact without access to it, though the step allows it' do
      step_allows(MatchDecisions::MatchRecommendationShelterAgency) { true }

      expect(include_name?(outsider)).to be(false)
      expect(client_line(outsider)).to eq(['Client Name', "(name withheld — #{match.id})"])
    end

    it 'shows the identifier to a contact without access to the name' do
      add_identifier

      expect(client_line(outsider)).to eq(['Client Identifier', 'ID-77'])
    end

    it 'labels the full name "Client Name" when the client also has an identifier' do
      add_identifier

      expect(client_line(shelter)).to eq(['Client Name', 'Zelda Quimby'])
    end

    context 'with the Site Config setting off' do
      before { set_config(include_client_name_in_notifications: false) }

      it 'withholds the name from a contact with access to it' do
        expect(include_name?(shelter)).to be(false)
        expect(client_line(shelter)).to eq(['Client Name', "(name withheld — #{match.id})"])
      end

      it 'gives a contact who can view all clients the identifier and its label' do
        add_identifier

        expect(client_line(viewer)).to eq(['Client Identifier', 'ID-77'])
      end
    end

    {
      'a confidential client' => -> { client.update!(confidential: true) },
      'a confidential program' => -> { match.program.update!(confidential: true) },
      'a confidential sub-program' => -> { match.sub_program.update!(confidential: true) },
      'a client without a full release where names are limited' => -> do
        client.update!(housing_release_status: nil)
        set_config(limit_client_names_on_matches: true)
      end,
    }.each do |description, make_confidential|
      it "hides the name and identifier from every contact for #{description}" do
        add_identifier
        instance_exec(&make_confidential)

        [shelter, viewer, rejecter, approver].each do |contact|
          expect(include_name?(contact)).to be(false)
          expect(client_line(contact)).to eq(['Client Name', '(name hidden)'])
        end
      end
    end

    it 'includes the name of a client without a full release where names are not limited' do
      client.update!(housing_release_status: nil)
      set_config(limit_client_names_on_matches: false)

      expect(include_name?(viewer)).to be(true)
    end

    it 'includes the name of a client without a full release on a route that expects no release' do
      client.update!(housing_release_status: nil)
      set_config(limit_client_names_on_matches: true)
      route.update!(expects_roi: false)

      expect(include_name?(viewer)).to be(true)
    end

    it 'withholds the name of a missing client' do
      set_config(limit_client_names_on_matches: false)
      notification = notification_for(viewer)
      notification.match.client = nil

      expect(notification.include_client_name?).to be(false)
      expect([notification.client_reference_label, notification.client_reference]).to eq(['Client Name', "(name withheld — #{match.id})"])
    end

    it 'withholds the name only from the contacts the step excludes' do
      step_allows(MatchDecisions::MatchRecommendationShelterAgency) { |_step, contact| contact.id != shelter.id }

      expect(include_name?(shelter)).to be(false)
      expect(include_name?(viewer)).to be(true)
    end

    it "applies the rule of the notification's own step when no decision is given" do
      step_allows(MatchDecisions::MatchRecommendationDndStaff) { false }

      expect(include_name?(viewer, klass: Notifications::MatchRecommendationDndStaff)).to be(false)
      expect(include_name?(viewer)).to be(true)
    end

    it "ignores another match's decision id" do
      other_match = create(:client_opportunity_match, match_route: route, client: client)
      other_step = other_match.match_recommendation_shelter_agency_decision
      reach(other_step)
      step_allows(MatchDecisions::MatchRecommendationShelterAgency) { |step, _contact| step.match_id == other_match.id }

      expect(include_name?(viewer, decision_id: other_step.id)).to be(false)
    end

    it "applies the sending step's rule when delivery happens after the match has moved on" do
      previous_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      step_allows(MatchDecisions::MatchRecommendationDndStaff) { false }
      route.update!(send_notifications: true)
      included = []
      allow(NotificationsMailer).to receive(:on_behalf_of) do |notification|
        included << notification.include_client_name?
        instance_double(ActionMailer::MessageDelivery, deliver_now: true)
      end

      notification_for(viewer, decision_id: dnd_step.id)
      perform_enqueued_jobs

      expect(included).to eq([false])
    ensure
      ActiveJob::Base.queue_adapter = previous_adapter
    end

    it "applies the last step's rule to a closed match's shared emails" do
      close('rejected', shelter_step, 'declined')
      step_allows(MatchDecisions::MatchRecommendationShelterAgency) { false }

      expect(include_name?(rejecter)).to be(false)
    end

    context 'on a route that withholds names by default' do
      before { route_default_off }

      it "applies the closing step's rule to a canceled match that had reached a later step" do
        later_step = match.confirm_shelter_agency_decline_dnd_staff_decision
        reach(later_step)
        later_step.update!(status: 'decline_overridden')
        dnd_step.update!(status: 'canceled', administrative_cancel_reason_id: MatchDecisionReasons::AdministrativeCancel.create!(name: 'Vacancy withdrawn').id)
        close('canceled', dnd_step, 'canceled')
        step_allows(MatchDecisions::ConfirmShelterAgencyDeclineDndStaff) { true }

        expect(include_name?(rejecter)).to be(false)
      end

      it 'withholds the name at a step with no override' do
        expect(include_name?(viewer)).to be(false)
      end

      it 'withholds the name from shared emails' do
        shelter
        close('rejected', shelter_step, 'declined')

        expect(include_name?(shelter, klass: Notifications::ShelterAgencyDeclineAccepted)).to be(false)
      end

      context 'where the step includes the name' do
        before { step_allows(MatchDecisions::MatchRecommendationShelterAgency) { |_step, contact| contact.id != viewer.id } }

        it 'includes it only for the contacts the step names' do
          expect(include_name?(shelter)).to be(true)
          expect(include_name?(viewer)).to be(false)
        end

        it 'still withholds it from a contact without access' do
          expect(include_name?(outsider)).to be(false)
        end

        it 'still withholds it for a confidential client' do
          client.update!(confidential: true)

          expect(include_name?(shelter)).to be(false)
        end

        it 'still withholds it with the Site Config setting off' do
          set_config(include_client_name_in_notifications: false)

          expect(include_name?(shelter)).to be(false)
        end
      end
    end
  end

  context 'for agencies whose access depends on the release of information' do
    let(:hsa) { contact_with.tap { |c| match.housing_subsidy_admin_contacts << c } }
    let(:ssp) { contact_with.tap { |c| match.ssp_contacts << c } }
    let(:hsp) { contact_with.tap { |c| match.hsp_contacts << c } }
    let(:full_name) { ['Client Name', 'Zelda Quimby'] }
    let(:withheld) { ['Client Name', "(name withheld — #{match.id})"] }

    before do
      route.update!(contacts_editable_by_hsa: false)
      # Without this, a client with no release is confidential and the name is hidden before access is checked.
      set_config(limit_client_names_on_matches: false)
      reach(dnd_step)
      reach(shelter_step)
    end

    def shelter_accepts
      shelter_step.update_columns(status: 'accepted')
      reach(match.schedule_criminal_hearing_housing_subsidy_admin_decision)
    end

    def client_lines
      { hsa: client_line(hsa), ssp: client_line(ssp), hsp: client_line(hsp) }
    end

    it 'includes the name once the shelter agency accepts for a client with a full release' do
      shelter_accepts

      expect(client_lines).to eq(hsa: full_name, ssp: full_name, hsp: full_name)
    end

    it 'withholds the name after the shelter agency accepts for a client without a full release' do
      client.update!(housing_release_status: nil)
      shelter_accepts

      expect(client_lines).to eq(hsa: withheld, ssp: withheld, hsp: withheld)
    end

    it 'withholds the name until the shelter agency accepts' do
      expect(client_lines).to eq(hsa: withheld, ssp: withheld, hsp: withheld)
    end

    context 'where the housing subsidy administrator edits match contacts' do
      before { route.update!(contacts_editable_by_hsa: true) }

      it 'includes the name only for the administrator before the shelter agency accepts' do
        expect(client_lines).to eq(hsa: full_name, ssp: withheld, hsp: withheld)
      end

      it 'withholds the name from the administrator for a client without a full release' do
        client.update!(housing_release_status: nil)

        expect(client_line(hsa)).to eq(withheld)
      end
    end
  end

  context 'before the first client step' do
    before { reach(dnd_step) }

    it 'hides the name from a contact who can view all clients' do
      add_identifier

      expect(include_name?(viewer)).to be(false)
      expect(client_line(viewer)).to eq(['Client Name', '(name hidden)'])
    end

    it 'hides the identifier from a contact who has no access yet' do
      add_identifier

      expect(client_line(shelter)).to eq(['Client Name', '(name hidden)'])
    end

    it 'includes the name for a contact who can reject matches' do
      expect(include_name?(rejecter)).to be(true)
    end

    it 'includes the name for a contact who can approve matches, though the match list hides it' do
      expect(include_name?(approver)).to be(true)
      expect(ClientOpportunityMatch.find(match.id).client_name_listed_for?(approver)).to be(false)
    end

    it 'hides a confidential name from a contact who can approve matches' do
      client.update!(confidential: true)

      expect(include_name?(approver)).to be(false)
    end
  end

  context 'with no started step' do
    it 'withholds the name from a contact who can view all clients' do
      expect(include_name?(viewer)).to be(false)
    end

    it 'includes the name for a contact who can reject matches' do
      expect(include_name?(rejecter)).to be(true)
    end
  end
end
