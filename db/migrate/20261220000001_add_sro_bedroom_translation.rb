###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# Vacancy drafts store the SRO bedroom option as 'SRO'; this sets the wording users see
# unless an installation already set its own.
class AddSroBedroomTranslation < ActiveRecord::Migration[8.1]
  KEY = 'SRO'
  TEXT = 'Single Room Occupancy (SRO)'

  def up
    translation = Translation.where(key: KEY).order(:id).first_or_initialize
    return if translation.text.present?

    translation.update!(text: TEXT)
    Translation.invalidate_translation_cache(KEY)
  end

  def down
    Translation.where(key: KEY, text: TEXT).update_all(text: nil)
    Translation.invalidate_translation_cache(KEY)
  end
end
