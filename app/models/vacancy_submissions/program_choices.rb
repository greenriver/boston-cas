###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissions
  # The programs and sub-programs a user can pick for a vacancy submission. Lookups find closed
  # sub-programs, so a save can say why it refuses one; the form's options leave them out, along with
  # programs that have no open sub-program.
  class ProgramChoices
    def initialize(user:, submission: nil)
      @user = user
      @submission = submission
    end

    def find_program(id)
      allowed_programs.find_by(id: id)
    end

    # Without program:, a sub-program of any allowed program is found.
    def find_sub_program(id, program: nil)
      sub_programs = allowed_sub_programs
      sub_programs = sub_programs.where(program_id: program.id) if program
      sub_programs.find_by(id: id)
    end

    def programs
      @programs ||= offered_programs.order(:name).includes(:match_route)
    end

    # Each program with its sub-programs, as the form's JavaScript reads them. A closed
    # sub-program is listed only when it is the submission's own.
    def as_json_data
      sub_programs_by_program = offered_sub_programs.order(:name).group_by(&:program_id)
      programs.map do |program|
        {
          id: program.id,
          name: program.name,
          resource_type: nil,
          sub_programs: sub_programs_by_program.fetch(program.id, []).map { |sub_program| sub_program_data(sub_program) },
        }
      end
    end

    private

    attr_reader :user, :submission

    # A saved submission keeps its program and sub-program selectable even when
    # the user has no access to that program.
    def allowed_programs
      programs = Program.visible_or_editable_by(user)
      return programs unless submission&.persisted?

      programs.or(Program.where(id: submission.program_id))
    end

    # A saved submission's program stays even when its sub-program has moved to another program.
    def offered_programs
      programs = allowed_programs.where(id: offered_sub_programs.select(:program_id))
      return programs unless submission&.persisted?

      programs.or(Program.where(id: submission.program_id))
    end

    def allowed_sub_programs
      sub_programs = SubProgram.where(program_id: Program.visible_or_editable_by(user).select(:id))
      return sub_programs unless submission&.persisted?

      sub_programs.or(SubProgram.where(id: submission.sub_program_id))
    end

    # The submission's own sub-program is added even unsaved; as_json_data lists it only under an
    # allowed program.
    def offered_sub_programs
      sub_programs = allowed_sub_programs.open
      return sub_programs unless submission

      sub_programs.or(SubProgram.where(id: submission.sub_program_id))
    end

    def sub_program_data(sub_program)
      {
        id: sub_program.id,
        name: sub_program.name.presence || '(unnamed)',
        is_voucher: VacancySubmission.derive_is_voucher(sub_program),
        program_type: sub_program.program_type,
      }
    end
  end
end
