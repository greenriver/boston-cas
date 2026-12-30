###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class Config < ApplicationRecord
  has_paper_trail

  after_save :invalidate_cache
  before_create :set_defaults
  serialize :non_hmis_fields, type: Array

  def never_send_match_summary_email?
    send_match_summary_email_on.nil?
  end

  def send_match_summary_email_on_day
    Date::DAYNAMES[send_match_summary_email_on]
  end

  def self.send_match_summary_email_on_options
    Date::DAYNAMES.map.with_index do |day, i|
      [day, i]
    end
  end

  def invalidate_cache
    self.class.invalidate_cache
  end

  def set_defaults
    self.dnd_interval ||= if Rails.env.production?
      7 # days
    else
      1
    end

    self.warehouse_url = 'https://hmis.boston.gov'
  end

  def self.invalidate_cache
    @settings = nil
    @settings_update_at = nil
  end

  def self.get(config)
    # Use cached config for 30 seconds
    return @settings.public_send(config) if @settings && @settings_update_at.present? && @settings_update_at > 30.seconds.ago && ! Rails.env.test? # always re-fetch for tests

    @settings = first_or_create
    @settings_update_at = Time.current
    @settings.public_send(config)
  end

  def self.using_pathways?
    get(:deidentified_client_assessment).include?('Pathways') || get(:identified_client_assessment).include?('Pathways')
  end

  def include_note_in_email_options
    @include_note_in_email_options ||= {
      'Never include match notes in email notifications' => nil,
      'Allow match notes in email notifications (default to no)' => false,
      'Allow match notes in email notifications (default to yes)' => true,
    }.freeze
  end

  def vacancy_submission_mechanism_options
    {
      'Traditional' => 'traditional',
      'Vacancy Submissions' => 'vacancy_submission',
    }.freeze
  end

  def self.active_vacancy_submission_mechanism_traditional?
    get(:vacancy_submission_mechanism)&.downcase == 'traditional'
  end
end
