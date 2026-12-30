###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ClientOpportunityMatch, 'access for a user with no contact record', type: :model do
  let(:user) { create(:user, contact: nil).tap { |u| u.roles << create(:role, can_view_assigned_programs: true) } }
  let!(:assigned_match) { create_match }
  let!(:other_match) { create_match.tap { |match| match.shelter_agency_contacts << create(:user).contact } }

  before { EntityViewPermission.create!(entity: assigned_match.program, agency: user.agency, editable: false) }

  def create_match
    program = create(:program, match_route: MatchRoutes::Default.first)
    opportunity = create(:opportunity, voucher: create(:voucher, sub_program: create(:sub_program, program: program)))
    create(:client_opportunity_match, match_route: program.match_route, opportunity: opportunity)
  end

  it 'lists only matches on programs the user can see' do
    expect(described_class.accessible_by_user(user)).to contain_exactly(assigned_match)
  end

  it 'gives access only to matches on programs the user can see' do
    expect(assigned_match.accessible_by?(user)).to be(true)
    expect(other_match.accessible_by?(user)).to be(false)
  end
end
