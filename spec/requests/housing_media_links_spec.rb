###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Housing media links', type: :request do
  let(:user) { create(:user) }
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }

  def media_link(housingable)
    HousingMediaLink.create!(housingable: housingable, label: 'Photo', url: 'https://example.com/photo')
  end

  before do
    user.roles << create(:role, can_edit_buildings: true)
    sign_in user
  end

  it 'removes a link that belongs to the building' do
    link = media_link(building)

    delete building_housing_media_link_path(building, link)

    expect(HousingMediaLink.exists?(link.id)).to be(false)
  end

  it 'returns not found and keeps the link when it belongs to a unit' do
    link = media_link(unit)

    delete building_housing_media_link_path(building, link)

    expect(response).to have_http_status(:not_found)
    expect(HousingMediaLink.exists?(link.id)).to be(true)
  end

  it 'returns not found and keeps the link when it belongs to another building' do
    link = media_link(create(:building))

    delete building_housing_media_link_path(building, link)

    expect(response).to have_http_status(:not_found)
    expect(HousingMediaLink.exists?(link.id)).to be(true)
  end
end
