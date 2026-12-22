###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Units
  class HousingAttributesController < ::HousingAttributesController
    # Runs ahead of record lookup so an unauthorized user learns nothing about which rows exist.
    prepend_before_action :require_can_edit_units!
    prepend_before_action :authenticate_user!

    private

    def set_housingable
      @housingable = Unit.find(params[:unit_id].to_i)
    end
  end
end
