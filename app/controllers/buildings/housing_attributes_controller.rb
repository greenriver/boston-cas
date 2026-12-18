###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Buildings
  class HousingAttributesController < ::HousingAttributesController
    # Runs ahead of record lookup so an unauthorized user learns nothing about which rows exist.
    prepend_before_action :require_can_edit_buildings!
    prepend_before_action :authenticate_user!

    private

    def set_housingable
      @housingable = Building.find(params[:building_id].to_i)
    end
  end
end
