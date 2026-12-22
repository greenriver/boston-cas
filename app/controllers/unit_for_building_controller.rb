###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class UnitForBuildingController < ApplicationController
  before_action :authenticate_user!
  before_action :require_can_add_vacancies!
  before_action :require_can_edit_units!, only: [:edit, :update]
  before_action :set_program
  before_action :set_sub_program
  include AjaxModalRails::Controller

  def new
    @unit = unit_source.new(building_id: params[:building_id])
    @buildings = building_scope
    @units = []
  end

  def create
    @unit = unit_source.new(unit_params)
    @unit.elevator_accessible = @unit.building&.elevator_accessible_default
    if @unit.save_with_default_housing_attributes
      flash[:notice] = unit_link_message(@unit, 'created')
      redirect_to program_sub_program_vouchers_path(program_id: @program.id, sub_program_id: @sub_program.id)
    else
      flash.now[:error] = @unit.errors.full_messages.to_sentence
      @buildings = building_scope
      @units = []
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @unit = unit_source.find(params[:id].to_i)
    @building = @unit.building
    @units = []
  end

  def update
    @unit = unit_source.find(params[:id].to_i)
    if @unit.update(unit_params.except(:building_id))
      flash[:notice] = unit_link_message(@unit, 'updated')
      redirect_to program_sub_program_vouchers_path(program_id: @program.id, sub_program_id: @sub_program.id)
    else
      flash.now[:error] = 'Unable to update unit'
      @building = @unit.building
      @units = []
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_program
    @program = Program.visible_or_editable_by(current_user).find(params[:program_id])
  end

  def set_sub_program
    @sub_program = @program.sub_programs.find(params[:sub_program_id])
  end

  def unit_link_message(unit, action)
    helpers.safe_join(
      ["Unit #{unit.name} in ", helpers.link_to(unit.building.name, building_path(unit.building)), " was successfully #{action}."],
    )
  end

  def unit_scope
    unit_source.all
  end

  def unit_source
    Unit
  end

  def building_scope
    Building.all
  end

  def unit_params
    params.require(:unit_for_building).permit(
      :name,
      :available,
      :building_id,
      :elevator_accessible,
    )
  end
end
