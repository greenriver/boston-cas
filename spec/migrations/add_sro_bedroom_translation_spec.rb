###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261220000001_add_sro_bedroom_translation.rb')

RSpec.describe AddSroBedroomTranslation do
  def migrate
    ActiveRecord::Migration.suppress_messages { described_class.new.up }
  end

  it 'adds the SRO translation with the full wording' do
    migrate

    expect(Translation.where(key: 'SRO').pluck(:text)).to eq(['Single Room Occupancy (SRO)'])
  end

  it 'fills in an SRO translation that has no text' do
    Translation.create!(key: 'SRO', text: nil)

    migrate

    expect(Translation.where(key: 'SRO').pluck(:text)).to eq(['Single Room Occupancy (SRO)'])
  end

  it 'keeps SRO translation text an installation already set' do
    Translation.create!(key: 'SRO', text: 'Single room')

    migrate

    expect(Translation.where(key: 'SRO').pluck(:text)).to eq(['Single room'])
  end
end
