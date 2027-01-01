###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddVacancySubmissionEmailsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :vacancy_submission_emails, :string, default: 'all', null: false
  end
end
