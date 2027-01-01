###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class AddReceiveVacancySubmissionEmailsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :receive_vacancy_submission_emails, :boolean, default: true, null: false
  end
end
