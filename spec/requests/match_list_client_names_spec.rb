###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Client names on the match list', type: :request do
  let(:route) { MatchRoutes::Default.first }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:voucher) { create(:voucher, sub_program: sub_program) }
  let(:opportunity) { create(:opportunity, voucher: voucher) }
  let(:client) { create(:client, first_name: 'Zelda', last_name: 'Quimby', housing_release_status: 'Full HAN Release') }
  let!(:match) { create(:client_opportunity_match, match_route: route, opportunity: opportunity, client: client) }
  let(:viewer_role) { create(:role, can_view_all_clients: true, can_view_all_matches: true, can_view_client_confidentiality: true) }
  let(:rejecter_role) { create(:role, can_view_all_clients: true, can_view_all_matches: true, can_reject_matches: true) }
  let(:user) { create(:user) }
  let(:role) { viewer_role }

  before do
    match.match_recommendation_dnd_staff_decision.initialize_decision!(send_notifications: false)
    route.update!(active: true)
    user.roles << role
    sign_in user
  end

  def listed_names(path = active_matches_path, **params)
    get path, params: { current_route: 'MatchRoutes::Default' }.merge(params)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).css('.clients__client-name').map { |node| node.text.strip }
  end

  def reach_first_client_step
    match.match_recommendation_shelter_agency_decision.initialize_decision!(send_notifications: false)
  end

  context 'before the first client step' do
    it 'hides the name from a user who cannot reject matches' do
      expect(listed_names).to eq(['(name hidden)'])
    end

    context 'as a user who can reject matches' do
      let(:role) { rejecter_role }

      it 'shows the name' do
        expect(listed_names).to eq(['Zelda Quimby'])
      end
    end
  end

  context 'on the closed list, for a match closed before the first client step' do
    before { match.update!(active: false, closed: true, closed_reason: 'canceled') }

    it 'shows the name to a user who cannot reject matches' do
      expect(listed_names(closed_matches_path)).to eq(['Zelda Quimby'])
    end
  end

  context 'at the first client step' do
    before { reach_first_client_step }

    it 'shows the name' do
      expect(listed_names).to eq(['Zelda Quimby'])
    end

    context 'with a confidential client' do
      before { client.update!(confidential: true) }

      it 'hides the name' do
        expect(listed_names).to eq(['(name hidden)'])
      end

      it 'shows the name when confidential names are turned on' do
        expect(listed_names(confidential_override: '1')).to eq(['Zelda Quimby'])
      end

      context 'as a user who cannot view confidential names' do
        let(:role) { rejecter_role }

        it 'keeps the name hidden when confidential names are requested' do
          expect(listed_names(confidential_override: '1')).to eq(['(name hidden)'])
        end
      end
    end
  end

  context 'as a user with no contact record' do
    let(:user) { create(:user, contact: nil) }
    let(:role) { rejecter_role }

    it 'lists the match without the name' do
      expect(listed_names).to eq(["(name withheld — #{match.id})"])
    end
  end
end
