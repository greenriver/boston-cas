###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissions
  # Materializes an approved VacancySubmission's draft_data into real
  # Voucher/Opportunity/Requirement records.
  class Approval
    def initialize(vacancy_submission, user:)
      @vacancy_submission = vacancy_submission
      @user = user
    end

    def call!
      sub_program = resolve_sub_program!

      updated_units = Array(vacancy_submission.units).map do |unit_hash|
        unit = build_unit_for(unit_hash) if sub_program.has_buildings?
        voucher = create_voucher!(sub_program, unit_hash, unit: unit)

        unit_hash = unit_hash.merge('voucher_id' => voucher.id)
        unit ? unit_hash.merge('unit_id' => unit.id) : unit_hash
      end

      vacancy_submission.units = updated_units
      vacancy_submission.save!
    end

    private

    attr_reader :vacancy_submission, :user

    def resolve_sub_program!
      program = Program.find_by(id: vacancy_submission.program_id)
      sub_program = program&.sub_programs&.find_by(id: vacancy_submission.sub_program_id)
      return sub_program if sub_program.present? && !sub_program.closed?

      vacancy_submission.errors.add(:sub_program_id, sub_program ? 'is closed' : 'could not be resolved to a Sub-Program')
      raise ActiveRecord::RecordInvalid.new(vacancy_submission)
    end

    def create_voucher!(sub_program, unit_hash, unit: nil)
      options = {
        sub_program: sub_program,
        creator: user,
        unit: unit,
        available: false,
        date_available: resolved_date(unit_hash),
      }
      # Apply match-route weighting rules just as opportunities_controller and
      # vouchers_controller do: pull the next rule for the route, increment its
      # round-robin counter, and attach copies of its requirements to the voucher.
      weighting_requirements = WeightingRule.requirements_and_increment!(sub_program)
      options[:requirements] = weighting_requirements if weighting_requirements.present?
      voucher = Voucher.create!(options)
      voucher.create_opportunity!(available: false, available_candidate: false)
      attach_requirements!(unit || voucher, unit_hash)
      voucher
    end

    def resolve_building_for(unit_hash)
      building = Building.find_by(id: unit_hash['building_id'])
      return building if building.present?

      vacancy_submission.errors.add(:base, 'Selected building could not be found')
      raise ActiveRecord::RecordInvalid.new(vacancy_submission)
    end

    def build_unit_for(unit_hash)
      building = resolve_building_for(unit_hash)
      unit = Unit.create!(
        building: building,
        name: unit_hash['unit_number'].presence || SecureRandom.hex,
        available: true,
        elevator_accessible: elevator_accessible?(unit_hash),
        notes: unit_hash['notes'],
      )
      attach_accessibility_requirements!(unit, unit_hash)
      attach_bedroom_requirement!(unit, unit_hash)
      attach_age_limit_requirement!(unit, unit_hash)
      attach_housing_attributes!(unit, unit_hash)
      attach_media_links!(unit, unit_hash)
      unit
    end

    def elevator_accessible?(unit_hash)
      Array(unit_hash['accessibility']).any? { |opt| VacancySubmission::ELEVATOR_ACCESSIBILITY_OPTIONS.include?(opt) }
    end

    def attach_accessibility_requirements!(unit, unit_hash)
      # Elevator / ground-floor options map to nil in ACCESSIBILITY_OPTIONS (they set
      # Unit#elevator_accessible in build_unit_for instead), so compact leaves only the
      # accessibility options that become Requirements (e.g. Wheelchair).
      rule_classes = Array(unit_hash['accessibility']).map { |opt| VacancySubmission::ACCESSIBILITY_OPTIONS[opt] }.compact.uniq
      rule_classes.each do |rule_class|
        Requirement.create!(requirer: unit, rule: find_rule!(rule_class), positive: true)
      end
    end

    def attach_bedroom_requirement!(unit, unit_hash)
      mapping = VacancySubmission::BEDROOM_OPTIONS[unit_hash['bedrooms']] || VacancySubmission::LEGACY_BEDROOM_OPTIONS[unit_hash['bedrooms']]
      return if mapping.nil?

      Requirement.create!(
        requirer: unit,
        rule: find_rule!(mapping[:rule_class]),
        positive: true,
        variable: mapping[:variable],
      )
    end

    def attach_age_limit_requirement!(unit, unit_hash)
      rule_class = VacancySubmission::AGE_LIMIT_OPTIONS[unit_hash['age_limit']]
      return if rule_class.nil?

      Requirement.create!(requirer: unit, rule: find_rule!(rule_class), positive: true)
    end

    # Retired definitions and values the draft already holds are attached too.
    # Soft-deleted definitions and values are dropped. Draft validation, run by the save! in
    # call!, also skips soft-deleted definitions but rejects soft-deleted values.
    def attach_housing_attributes!(unit, unit_hash)
      pairs = Array(unit_hash['housing_attributes'])
      definitions = HousingAttributeDefinition.where(id: pairs.map { |p| p['definition_id'] }).index_by(&:id)
      live_value_ids = HousingAttributeDefinitionValue.where(id: pairs.pluck('definition_value_id').compact).pluck(:id)
      pairs.group_by { |p| p['definition_id'].to_i }.each do |definition_id, definition_pairs|
        definition = definitions[definition_id]
        next if definition.nil?

        value_ids = definition_pairs.pluck('definition_value_id').compact_blank.map(&:to_i)
        value_ids &= live_value_ids if definition.list?
        next if definition.list? && value_ids.empty?

        text_value = definition_pairs.first['text_value']
        next if definition.free_text? && text_value.blank?

        HousingAttributes::Apply.new(
          housingable: unit, definition: definition, value_ids: value_ids, text_value: text_value, enforce_active: false,
        ).call!
      end
    end

    def attach_media_links!(unit, unit_hash)
      Array(unit_hash['media_links']).each do |media_link|
        next if media_link['url'].blank?

        HousingMediaLink.create!(housingable: unit, url: media_link['url'], label: media_link['label'].presence || 'Photo')
      end
    end

    def attach_requirements!(requirer, unit_hash)
      Array(unit_hash['requirements']).each do |requirement_attrs|
        next if requirement_attrs['rule_id'].blank?

        Requirement.create!(
          requirer: requirer,
          rule_id: requirement_attrs['rule_id'],
          positive: requirement_attrs['positive'].to_s != 'false',
          variable: requirement_attrs['variable'],
        )
      end
    end

    def resolved_date(unit_hash)
      raw = unit_hash['date_ready']
      return Date.current if raw.blank?

      Date.parse(raw)
    rescue ArgumentError # includes Date::Error
      vacancy_submission.errors.add(:base, "'#{raw}' is not a valid ready date")
      raise ActiveRecord::RecordInvalid.new(vacancy_submission)
    end

    def find_rule!(rule_class)
      rule = Rule.find_by(type: rule_class.name)
      return rule if rule.present?

      vacancy_submission.errors.add(:base, "Required rule '#{rule_class.name}' is not configured")
      raise ActiveRecord::RecordInvalid.new(vacancy_submission)
    end
  end
end
