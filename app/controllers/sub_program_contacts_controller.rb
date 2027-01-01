###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

class SubProgramContactsController < ApplicationController
  include AjaxModalRails::Controller
  include ProgramPermissions

  before_action :set_program
  before_action :set_program_contacts
  before_action :check_edit_permission!

  def edit
    @match_route = @program.match_route
  end

  def update
    @match_route = @program.match_route
    saved = @program_contacts.update program_contacts_params
    unless request.xhr?
      if saved
        flash[:notice] = "Contacts updated"
        redirect_to edit_program_sub_program_contacts_path(@program, @subprogram)
      else
        raise @program_contacts.errors.full_messages.inspect
        flash[:error] = "Please review the form problems below."
        redirect_to edit_program_sub_program_contacts_path(@program, @subprogram)
      end
    end
  end

  def hsa_can_edit_contacts?
    @subprogram.program.match_route.contacts_editable_by_hsa
  end
  helper_method :hsa_can_edit_contacts?

  private

    def set_program
      @program = program_scope.find params[:program_id].to_i
      @subprogram = sub_program_scope.find params[:sub_program_id].to_i
    end

    def set_program_contacts
      @program_contacts = @subprogram.default_match_contacts
    end

    # A contact type the user can't edit keeps its stored ids; its picker posts none.
    def program_contacts_params
      keys = SubProgramContact.contact_types.index_with { |type| :"#{type}_contact_ids" }
      posted = (params[:program_contacts] || ActionController::Parameters.new).permit(keys.values.index_with { [] })
      keys.to_h do |type, key|
        ids = editable_contact_type?(type) ? Array(posted[key]).map(&:to_i) : @program_contacts.public_send(key)
        [key, ids]
      end
    end

    # Matches the pickers in contact_manager/_contact_field.
    def editable_contact_type?(type)
      can_edit_match_contacts? || (type == :housing_subsidy_admin && hsa_can_edit_contacts?)
    end
end
