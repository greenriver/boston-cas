###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributeDefinitionValue do
  let(:definition) { create(:housing_attribute_definition, :with_values, name: 'Utilities') }

  it 'rejects a live duplicate value ignoring case, and allows the value of a deleted one' do
    old = definition.definition_values.find_by!(value: 'One')
    duplicate = build(:housing_attribute_definition_value, definition: definition, value: 'one')
    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:value]).to include('has already been taken')

    old.destroy
    expect(create(:housing_attribute_definition_value, definition: definition, value: 'one').value).to eq('one')
  end

  it 'squishes whitespace in the value' do
    expect(create(:housing_attribute_definition_value, definition: definition, value: "  Gas \n heat ").reload.value).to eq('Gas heat')
  end
end
