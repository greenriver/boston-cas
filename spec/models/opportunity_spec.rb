###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Opportunity, '#match_activatable_by?', type: :model do
  let(:opportunity) { create(:opportunity, voucher: create(:voucher)) }

  def user_with(**permissions)
    create(:user).tap { |user| user.roles << create(:role, **permissions) }
  end

  def assign_program_to(user)
    EntityViewPermission.create!(entity: opportunity.sub_program.program, agency: user.agency, editable: true)
  end

  it 'is true for a user who can activate matches and edit all clients' do
    expect(opportunity.match_activatable_by?(user_with(can_activate_matches: true, can_edit_all_clients: true))).to be(true)
  end

  it 'is false for a user who can edit all clients but not activate matches' do
    expect(opportunity.match_activatable_by?(user_with(can_edit_all_clients: true))).to be(false)
  end

  it 'without permission to edit all clients, requires edit access to the opportunity' do
    user = user_with(can_activate_matches: true, can_view_assigned_programs: true, can_edit_assigned_programs: true)
    expect(opportunity.match_activatable_by?(user)).to be(false)

    assign_program_to(user)
    expect(Opportunity.find(opportunity.id).match_activatable_by?(user)).to be(true)
  end

  context 'with a user who can activate matches and edit all clients' do
    let(:user) { user_with(can_activate_matches: true, can_edit_all_clients: true) }

    it 'is false when the voucher is unavailable' do
      opportunity.voucher.update!(available: false)

      expect(opportunity.match_activatable_by?(user)).to be(false)
    end

    it 'is false once a match on the opportunity has succeeded' do
      create(:client_opportunity_match, opportunity: opportunity, active: false, closed: true, closed_reason: 'success')

      expect(opportunity.match_activatable_by?(user)).to be(false)
    end
  end
end

RSpec.describe Opportunity, '#show_alternate_clients_to?', type: :model do
  let(:opportunity) { create(:opportunity, voucher: create(:voucher)) }
  let(:initial_contact) { create(:user).contact }

  before do
    match = create(:client_opportunity_match, opportunity: opportunity, match_route: opportunity.match_route, active: true)
    initial_contacts = opportunity.match_route.initial_contacts_for_match
    match.public_send(initial_contacts) << initial_contact
    opportunity.sub_program.public_send(initial_contacts) << initial_contact
  end

  def allow_alternate_matches(user)
    user.tap { |u| u.roles << create(:role, can_see_alternate_matches: true) }
  end

  it 'is true for an initial contact on the vacancy' do
    expect(opportunity.show_alternate_clients_to?(allow_alternate_matches(initial_contact.user))).to be(true)
  end

  it 'is false for a user with no contact record' do
    expect(opportunity.show_alternate_clients_to?(allow_alternate_matches(create(:user, contact: nil)))).to be(false)
  end
end
