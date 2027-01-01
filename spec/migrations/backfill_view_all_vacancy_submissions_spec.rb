###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261231000003_backfill_view_all_vacancy_submissions.rb')

RSpec.describe BackfillViewAllVacancySubmissions do
  def migrate
    ActiveRecord::Migration.suppress_messages { described_class.new.up }
  end

  def granted_role_names
    Role.where(can_view_all_vacancy_submissions: true).pluck(:name)
  end

  it 'grants view all to each pairing of program-wide access with a vacancy permission' do
    program_permissions = [:can_view_programs, :can_edit_programs]
    vacancy_permissions = [:can_view_opportunities, :can_add_vacancies, :can_review_vacancies]
    names = program_permissions.product(vacancy_permissions).map do |pair|
      create(:role, name: pair.join(' '), **pair.index_with(true)).name
    end

    migrate

    expect(granted_role_names).to match_array(names)
  end

  it 'leaves out roles that hold only one side of the pairing' do
    [
      :can_view_programs, :can_edit_programs,
      :can_view_opportunities, :can_add_vacancies, :can_review_vacancies
    ].each { |permission| create(:role, name: "only #{permission}", permission => true) }

    migrate

    expect(granted_role_names).to be_empty
  end

  it 'leaves out roles whose program access is limited to assigned programs' do
    create(:role, name: 'assigned', can_view_assigned_programs: true, can_edit_assigned_programs: true, can_add_vacancies: true, can_review_vacancies: true)

    migrate

    expect(granted_role_names).to be_empty
  end

  it 'never grants the assigned permission' do
    create(:role, name: 'reviewer', can_view_programs: true, can_review_vacancies: true)

    migrate

    expect(Role.where(can_view_assigned_vacancy_submissions: true)).to be_empty
  end
end
