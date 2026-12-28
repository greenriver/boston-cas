###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddSubmittedAtToVacancySubmissions < ActiveRecord::Migration[8.1]
  def change
    add_column :vacancy_submissions, :submitted_at, :datetime

    reversible do |dir|
      # Every existing row was submitted when it was created. SQL leaves updated_at, which orders the list.
      dir.up { execute 'UPDATE vacancy_submissions SET submitted_at = created_at' }
    end
  end
end
