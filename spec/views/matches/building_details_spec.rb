###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'matches/_building_details', type: :view do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }
  let(:voucher) { create(:voucher, unit: unit) }
  let(:opportunity) { create(:opportunity, voucher: voucher) }
  let(:match) { create(:client_opportunity_match, opportunity: opportunity) }

  before do
    laundry = create(:housing_attribute_definition, name: 'Laundry', group: create(:housing_attribute_group, name: 'Amenities', sort_order: 20), sort_order: 2)
    source = create(:housing_attribute_definition, name: 'Source', group: create(:housing_attribute_group, name: 'Funding', sort_order: 10), value_type: 'list', sort_order: 1)
    hud = create(:housing_attribute_definition_value, definition: source, value: 'HUD')
    create(:housing_attribute, housingable: unit, definition: laundry)
    create(:housing_attribute, housingable: unit, definition: source, definition_value: hud)
    rent = create(:housing_attribute_definition, :free_text, name: 'Rent', group: create(:housing_attribute_group, name: 'Costs', sort_order: 30))
    create(:housing_attribute, housingable: unit, definition: rent, text_value: '<b>$1,200</b>')
    allow(view).to receive(:can_edit_buildings?).and_return(false)
  end

  it 'shows unit attributes under group headings, with no colon for value-less ones' do
    render partial: 'matches/building_details', locals: { match: match }

    expect(rendered).to include('Laundry').and include('Source: HUD')
    expect(rendered).not_to include('Laundry:')
    expect(rendered.index('Funding')).to be < rendered.index('Amenities')
  end

  it 'shows free text as literal text' do
    render partial: 'matches/building_details', locals: { match: match }

    item = Nokogiri::HTML.fragment(rendered).css('.unit-attributes li').find { _1.text.include?('Rent') }
    expect(item.text.strip).to eq('Rent: <b>$1,200</b>')
    expect(Nokogiri::HTML.fragment(rendered).css('.unit-attributes b')).to be_empty
  end
end
