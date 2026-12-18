###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'POST /vacancy_submissions/sub_program_section', type: :request do
  let(:user) { create(:user) }
  let(:program) { create(:program) }
  let(:building) { create(:building) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:rent) { create(:housing_attribute_definition, :free_text, name: 'Rent') }

  before do
    user.roles << create(:admin_role)
    sign_in user
  end

  it 'keeps forwarded unit text out of the activity log path' do
    post sub_program_section_vacancy_submissions_path(section: 'vacancy', sub_program_id: sub_program.id), params: {
      units: { '0' => { 'name' => 'Unit 4B', 'notes' => 'Unit 4B secret note', 'housing_attributes' => { '0' => { 'definition_id' => rent.id, 'definition_value_id' => '', 'text_value' => 'Unit 4B secret' } } } },
    }

    expect(response).to have_http_status(:ok)
    log = ActivityLog.where(action_name: 'sub_program_section').last
    expect(log).to be_present
    expect([log.method, log.path]).to eq(['POST', "/vacancy_submissions/sub_program_section?section=vacancy&sub_program_id=#{sub_program.id}"])
    expect(log.path).not_to include('secret')
  end
end
