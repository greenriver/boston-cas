###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class SubProgramContacts
  # this class represents the modal for editing all of a sub-program's
  # various contact categories together

  # Lots of duplication because of the different associations managed.
  # maybe add some DSl?
  include ActiveModel::Model
  include UpdateableAttributes
  include RelatedDefaultContacts

  attr_accessor :sub_program,
                :shelter_agency_contact_ids,
                :client_contact_ids,
                :dnd_staff_contact_ids,
                :housing_subsidy_admin_contact_ids,
                :ssp_contact_ids,
                :hsp_contact_ids,
                :do_contact_ids

  delegate :to_param, to: :sub_program

  def initialize(**attrs)
    raise 'must provide subprogram' unless attrs[:sub_program]

    super # ActiveModel attribute initializer
    self.shelter_agency_contacts = sub_program.shelter_agency_contacts
    self.client_contacts = sub_program.client_contacts
    self.dnd_staff_contacts = sub_program.dnd_staff_contacts
    self.housing_subsidy_admin_contacts = sub_program.housing_subsidy_admin_contacts
    self.ssp_contacts = sub_program.ssp_contacts
    self.hsp_contacts = sub_program.hsp_contacts
    self.do_contacts = sub_program.do_contacts
  end

  def save
    return unless valid?

    sub_program.class.transaction { save_rows }
    true
  end

  def available_client_contacts base_scope = Contact.active_contacts
    base_scope.where.not(id: client_contact_ids)
  end

  def client_contacts
    Contact.find client_contact_ids
  end

  def client_contacts= contacts
    self.client_contact_ids = contacts.map(&:id)
  end

  def available_contacts_method_for input_name
    SubProgramContact.available_contact_method_for(input_name)
  end

  def selected_contacts_method_for input_name
    SubProgramContact.selected_contact_method_for(input_name)
  end

  private

  # Rows that stay selected are left alone, so edit history records only additions and removals.
  # Removal is by destroy, which records a version.
  def save_rows
    missing = SubProgramContact.contact_types.index_with { |type| public_send("#{type}_contact_ids").map(&:to_i).uniq }
    SubProgramContact.where(sub_program_id: sub_program.id).find_each do |row|
      types = SubProgramContact.contact_types.select { |type| row[type] }
      row.destroy! unless types.one? && missing[types.first].delete(row.contact_id)
    end
    missing.each do |type, ids|
      ids.each { |id| SubProgramContact.create(type => true, :contact_id => id, :sub_program_id => sub_program.id) }
    end
  end
end
