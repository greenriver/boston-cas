###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class HousingAttributeGroupsController < ApplicationController
    before_action :require_can_manage_config!
    before_action :load_group, only: [:edit, :update, :destroy]

    def index
      @groups = HousingAttributeGroup.ordered
      @definition_counts = HousingAttributeDefinition.group(:group_id).count
    end

    def new
      @group = HousingAttributeGroup.new(sort_order: HousingAttributeGroup.next_sort_order)
    end

    def create
      @group = HousingAttributeGroup.new(group_params)
      if @group.save
        redirect_to admin_housing_attribute_groups_path, notice: 'Group created.'
      else
        render :new
      end
    end

    def edit
    end

    def update
      if @group.update(group_params)
        redirect_to admin_housing_attribute_groups_path, notice: 'Group updated.'
      else
        render :edit
      end
    end

    def destroy
      if @group.destroy
        redirect_to admin_housing_attribute_groups_path, notice: 'Group deleted.'
      else
        redirect_to admin_housing_attribute_groups_path, alert: "#{@group.name} has attributes and cannot be deleted."
      end
    end

    private def load_group
      @group = HousingAttributeGroup.find(params[:id])
    end

    private def group_params
      params.require(:housing_attribute_group).permit(:name, :sort_order, :vacancy_placement)
    end
  end
end
