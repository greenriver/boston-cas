###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'UnitForBuilding', type: :request do
  let!(:admin_role) { create(:admin_role) }
  let!(:admin) { create(:user) }
  let(:route) { create(:default_route) }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program) }
  let(:building) { create(:building) }

  before do
    admin.roles << admin_role
    sign_in admin
  end

  describe 'POST create' do
    it 'renders the form with the error and creates nothing when the name is blank' do
      expect do
        post program_sub_program_unit_for_building_index_path(program, sub_program),
             params: { unit_for_building: { name: '', building_id: building.id } }
      end.not_to change(Unit, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("Name can't be blank")
      expect(response.body).to include(building.name)
    end
  end
end
