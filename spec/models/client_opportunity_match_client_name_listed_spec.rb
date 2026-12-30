###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ClientOpportunityMatch, '#client_name_listed_for?', type: :model do
  let(:route) { MatchRoutes::Default.first }
  let(:client) { create(:client, housing_release_status: 'Full HAN Release') }
  let(:match) { create(:client_opportunity_match, match_route: route, client: client) }
  let(:contact) { create(:user).contact }
  let(:rejecter) do
    user = create(:user)
    user.roles << create(:role, can_reject_matches: true)
    user.contact
  end

  def reach(step)
    match.public_send("#{step}_decision").initialize_decision!(send_notifications: false)
  end

  before { reach(:match_recommendation_dnd_staff) }

  it 'is false before the first client step for a contact who cannot reject matches' do
    expect(match.client_name_listed_for?(contact)).to be(false)
  end

  it 'is false before the first client step when there is no contact' do
    expect(match.client_name_listed_for?(nil)).to be(false)
  end

  it 'is true before the first client step for a contact who can reject matches' do
    expect(match.client_name_listed_for?(rejecter)).to be(true)
  end

  it 'is true at the first client step' do
    reach(:match_recommendation_shelter_agency)

    expect(match.client_name_listed_for?(contact)).to be(true)
  end

  # Holding closed matches to the first client step applies to emails only.
  it 'is true for a match closed before the first client step' do
    match.update!(active: false, closed: true, closed_reason: 'canceled')

    expect(ClientOpportunityMatch.find(match.id).client_name_listed_for?(contact)).to be(true)
  end

  context 'with a confidential client' do
    before { client.update!(confidential: true) }

    it 'is false even for a contact who can reject matches' do
      expect(match.client_name_listed_for?(rejecter)).to be(false)
    end

    it 'is true when confidential names are shown' do
      expect(match.client_name_listed_for?(rejecter, show_confidential: true)).to be(true)
    end
  end
end
