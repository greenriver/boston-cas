###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddArchiveAndSoftDeleteToVacancySubmissions < ActiveRecord::Migration[8.1]
  def change
    add_column :vacancy_submissions, :archived_from_status, :string
    add_column :vacancy_submissions, :deleted_at, :datetime
    add_index :vacancy_submissions, :deleted_at
  end
end
