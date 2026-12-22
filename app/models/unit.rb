###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

class Unit < ApplicationRecord
  acts_as_paranoid
  has_paper_trail

  include Matching::HasOrInheritsRequirements
  include HasOrInheritsServices
  include MatchArchive
  include InheritsRequirementsFromServicesOnly
  include HasRequirements
  include Matching::HasOrInheritsRequirements

  belongs_to :building, inverse_of: :units, optional: false
  has_many :vouchers, inverse_of: :unit
  has_many :opportunities, through: :vouchers
  has_one :active_voucher, -> { where available: true }, class_name: 'Voucher'
  has_one :opportunity, through: :active_voucher
  has_many :housing_attributes, as: :housingable
  has_many :housing_media_links, as: :housingable

  delegate :active_matches, to: :active_voucher
  delegate :program, to: :active_voucher

  validates :name, presence: true

  scope :active, -> do
    where(active: true)
  end

  scope :inactive, -> do
    where(active: false)
  end

  def hmis_managed?
    return true if id_in_data_source

    return false
  end

  def services
    []
  end

  def in_use?
    # Unit is in use if a non-archived voucher contains its unit_id
    # AND (the voucher has never been involved in a match
    #   OR the match is open)
    voucher_never_used = Voucher.where(unit_id: id).where.not(id: Opportunity.select(:voucher_id)).exists?
    voucher_on_open_match = Voucher.not_archived.on_open_match.exists?(unit_id: id)
    voucher_never_used || voucher_on_open_match
  end

  def apply_default_housing_attributes
    transaction do
      building.housing_attributes.with_catalog.group_by(&:definition).each do |definition, rows|
        HousingAttributes::Apply.new(
          housingable: self,
          definition: definition,
          value_ids: rows.map(&:definition_value_id).compact,
          text_value: rows.first.text_value,
          enforce_active: false,
        ).call!
      end
    end
  end

  # Saves the unit and copies the building's attributes in one transaction.
  # Returns false, with errors set, if either step fails; neither is kept.
  def save_with_default_housing_attributes
    transaction do
      save! && apply_default_housing_attributes
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  rescue HousingAttributes::Apply::Invalid => e
    errors.add(:base, e.message)
    false
  end

  def self.text_search(text)
    return none unless text.present?

    building_matches = Building.where(Building.arel_table[:id].eq arel_table[:building_id]).
      text_search(text).
      arel.
      exists

    query = "%#{text}%"
    where(
      arel_table[:name].matches(query)
      .or(building_matches),
    )
  end

  def self.associations_adding_requirements
    [:building]
  end

  def self.associations_adding_services
    [:building]
  end
end
