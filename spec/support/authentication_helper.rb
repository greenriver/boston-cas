###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module AuthenticationHelper
  # Devise defines authenticate_user! when the routes load, and Rails loads them lazily.
  def authenticate user
    Rails.application.reload_routes_unless_loaded
    request.env['HTTPS'] = 'on'
    allow(controller).to receive(:authenticate_user!).and_return(true)
    allow(controller).to receive(:current_user).and_return(user)
  end
end
