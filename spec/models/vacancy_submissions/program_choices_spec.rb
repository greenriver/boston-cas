###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissions::ProgramChoices do
  let(:building) { create(:building) }
  let(:user) { create(:user).tap { |u| u.roles << create(:role, can_view_assigned_programs: true) } }
  let(:program) { create(:program, name: 'Own Program') }
  let(:hidden_program) { create(:program, name: 'Hidden Program') }
  let!(:permission) { EntityViewPermission.create!(entity: program, agency: user.agency, editable: false) }
  let!(:sub_program) { sub_program_of(program, name: 'Own') }
  let!(:hidden_sub_program) { sub_program_of(hidden_program, name: 'Hidden') }
  let!(:hidden_sibling) { sub_program_of(hidden_program, name: 'Hidden Sibling') }

  def sub_program_of(owner, **attributes)
    create(:sub_program, program: owner, program_type: 'Project-Based', building: building, **attributes)
  end

  def submission_for(target, saved:)
    send(saved ? :create : :build, :vacancy_submission, user: user, the_program: target.program, the_sub_program: target)
  end

  def choices(submission = nil)
    described_class.new(user: user, submission: submission)
  end

  def offered_sub_program_ids(submission = nil)
    choices(submission).as_json_data.flat_map { |entry| entry[:sub_programs].pluck(:id) }
  end

  describe '#find_program' do
    it 'finds a program the user can access, and no other' do
      expect([choices.find_program(program.id), choices.find_program(hidden_program.id)]).to eq([program, nil])
    end

    it "finds a saved submission's own program without access" do
      submission = submission_for(hidden_sub_program, saved: true)

      expect(choices(submission).find_program(hidden_program.id)).to eq(hidden_program)
    end

    it "does not find an unsaved submission's program without access" do
      submission = submission_for(hidden_sub_program, saved: false)

      expect(choices(submission).find_program(hidden_program.id)).to be_nil
    end
  end

  describe '#find_sub_program' do
    it 'finds a sub-program of a program the user can access, and no other' do
      expect([choices.find_sub_program(sub_program.id), choices.find_sub_program(hidden_sub_program.id)]).to eq([sub_program, nil])
    end

    it 'finds a closed sub-program' do
      sub_program.update!(closed: true)

      expect(choices.find_sub_program(sub_program.id)).to eq(sub_program)
    end

    it 'does not find a sub-program of another program' do
      EntityViewPermission.create!(entity: hidden_program, agency: user.agency, editable: false)

      expect(choices.find_sub_program(hidden_sub_program.id, program: program)).to be_nil
      expect(choices.find_sub_program(hidden_sub_program.id, program: hidden_program)).to eq(hidden_sub_program)
    end

    it "finds a saved submission's own sub-program without access, and not its sibling" do
      lookup = choices(submission_for(hidden_sub_program, saved: true))

      expect([lookup.find_sub_program(hidden_sub_program.id), lookup.find_sub_program(hidden_sibling.id)]).to eq([hidden_sub_program, nil])
    end

    it "does not find a saved submission's own sub-program under another program" do
      submission = submission_for(hidden_sub_program, saved: true)

      expect(choices(submission).find_sub_program(hidden_sub_program.id, program: program)).to be_nil
    end

    it "does not find an unsaved submission's sub-program without access" do
      submission = submission_for(hidden_sub_program, saved: false)

      expect(choices(submission).find_sub_program(hidden_sub_program.id)).to be_nil
    end
  end

  describe '#programs' do
    it "offers the user's programs and a saved submission's own" do
      sub_program_of(create(:program, name: 'Another Hidden Program'), name: 'Unrelated')

      expect(choices(submission_for(hidden_sub_program, saved: true)).programs).to eq([hidden_program, program])
    end

    it "does not offer an unsaved submission's program without access" do
      expect(choices(submission_for(hidden_sub_program, saved: false)).programs).to eq([program])
    end

    it 'leaves out a program once all of its sub-programs are closed' do
      other = sub_program_of(program, name: 'Other')

      sub_program.update!(closed: true)
      expect(choices.programs).to eq([program])

      other.update!(closed: true)
      expect(choices.programs).to eq([])
    end

    it 'leaves out a program with no sub-programs' do
      empty_program = create(:program, name: 'Empty Program')
      EntityViewPermission.create!(entity: empty_program, agency: user.agency, editable: false)

      expect(choices.programs).to eq([program])
    end

    [true, false].each do |saved|
      it "keeps #{saved ? 'a saved' : 'an unsaved'} submission's own program when all of its sub-programs are closed" do
        sub_program.update!(closed: true)

        expect(choices(submission_for(sub_program, saved: saved)).programs).to eq([program])
      end
    end

    it "keeps a saved submission's own program after its sub-program moves to another program" do
      submission = submission_for(sub_program, saved: true)
      sub_program.update!(program: hidden_program)

      expect(choices(submission).programs).to eq([program])
    end
  end

  describe '#as_json_data' do
    it "describes each program's sub-programs for the form" do
      sub_program.update!(name: '')

      expect(choices.as_json_data).to eq(
        [
          {
            id: program.id,
            name: 'Own Program',
            resource_type: nil,
            sub_programs: [{ id: sub_program.id, name: '(unnamed)', is_voucher: false, program_type: 'Project-Based' }],
          },
        ],
      )
    end

    it "lists a program's sub-programs by name, each with its own voucher flag" do
      voucher = create(:sub_program, program: program, program_type: 'Tenant-Based', name: 'Another')

      expect(choices.as_json_data.sole[:sub_programs]).to eq(
        [
          { id: voucher.id, name: 'Another', is_voucher: true, program_type: 'Tenant-Based' },
          { id: sub_program.id, name: 'Own', is_voucher: false, program_type: 'Project-Based' },
        ],
      )
    end

    [true, false].each do |saved|
      it "leaves out closed sub-programs except the #{saved ? 'saved' : 'unsaved'} submission's own" do
        other = sub_program_of(program, name: 'Other')
        [sub_program, other].each { |record| record.update!(closed: true) }

        expect(offered_sub_program_ids(submission_for(sub_program, saved: saved))).to eq([sub_program.id])
        expect(choices.as_json_data).to eq([])
      end
    end

    it "offers only a saved submission's own sub-program of a program the user cannot access" do
      expect(offered_sub_program_ids(submission_for(hidden_sub_program, saved: true))).to contain_exactly(sub_program.id, hidden_sub_program.id)
    end

    it "leaves out an unsaved submission's own sub-program when its program is not accessible" do
      expect(offered_sub_program_ids(submission_for(hidden_sub_program, saved: false))).to eq([sub_program.id])
    end
  end
end
