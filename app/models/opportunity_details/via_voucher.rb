###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module OpportunityDetails
  class ViaVoucher < Base
    delegate :voucher, to: :opportunity
    delegate :sub_program, to: :voucher

    def unit_name
      voucher.unit.try :name
    end

    def unit_attributes
      voucher.unit.try(:housing_attributes)&.with_catalog
    end

    def unit_media_links
      voucher.unit.try :housing_media_links
    end

    def building_name
      voucher.building.try :name
    end

    def building_address
      return [] if voucher.building.nil?

      voucher.building.building_address
    end

    def building_map_link
      return nil if voucher.building.nil?

      voucher.building.map_link
    end

    def building_media_links
      voucher.building.try :housing_media_links
    end

    def program_name
      voucher.sub_program&.program&.name
    end

    def sub_program_name
      voucher.sub_program&.name
    end

    def service_provider_name
      voucher.sub_program&.service_provider&.name
    end

    def subgrantee_name
      voucher.building&.subgrantee&.name
    end

    def funding_source_name
      voucher.sub_program&.program&.funding_source&.name
    end

    def organizations
      organization_names = [funding_source_name] + voucher.sub_program&.organizations
      organization_names.compact.join(', ')
    end

    # build a hash of associated bits to store at match creation
    def opportunity_for_archive
      {
        opportunity: prepare_for_archive,
        voucher: voucher.try(:prepare_for_archive),
        sub_program: voucher.sub_program.try(:prepare_for_archive),
        program: voucher.sub_program.program.try(:prepare_for_archive),
        subgrantee: voucher.sub_program.sub_contractor.try(:prepare_for_archive),
        sub_contractor: voucher.sub_program.service_provider.try(:prepare_for_archive),
        funding_source: voucher.sub_program.program.funding_source.try(:prepare_for_archive),
      }
    end

    def services
      # TODO implement me
      []
    end

    def rules_with_source
      # TODO implement me
      []
    end
  end
end
