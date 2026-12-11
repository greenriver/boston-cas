###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class HousingAttributesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_housingable # Must be defined on the child class
  before_action :set_attribute, only: [:edit, :update, :destroy]

  include AjaxModalRails::Controller

  def index
  end

  def new
    @definition = nil
    @value_ids = []
    @text_value = nil
  end

  def create
    @definition = HousingAttributeDefinition.find_by(id: attribute_params[:definition_id])
    @value_ids = submitted_value_ids
    @text_value = attribute_params[:text_value]
    return render_with_errors(:new, ['Choose an attribute']) unless @definition

    apply_and_respond(:new)
  end

  def edit
    @definition = @attribute.definition
    @value_ids = held_rows.pluck(:definition_value_id)
    @text_value = held_rows.first&.text_value
  end

  def update
    @definition = @attribute.definition
    @value_ids = submitted_value_ids
    @text_value = attribute_params[:text_value]
    apply_and_respond(:edit)
  end

  def destroy
    definition = @attribute.definition
    HousingAttributes::Apply.remove(housingable: @housingable, definition: definition)

    flash[:notice] = "Attribute '#{definition.name}' removed"
    redirect_to edit_polymorphic_path(@housingable)
  end

  def values
    @definition = HousingAttributeDefinition.includes(:definition_values).find_by(id: params[:definition_id])
    @options = []
    @selected_ids = []
    if @definition&.list?
      @selected_ids = @housingable.housing_attributes.where(definition_id: @definition.id).pluck(:definition_value_id)
      @options = @definition.offerable_values(@selected_ids)
    end
    render layout: false
  end

  private

  def apply_and_respond(template)
    apply = HousingAttributes::Apply.new(housingable: @housingable, definition: @definition, value_ids: @value_ids, text_value: @text_value)
    if apply.call
      redirect_to edit_polymorphic_path(@housingable)
    else
      render_with_errors(template, apply.errors)
    end
  end

  def render_with_errors(template, errors)
    @errors = errors
    render template
  end

  def set_attribute
    @attribute = @housingable.housing_attributes.find(params[:id].to_i)
  end

  def held_rows
    @housingable.housing_attributes.where(definition_id: @definition.id)
  end

  def attribute_params
    params.fetch(:housing_attribute, {}).permit(:definition_id, :text_value, definition_value_ids: [])
  end

  def submitted_value_ids
    Array(attribute_params[:definition_value_ids]).compact_blank.map(&:to_i)
  end
end
