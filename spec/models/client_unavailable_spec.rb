###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Client, '#unavailable', type: :model do
  let(:route) { create(:default_route) }
  let(:opportunity) { create(:opportunity) }
  let!(:match) { create(:client_opportunity_match, opportunity: opportunity, match_route: route) }
  let(:client) { match.client }

  before do
    opportunity.sub_program.program.update!(match_route: route)
    opportunity.update!(available_candidate: false)
  end

  def park
    client.unavailable(cancel_all: true, contact_id: create(:contact).id)
  end

  it "cancels the client's active match and returns its vacancy to matching" do
    park

    expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'canceled')
    expect(MatchEvents::Parked.where(match_id: match.id).count).to eq(1)
    expect(opportunity.reload.available_candidate).to eq(true)
  end

  it 'leaves a match successful when it succeeds before the vacancy lock is granted' do
    waiting = true
    allow_any_instance_of(Opportunity).to receive(:lock!).and_wrap_original do |lock, *args|
      if waiting
        waiting = false
        ClientOpportunityMatch.find(match.id).succeeded!
      end
      lock.call(*args)
    end

    park

    expect(match.reload).to have_attributes(active: false, closed: true, closed_reason: 'success')
    expect(MatchEvents::Parked.where(match_id: match.id)).to be_empty
    expect(opportunity.reload).to have_attributes(available: false, available_candidate: false)
  end
end
