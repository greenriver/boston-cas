###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class HousingAttributeDefinitionsController < ApplicationController
    before_action :require_can_manage_config!
    before_action :load_definition, only: [:edit, :update, :merge_form, :merge]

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

    def merge_form
      load_merge_form
    end

    def merge
      result = merge_value? ? merge_values : merge_definitions
      redirect_to admin_housing_attribute_definitions_path, notice: merge_notice(result) if result
    rescue HousingAttributeDefinitions::Merge::Error => e
      render_merge_error(e.message)
    end

    private def merge_value?
      params[:source_value_id].present?
    end

    private def merge_values
      source = @definition.definition_values.find(params[:source_value_id])
      target = @definition.definition_values.find_by(id: params[:target_value_id])
      return render_merge_error('Choose a value to merge into.') if target.nil?

      HousingAttributeDefinitions::Merge.values(source: source, target: target)
    end

    private def merge_definitions
      target = HousingAttributeDefinition.find_by(id: params[:target_id])
      return render_merge_error('Choose an attribute to merge into.') if target.nil?

      target_value = HousingAttributeDefinitionValue.find_by(id: params[:target_value_id]) if params[:target_value_id].present?
      return render_merge_error('Choose a value to give the moved rows.') if HousingAttributeDefinitions::Merge.needs_target_value?(source: @definition, target: target) && target_value.nil?

      HousingAttributeDefinitions::Merge.definitions(source: @definition, target: target, target_value: target_value)
    end

    private def render_merge_error(message)
      @merge_error = message
      load_merge_form
      render :merge_form, status: :unprocessable_entity
      nil
    end

    private def merge_notice(result)
      "Merged. #{result[:rows_moved]} moved, #{result[:rows_deduplicated]} removed as duplicates, " \
        "#{result[:drafts_updated]} vacancy drafts updated, #{result[:values_dropped]} values dropped."
    end

    private def load_merge_form
      @target_options = HousingAttributeDefinition.active.where.not(id: @definition.id).ordered
      @target = HousingAttributeDefinition.find_by(id: params[:target_id]) if params[:target_id].present?
      return unless @target

      @needs_target_value = HousingAttributeDefinitions::Merge.needs_target_value?(source: @definition, target: @target)
      @values_dropped = HousingAttributeDefinitions::Merge.values_dropped_count(source: @definition, target: @target) if @definition.has_values? && !@target.has_values?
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
