###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class HousingAttributeDefinitionsController < ApplicationController
    before_action :require_can_manage_config!
    before_action :load_definition, only: [:edit, :update, :usage, :destroy]

    def index
      @grouped_definitions = HousingAttributeDefinition.grouped(HousingAttributeDefinition.all)
      @usage_counts = HousingAttributeDefinitions::Usage.counts
    end

    def new
      @definition = HousingAttributeDefinition.new(value_type: 'none', active: true, sort_order: 0)
      @applicability_selections = HousingAttributeApplicability.default_selections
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

    def destroy
      if @definition.destroy
        redirect_to admin_housing_attribute_definitions_path, notice: 'Housing attribute deleted.'
      else
        redirect_to edit_admin_housing_attribute_definition_path(@definition), alert: @definition.errors.full_messages.to_sentence
      end
    end

    def usage
      @entries = HousingAttributeDefinitions::Usage.new(@definition).entries(page: page_param, per: 50)
      submission_ids = @entries.select { _1.type == 'VacancySubmission' }.map { _1.record.id }
      @visible_submission_ids = VacancySubmission.visible_by(current_user).where(id: submission_ids).pluck(:id).to_set
    end

    private def page_param
      page = params[:page].to_s.to_i
      page.between?(1, 100_000) ? page : 1
    end

    private def load_definition
      @definition = HousingAttributeDefinition.find(params[:id])
    end

    private def save_definition
      @posted_required_when_rules = required_when_rule_params
      @applicability_selections = applicability_params
      HousingAttributeDefinition.transaction do
        @definition.assign_attributes(definition_params)
        raise ActiveRecord::Rollback unless @definition.save

        @definition.sync_applicabilities!(applicability_params) if applicability_params
        @definition.sync_required_when_rules!(required_when_rule_params) if required_when_rule_params
        true
      end || false
    rescue ActiveRecord::RecordInvalid => e
      @definition.errors.add(:base, e.message)
      false
    end

    private def definition_params
      permitted = [:name, :hint, :group_id, :sort_order, :active, :allow_multiple, { definition_values_attributes: [:id, :value, :sort_order, :active] }]
      permitted << :value_type if @definition.new_record?
      params.require(:housing_attribute_definition).permit(*permitted)
    end

    # Nil when the Required when section was not posted, so the rules stay as
    # they are. Rows are read in key order; each row permits only the rule fields.
    private def required_when_rule_params
      return @required_when_rule_params if defined?(@required_when_rule_params)

      attributes = params.require(:housing_attribute_definition)
      @required_when_rule_params = if attributes[:required_when_rules_posted].blank?
        nil
      else
        raw = attributes[:required_when_rules]
        rows = raw.respond_to?(:keys) ? raw.keys.sort_by(&:to_i).map { |key| raw[key] } : []
        permitted = [:trigger_definition_id, :trigger_value_id, { match_route_ids: [], program_types: [], building_ids: [] }]
        rows.select { |row| row.respond_to?(:permit) }.map { |row| row.permit(*permitted).to_h }
      end
    end

    private def applicability_params
      return @applicability_params if defined?(@applicability_params)

      raw = params.require(:housing_attribute_definition)[:applicabilities]
      @applicability_params = raw.respond_to?(:permit) ? raw.permit(*HousingAttributeApplicability::FIELDS.map { |field| { field => [] } }).to_h : nil
    end
  end
end
