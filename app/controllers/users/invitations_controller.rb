###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class Users::InvitationsController < Devise::InvitationsController
  prepend_before_action :require_can_edit_users!, only: [:new, :create, :confirm]

  # GET /resource/invitation/new
  def new
    @user = User.new
    @user.build_contact
  end

  def confirm
    @user = User.new
    @user.build_contact
    return if creating_admin?

    create
  end

  # POST /resource/invitation
  def create
    if creating_admin?
      unless current_user.valid_password?(confirmation_params[:confirmation_password])
        flash.now[:error] = 'User not updated. Incorrect password'
        @user = User.new
        @user.build_contact
        render :confirm
        return
      end
    end
    user_attrs = invite_params[:contact_attributes].except(:phone)
    user_attrs[:role_ids] = invite_params[:role_ids]
    user_attrs[:email] = user_attrs[:email].downcase
    user_attrs[:agency_id] = invite_params[:agency_id]
    # `invite!` saves role_ids on an existing user before it returns that user's errors.
    User.transaction do
      @user = User.invite!(user_attrs, current_user)
      raise ActiveRecord::Rollback if @user.errors.any?
    end
    if @user.errors.any?
      render_refused_invitation
      return
    end

    link_contact
    set_flash_message :notice, :send_instructions, email: user_attrs['email'] if is_flashing_format? && resource.invitation_sent_at
    redirect_to admin_users_path
  end

  # GET /resource/invitation/accept?invitation_token=abcdef
  def edit
    super
  end

  # PUT /resource/invitation
  def update
    super
  end

  # GET /resource/invitation/remove?invitation_token=abcdef
  def destroy
    super
  end

  protected

  # Uses the user's own contact, else one with this email and no account, else a new one.
  private def link_contact
    User.transaction do
      contact = @user.contact || Contact.unlinked_with_email(@user.email).lock.first || Contact.new
      phone = invite_params[:contact_attributes][:phone].presence || contact.phone
      contact.update!(first_name: @user.first_name, last_name: @user.last_name, phone: phone, user: @user)
      @user.reclaim_email_from_other_users_contacts
    end
  end

  # The form is redrawn for a new record: `invite!` can return an existing account with errors.
  private def render_refused_invitation
    refused = @user
    @user = User.new(invite_params.slice(:agency_id, :role_ids))
    @user.build_contact(invite_params[:contact_attributes])
    @user.errors.merge!(refused.errors)
    render :new
  end

  private def invite_params
    params.require(:user).permit(
      :first_name,
      :last_name,
      :email,
      :agency_id,
      role_ids: [],
      contact_attributes: [:first_name, :last_name, :phone, :email],
    )
  end

  private def confirmation_params
    params.require(:user).permit(
      :confirmation_password,
    )
  end

  private def creating_admin?
    role_ids = invite_params[:role_ids]&.select(&:present?)&.map(&:to_i) || []
    role_ids.each do |id|
      role = Role.find(id)
      if role.administrative?
        @admin_role_name = role.name.humanize
        return true
      end
    end
    return false
  end
end
