###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class HousingAttributeDefinitionsController < ApplicationController
    before_action :require_can_manage_config!
    before_action :load_definition, only: [:edit, :update]

    def index
      @grouped_definitions = HousingAttributeDefinition.grouped(HousingAttributeDefinition.all)
      @usage_counts = HousingAttribute.group(:definition_id).count
    end

    def new
      @definition = HousingAttributeDefinition.new(has_values: false, active: true, sort_order: 0)
    end

    def create
      @definition = HousingAttributeDefinition.new
      if save_definition
        redirect_to admin_housing_attribute_definitions_path, notice: 'Housing attribute created.'
      else
        render :new
      end
    end

    def edit
    end

    def update
      if save_definition
        redirect_to admin_housing_attribute_definitions_path, notice: 'Housing attribute updated.'
      else
        render :edit
      end
    end

    private def load_definition
      @definition = HousingAttributeDefinition.find(params[:id])
    end

    private def save_definition
      HousingAttributeDefinition.transaction do
        @definition.assign_attributes(definition_params)
        raise ActiveRecord::Rollback unless @definition.save

        @definition.sync_applicabilities!(applicability_params) if applicability_params
        true
      end || false
    rescue ActiveRecord::RecordInvalid => e
      @definition.errors.add(:base, e.message)
      false
    end

    private def definition_params
      params.require(:housing_attribute_definition).permit(
        :name, :group_name, :sort_order, :has_values, :active,
        definition_values_attributes: [:id, :value, :sort_order, :active]
      )
    end

    private def applicability_params
      return @applicability_params if defined?(@applicability_params)

      raw = params.require(:housing_attribute_definition)[:applicabilities]
      @applicability_params = raw.respond_to?(:permit) ? raw.permit(*HousingAttributeApplicability::FIELDS.map { |field| { field => [] } }).to_h : nil
    end
  end
end
