###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module Admin
  class ConfigsController < ApplicationController
    before_action :require_can_manage_config!
    before_action :set_config

    def index
    end

    def update
      if @config.update(config_params)
        redirect_to({ action: :index }, notice: 'Configuration updated')
      else
        render action: :index, error: 'The configuration failed to save.'
      end
    end

    private def config_params
      params.require(:config).permit(
        :dnd_interval,
        :warehouse_url,
        :require_cori_release,
        :limit_client_names_on_matches,
        :include_client_name_in_notifications,
        :ami,
        :vispdat_prioritization_scheme,
        :unavailable_for_length,
        :identified_client_assessment,
        :deidentified_client_assessment,
        :lock_days,
        :lock_grace_days,
        :include_note_in_email_default,
        :notify_all_on_progress_update,
        :send_match_summary_email_on,
        :vacancy_submission_mechanism,
        non_hmis_fields: [],
      )
    end

    def set_config
      @config = config_source.where(id: 1).first_or_create
    end

    def config_source
      Config
    end
  end
end
