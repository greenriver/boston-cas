###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class BackfillViewAllVacancySubmissions < ActiveRecord::Migration[8.1]
  # Keeps every submission visible to roles that see them all through program-wide access.
  def up
    execute <<~SQL.squish
      UPDATE roles SET can_view_all_vacancy_submissions = TRUE
      WHERE (can_view_programs OR can_edit_programs)
        AND (can_view_opportunities OR can_add_vacancies OR can_review_vacancies)
    SQL
  end

  def down
  end
end
