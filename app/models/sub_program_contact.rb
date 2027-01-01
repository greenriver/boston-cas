###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class SubProgramContact < ApplicationRecord
  has_paper_trail

  belongs_to :sub_program, inverse_of: :sub_program_contacts
  belongs_to :contact, inverse_of: :sub_program_contacts

  # Development Officer rows, joined to their contacts. Filter on contacts.user_id rather than
  # User#contact: a user can have more than one contact record.
  scope :development_officers, -> { where(do: true).joins(:contact) }

  def self.contact_types
    [
      :shelter_agency,
      :client,
      :dnd_staff,
      :housing_subsidy_admin,
      :ssp,
      :hsp,
      :do,
    ].freeze
  end

  def self.available_contact_methods
    contact_types.map { |t| ["#{t}_contacts".to_sym, "available_#{t}_contacts".to_sym] }.to_h
  end

  def self.available_contact_method_for(contact_type)
    available_contact_methods[contact_type] || contact_type
  end

  def self.selected_contact_methods
    contact_types.map { |t| ["#{t}_contacts".to_sym, "#{t}_contacts".to_sym] }.to_h
  end

  def self.selected_contact_method_for(contact_type)
    selected_contact_methods[contact_type] || contact_type
  end
end
