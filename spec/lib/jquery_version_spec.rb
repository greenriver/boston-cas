###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'jQuery version' do
  it 'is the same in the JavaScript tests as in the app' do
    package = JSON.parse(Rails.root.join('package.json').read)

    expect(package.dig('devDependencies', 'jquery')).to eq(Jquery::Rails::JQUERY_3_VERSION)
  end
end
