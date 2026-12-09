###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module MatchDecisionReasons
  class Base < ApplicationRecord
    CLIENT_REJECTED = 2
    PROVIDER_REJECTED = 3

    OTHER_NAME = 'Other'
    VACANCY_FILLED_NAME = 'Vacancy filled by other client'
    CLIENT_HOUSED_ELSEWHERE_NAME = 'Client received another housing opportunity'
    # Must match the seed CSV exactly, including the curly apostrophe in "Don’t".
    NOT_WORKING_WITH_CLIENT_NAMES = [
      'Barred from working with agency',
      'Hospitalized',
      'Don’t know / disappeared',
      'Incarcerated',
    ].freeze
    # Code finds these reasons by name, so a rename breaks it. Add any new name lookup here.
    LOCKED_NAMES = [OTHER_NAME, VACANCY_FILLED_NAME, CLIENT_HOUSED_ELSEWHERE_NAME, *NOT_WORKING_WITH_CLIENT_NAMES].freeze

    self.table_name = 'match_decision_reasons'
    acts_as_paranoid

    has_many :decisions, class_name: 'MatchDecisions::Base', foreign_key: :decline_reason_id

    scope :active, -> { where(active: true, limited: false) }
    scope :limited, -> { where(active: true, limited: true) }

    scope :ineligible_in_warehouse, -> do
      where(ineligible_in_warehouse: true)
    end

    validates :name, presence: true
    # Lookups use find_by(name:), which skips deleted rows and returns any one match.
    validates :name, uniqueness: { conditions: -> { where(deleted_at: nil) } }, if: -> { will_save_change_to_name? && name.in?(LOCKED_NAMES) }
    validate :locked_name_unchanged, on: :update

    def name_locked?
      persisted? && name_in_database.in?(LOCKED_NAMES)
    end

    def title
      name
    end

    def referral_result_text
      return 'Client Rejected' if referral_result == CLIENT_REJECTED
      return 'Provider Rejected' if referral_result == PROVIDER_REJECTED

      ''
    end

    def other?
      name == OTHER_NAME
    end

    private def locked_name_unchanged
      return unless name_changed? && name_locked?

      errors.add(:name, 'cannot be changed because the application looks up this reason by name')
    end
  end
end
