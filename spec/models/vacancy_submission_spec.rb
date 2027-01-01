###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmission, type: :model do
  let(:program) { create(:program) }
  let(:building) { create(:building) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:tenant_based_sub_program) { create(:sub_program, program: program, program_type: 'Tenant-Based') }
  let(:unit_details) { { 'date_ready' => Date.current.iso8601, 'age_limit' => 'N/A', 'bedrooms' => 'One bedroom' } }

  describe 'validations' do
    def unit_errors(submission)
      submission.errors.where(:units).map do |error|
        error.options.slice(:unit_index, :field, :field_message).merge(full_message: error.full_message)
      end
    end

    it 'is valid with required fields' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [{ **unit_details, 'building_id' => building.id, 'unit_number' => '1A' }],
        },
      )
      expect(vs).to be_valid
    end

    describe 'media link URLs' do
      def submission_with_media_urls(*urls)
        links = urls.map { |url| { 'url' => url, 'label' => 'Photo' } }
        described_class.new(
          status: 'awaiting_approval',
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => sub_program.id,
            'is_voucher' => false,
            'units' => [{ **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'media_links' => links }],
          },
        )
      end

      ['https://example.com/photo.jpg', 'http://example.com/photo.jpg'].each do |url|
        it "accepts #{url}" do
          expect(submission_with_media_urls(url)).to be_valid
        end
      end

      [
        'ftp://example.com/photo.jpg',
        '//example.com/photo.jpg',
        'http:/photo.jpg',
        'http://exa mple.com',
        'https://example.com/photo.jpg?size=a|b',
      ].each do |url|
        it "rejects #{url}" do
          vs = submission_with_media_urls(url)
          expect(vs).not_to be_valid
          expect(unit_errors(vs)).to contain_exactly(
            unit_index: 0, field: 'media_links[0][url]', field_message: 'Must be a valid http or https URL',
            full_message: 'Unit 1 media link 1 must be a valid http or https URL'
          )
        end
      end

      it 'accepts a blank-url link alongside an https link' do
        vs = submission_with_media_urls('', 'https://example.com/photo.jpg')
        expect(vs).to be_valid
      end

      it 'rejects a unit whose second media link is not http or https' do
        vs = submission_with_media_urls('https://example.com/photo.jpg', 'ftp://example.com/photo2.jpg')
        expect(vs).not_to be_valid
        expect(unit_errors(vs)).to contain_exactly(
          unit_index: 0, field: 'media_links[1][url]', field_message: 'Must be a valid http or https URL',
          full_message: 'Unit 1 media link 2 must be a valid http or https URL'
        )
      end
    end

    it 'is invalid with an unknown status' do
      vs = described_class.new(status: 'invalid_status', draft_data: {})
      expect(vs).not_to be_valid
      expect(vs.errors[:status]).to be_present
    end

    it 'is invalid when program_id missing' do
      vs = described_class.new(status: 'awaiting_approval', draft_data: { 'sub_program_id' => sub_program.id })
      expect(vs).not_to be_valid
      expect(vs.errors[:program_id]).to include('can\'t be blank')
    end

    it 'is invalid when sub_program_id missing' do
      vs = described_class.new(status: 'awaiting_approval', draft_data: { 'program_id' => program.id })
      expect(vs).not_to be_valid
      expect(vs.errors[:sub_program_id]).to include('can\'t be blank')
    end

    it 'is invalid when units is empty for a physical unit submission' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(full_message: 'Add at least one unit')
    end

    it 'is invalid when a physical unit is missing a building' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [{ **unit_details, 'building_id' => '', 'unit_number' => '1A' }],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        unit_index: 0, field: 'building_id', field_message: 'Select a building', full_message: 'Unit 1 needs a building',
      )
    end

    it 'is invalid when a physical unit is missing a unit number' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [{ **unit_details, 'building_id' => building.id, 'unit_number' => '' }],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        unit_index: 0, field: 'unit_number', field_message: 'Enter a unit number', full_message: 'Unit 1 needs a unit number',
      )
    end

    [
      ['date_ready', 'Enter the date the unit will be ready', 'Unit 1 needs a ready date'],
      ['age_limit', 'Select an age limit', 'Unit 1 needs an age limit'],
      ['bedrooms', 'Select the number of bedrooms', 'Unit 1 needs a number of bedrooms'],
    ].each do |field, field_message, full_message|
      it "is invalid when a physical unit with a unit number is missing #{field}" do
        vs = described_class.new(
          status: 'awaiting_approval',
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => sub_program.id,
            'is_voucher' => false,
            'units' => [{ **unit_details, 'building_id' => building.id, 'unit_number' => '1A', field => '' }],
          },
        )
        expect(vs).not_to be_valid
        expect(unit_errors(vs)).to contain_exactly(
          unit_index: 0, field: field, field_message: field_message, full_message: full_message,
        )
      end
    end

    describe 'age limit values' do
      def submission_with_age(age_limit, status: 'awaiting_approval')
        described_class.new(
          status: status,
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => sub_program.id,
            'is_voucher' => false,
            'units' => [{ **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'age_limit' => age_limit }],
          },
        )
      end

      ['62+ ', '99+'].each do |age_limit|
        it "rejects #{age_limit.inspect} on a submitted vacancy" do
          vs = submission_with_age(age_limit)

          expect(vs).not_to be_valid
          expect(unit_errors(vs)).to contain_exactly(
            unit_index: 0, field: 'age_limit', field_message: 'Select an age limit', full_message: 'Unit 1 needs an age limit',
          )
        end
      end

      it 'saves a draft holding an unknown age limit' do
        vs = submission_with_age('99+', status: 'draft')

        expect(vs.save).to be(true)
        expect(vs.reload.units.first['age_limit']).to eq('99+')
      end
    end

    describe 'bedroom and accessibility values' do
      def submission_with_unit(status: 'awaiting_approval', **attributes)
        unit = { **unit_details, 'building_id' => building.id, 'unit_number' => '1A' }
        described_class.new(
          status: status,
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => sub_program.id,
            'is_voucher' => false,
            'units' => [unit, { **unit, 'unit_number' => '1B', **attributes.stringify_keys }],
          },
        )
      end

      it 'rejects a bedroom value that is not one of the options' do
        vs = submission_with_unit(bedrooms: 'Two bedrooms ')

        expect(vs).not_to be_valid
        expect(unit_errors(vs)).to contain_exactly(
          unit_index: 1, field: 'bedrooms', field_message: 'Select the number of bedrooms', full_message: 'Unit 2 needs a number of bedrooms',
        )
      end

      it 'accepts the legacy bedroom label' do
        expect(submission_with_unit(bedrooms: 'Three or more bedrooms')).to be_valid
      end

      it 'rejects an accessibility value that is not one of the options' do
        vs = submission_with_unit(accessibility: ['Ground floor unit', 'Wheelchair accessible unit '])

        expect(vs).not_to be_valid
        expect(unit_errors(vs)).to contain_exactly(
          unit_index: 1, field: 'accessibility', field_message: 'Select accessibility from the listed options', full_message: 'Unit 2 has an unknown accessibility option',
        )
      end

      it 'accepts a blank accessibility value' do
        expect(submission_with_unit(accessibility: [''])).to be_valid
      end

      it 'saves a draft holding unknown bedroom and accessibility values' do
        vs = submission_with_unit(status: 'draft', bedrooms: 'Two bedrooms ', accessibility: ['Wheelchair accessible unit '])

        expect(vs.save).to be(true)
        expect(vs.reload.units.last.slice('bedrooms', 'accessibility')).to eq('bedrooms' => 'Two bedrooms ', 'accessibility' => ['Wheelchair accessible unit '])
      end
    end

    context 'when a unit has more than four bedrooms' do
      let(:submission) do
        described_class.new(
          status: 'awaiting_approval',
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => sub_program.id,
            'is_voucher' => false,
            'units' => [
              { **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'bedrooms' => 'Four bedrooms' },
              { **unit_details, 'building_id' => building.id, 'unit_number' => '1B', 'bedrooms' => 'Other/More than four', 'notes' => notes },
            ],
          },
        )
      end

      context 'with a blank unit note' do
        let(:notes) { ' ' }

        it 'requires a note on that unit only' do
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(
            unit_index: 1, field: 'notes', field_message: 'Enter the number of bedrooms', full_message: 'Unit 2 needs a note with the number of bedrooms',
          )
        end
      end

      context 'with a unit note' do
        let(:notes) { 'Six bedrooms' }

        it 'is valid' do
          expect(submission).to be_valid
        end
      end
    end

    it 'is invalid when one of multiple physical units is missing its building or unit number' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [
            { **unit_details, 'building_id' => building.id, 'unit_number' => '1A' },
            { **unit_details, 'building_id' => '', 'unit_number' => '' },
          ],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        { unit_index: 1, field: 'building_id', field_message: 'Select a building', full_message: 'Unit 2 needs a building' },
        { unit_index: 1, field: 'unit_number', field_message: 'Enter a unit number', full_message: 'Unit 2 needs a unit number' },
      )
    end

    it 'is invalid when a requirement uses a variable-requiring rule but the variable is blank' do
      variable_rule = create(:bedroom_exact)
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [
            {
              **unit_details,
              'building_id' => building.id, 'unit_number' => '1A',
              'requirements' => [
                { 'rule_id' => create(:homeless).id.to_s, 'positive' => 'true', 'variable' => '' },
                { 'rule_id' => variable_rule.id.to_s, 'positive' => 'true', 'variable' => '' },
              ]
            },
          ],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        unit_index: 0, field: 'requirements_attributes[1][variable]', field_message: 'Bedroom exact requires a value',
        full_message: 'Unit 1 requirement Bedroom exact requires a value'
      )
    end

    it 'reports errors on the second of two units under that unit index' do
      variable_rule = create(:bedroom_exact)
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [
            { **unit_details, 'building_id' => building.id, 'unit_number' => '1A' },
            {
              **unit_details,
              'building_id' => building.id, 'unit_number' => '2A',
              'media_links' => [{ 'url' => 'ftp://example.com/photo.jpg', 'label' => 'Photo' }],
              'requirements' => [{ 'rule_id' => variable_rule.id.to_s, 'positive' => 'true', 'variable' => '' }]
            },
          ],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        { unit_index: 1, field: 'media_links[0][url]', field_message: 'Must be a valid http or https URL',
          full_message: 'Unit 2 media link 1 must be a valid http or https URL' },
        { unit_index: 1, field: 'requirements_attributes[0][variable]', field_message: 'Bedroom exact requires a value',
          full_message: 'Unit 2 requirement Bedroom exact requires a value' },
      )
    end

    it 'is valid when a variable-requiring rule has its variable set' do
      variable_rule = create(:bedroom_exact)
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [
            {
              **unit_details,
              'building_id' => building.id, 'unit_number' => '1A',
              'requirements' => [
                { 'rule_id' => variable_rule.id.to_s, 'positive' => 'true', 'variable' => '2' },
              ]
            },
          ],
        },
      )
      expect(vs).to be_valid
    end

    it 'ignores a blank variable for a rule that does not require one' do
      non_variable_rule = create(:homeless)
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => sub_program.id,
          'is_voucher' => false,
          'units' => [
            {
              **unit_details,
              'building_id' => building.id, 'unit_number' => '1A',
              'requirements' => [
                { 'rule_id' => non_variable_rule.id.to_s, 'positive' => 'true', 'variable' => '' },
              ]
            },
          ],
        },
      )
      expect(vs).to be_valid
    end

    it 'is invalid when a voucher requirement uses a variable-requiring rule with a blank variable' do
      variable_rule = create(:bedroom_exact)
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => tenant_based_sub_program.id,
          'is_voucher' => true,
          'units' => [
            {
              'name' => 'Voucher #1',
              'requirements' => [
                { 'rule_id' => variable_rule.id.to_s, 'positive' => 'true', 'variable' => '' },
              ],
            },
          ],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        unit_index: 0, field: 'requirements_attributes[0][variable]', field_message: 'Bedroom exact requires a value',
        full_message: 'Voucher 1 requirement Bedroom exact requires a value'
      )
    end

    it 'is valid with a named voucher' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => tenant_based_sub_program.id,
          'is_voucher' => true,
          'units' => [{ 'name' => 'Section 8 #1234' }],
        },
      )
      expect(vs).to be_valid
    end

    it 'is invalid when a voucher submission has no vouchers' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => tenant_based_sub_program.id,
          'is_voucher' => true,
          'units' => [],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(full_message: 'Add at least one voucher')
    end

    it 'is invalid when a voucher unit has a blank name' do
      vs = described_class.new(
        status: 'awaiting_approval',
        draft_data: {
          'program_id' => program.id,
          'sub_program_id' => tenant_based_sub_program.id,
          'is_voucher' => true,
          'units' => [{ 'name' => '' }],
        },
      )
      expect(vs).not_to be_valid
      expect(unit_errors(vs)).to contain_exactly(
        unit_index: 0, field: 'name', field_message: 'Enter a name', full_message: 'Voucher 1 needs a name',
      )
    end

    describe 'housing attributes on voucher submissions' do
      let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
      let(:pairs) { [{ 'definition_id' => laundry.id, 'definition_value_id' => nil }] }

      def submission_with(is_voucher:)
        described_class.new(
          status: 'awaiting_approval',
          draft_data: {
            'program_id' => program.id,
            'sub_program_id' => (is_voucher ? tenant_based_sub_program : sub_program).id,
            'is_voucher' => is_voucher,
            'units' => [{ **unit_details, 'name' => 'V-1', 'building_id' => building.id, 'unit_number' => '1A', 'housing_attributes' => pairs }],
          },
        )
      end

      it 'drops the housing_attributes key from a voucher unit on validation' do
        vs = submission_with(is_voucher: true)

        vs.valid?

        expect(vs.units.first).not_to have_key('housing_attributes')
      end

      it 'keeps the pairs on a non-voucher unit' do
        vs = submission_with(is_voucher: false)

        vs.valid?

        expect(vs.units.first['housing_attributes']).to eq(pairs)
      end
    end

    describe 'unit housing attributes' do
      let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
      let(:voucher_only) { create(:housing_attribute_definition, name: 'Voucher Only') }
      let(:utilities) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Utilities') }
      let(:submission) { create(:vacancy_submission, the_program: program, the_sub_program: sub_program) }

      let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent') }

      before { create(:housing_attribute_applicability, definition: voucher_only, field: 'program_type', value: 'Tenant-Based') }

      def text_error_for(definition, message)
        { unit_index: 0, field: "housing_attribute_texts[#{definition.id}]", field_message: message, full_message: "Unit 1 #{message}" }
      end

      def set_pairs(record, pairs, sub_program_id: record.sub_program_id)
        record.draft_data = record.draft_data.merge(
          'sub_program_id' => sub_program_id,
          'units' => [record.units.first.merge('uid' => 'u1', 'housing_attributes' => pairs)],
        )
      end

      def error_for(message)
        { unit_index: 0, field: nil, field_message: message, full_message: "Unit 1 #{message}" }
      end

      it 'rejects a newly added attribute that does not apply to the sub-program' do
        set_pairs(submission, [{ 'definition_id' => voucher_only.id }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Voucher Only does not apply to this sub-program'))
      end

      it 'rejects a newly added attribute with nothing chosen under Applicability' do
        unchosen = create(:housing_attribute_definition, name: 'Unchosen')
        set_pairs(submission, [{ 'definition_id' => unchosen.id }])

        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Unchosen does not apply to this sub-program'))
      end

      it 'rejects two values of a single-value list, and accepts them once it allows multiple' do
        set_pairs(submission, utilities.definition_values.map { |value| { 'definition_id' => utilities.id, 'definition_value_id' => value.id } })

        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Utilities takes only one value'))

        utilities.update!(allow_multiple: true)
        expect(submission).to be_valid
      end

      it 'accepts an applicable attribute' do
        set_pairs(submission, [{ 'definition_id' => laundry.id }])
        expect(submission).to be_valid
      end

      it 'rejects a newly added retired attribute' do
        laundry.update!(active: false)
        set_pairs(submission, [{ 'definition_id' => laundry.id }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Laundry is retired'))
      end

      it 'rejects a newly added retired value' do
        utilities.definition_values.first.update!(active: false)
        set_pairs(submission, [{ 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.first.id }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Utilities: One is retired'))
      end

      it 'rejects a value that belongs to another definition' do
        set_pairs(submission, [{ 'definition_id' => laundry.id, 'definition_value_id' => utilities.definition_values.first.id }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('value does not belong to Laundry'))
      end

      it 'rejects a definition with values and no value' do
        set_pairs(submission, [{ 'definition_id' => utilities.id }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(error_for('Utilities needs a value'))
      end

      it 'rejects a free-text attribute with no text' do
        set_pairs(submission, [{ 'definition_id' => rent.id, 'definition_value_id' => nil }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(text_error_for(rent, 'Rent needs text'))
      end

      it 'rejects text over 255 characters and accepts exactly 255' do
        set_pairs(submission, [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => 'a' * 256 }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(text_error_for(rent, 'Rent text is too long (maximum is 255 characters)'))

        set_pairs(submission, [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => 'a' * 255 }])
        expect(submission).to be_valid
      end

      it 'rejects text on a value-less attribute' do
        set_pairs(submission, [{ 'definition_id' => laundry.id, 'definition_value_id' => nil, 'text_value' => 'x' }])
        expect(submission).not_to be_valid
        expect(unit_errors(submission)).to contain_exactly(text_error_for(laundry, 'Laundry does not take text'))
      end

      context 'when the draft already holds the attribute' do
        before do
          set_pairs(submission, [{ 'definition_id' => laundry.id }, { 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.first.id }])
          submission.save!
        end

        it 'accepts changed text on a held free-text attribute after it is retired' do
          set_pairs(submission, [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }])
          submission.save!
          rent.update!(active: false)

          set_pairs(submission, [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,300' }])
          expect(submission).to be_valid
        end

        it 'accepts it after the definition is retired' do
          laundry.update!(active: false)
          set_pairs(submission, submission.units.first['housing_attributes'])
          expect(submission).to be_valid
        end

        it 'accepts it after an admin restricts it' do
          laundry.sync_applicabilities!('program_type' => ['Tenant-Based'])
          set_pairs(submission, submission.units.first['housing_attributes'])
          expect(submission).to be_valid
        end

        it 'rejects a held restricted attribute after the sub-program changes' do
          laundry.sync_applicabilities!('program_type' => ['Tenant-Based'])
          other = create(:sub_program, program: program, program_type: 'Project-Based', building: building)
          set_pairs(submission, [{ 'definition_id' => laundry.id }], sub_program_id: other.id)
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(error_for('Laundry does not apply to this sub-program'))
        end

        it 'does not treat the attribute as held on a different unit uid' do
          laundry.update!(active: false)
          submission.draft_data = submission.draft_data.merge('units' => [submission.units.first.merge('uid' => 'other')])
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(error_for('Laundry is retired'))
        end

        it 'exempts only the first of two posted units that share the held uid' do
          laundry.update!(active: false)
          held_unit = submission.units.first
          submission.draft_data = submission.draft_data.merge('units' => [held_unit, held_unit.merge('unit_number' => '2B')])
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(error_for('Laundry is retired').merge(unit_index: 1, full_message: 'Unit 2 Laundry is retired'))
        end

        it 'does not treat a different value of a held definition as held' do
          utilities.definition_values.second.update!(active: false)
          set_pairs(submission, [{ 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.second.id }])
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(error_for('Utilities: Two is retired'))
        end

        it 'still rejects a value that does not belong to a held definition' do
          set_pairs(submission, [{ 'definition_id' => laundry.id, 'definition_value_id' => utilities.definition_values.first.id }])
          expect(submission).not_to be_valid
          expect(unit_errors(submission)).to contain_exactly(error_for('value does not belong to Laundry'))
        end
      end
    end
  end

  describe '.age_limit_rules' do
    [nil, '', '99+'].each do |age_limit|
      it "returns no rules for #{age_limit.inspect}" do
        expect(described_class.age_limit_rules(age_limit)).to eq([])
      end
    end
  end

  describe '.normalize_housing_attributes with text' do
    let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent') }

    it 'builds a single-line text pair and drops blank text' do
      blank = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Deposit')
      pairs = described_class.normalize_housing_attributes(definition_ids: [], value_ids: [], texts: { rent.id.to_s => " $1,200\nper   month \n", blank.id.to_s => '   ' })

      expect(pairs).to eq([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200 per month' }])
    end

    it 'collapses line breaks in forwarded text' do
      pairs = described_class.existing_housing_attribute_pairs([{ 'definition_id' => rent.id.to_s, 'definition_value_id' => '', 'text_value' => "$1,200\r\nper month" }])

      expect(pairs).to eq([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200 per month' }])
    end

    it 'keeps forwarded text and only the first text pair per attribute' do
      pairs = described_class.existing_housing_attribute_pairs(
        [
          { 'definition_id' => rent.id.to_s, 'definition_value_id' => '', 'text_value' => '$1,200' },
          { 'definition_id' => rent.id.to_s, 'definition_value_id' => '', 'text_value' => '$9' },
        ],
      )

      expect(pairs).to eq([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }])
    end

    it 'drops a bare pair for an attribute that also has a text pair' do
      pairs = described_class.existing_housing_attribute_pairs(
        [
          { 'definition_id' => rent.id.to_s, 'definition_value_id' => '' },
          { 'definition_id' => rent.id.to_s, 'definition_value_id' => '', 'text_value' => '$1,200' },
        ],
      )

      expect(pairs).to eq([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }])
    end

    it 'drops non-string text and non-integer keys' do
      deposit = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Deposit')
      pairs = described_class.normalize_housing_attributes(definition_ids: [], value_ids: [], texts: { rent.id.to_s => ['x'], deposit.id.to_s => { 'a' => 'b' }, "#{rent.id}abc" => 'y' })

      expect(pairs).to eq([])
    end

    it 'drops a forwarded pair whose text is a hash' do
      pairs = described_class.existing_housing_attribute_pairs([{ 'definition_id' => rent.id.to_s, 'definition_value_id' => '', 'text_value' => { 'a' => 'b' } }])

      expect(pairs).to eq([])
    end
  end

  describe '.derive_is_voucher' do
    it 'returns true for Tenant-Based sub-programs' do
      expect(described_class.derive_is_voucher(tenant_based_sub_program)).to be true
    end

    it 'returns false for Project-Based sub-programs' do
      expect(described_class.derive_is_voucher(sub_program)).to be false
    end

    # Approval creates units only for sub-program types with buildings, so every other type
    # must collect vouchers.
    it 'collects vouchers for exactly the sub-program types without buildings' do
      expected = {
        'Project-Based' => false,
        'Tenant-Based' => true,
        'Sponsor-Based' => true,
        'Sponsor-Based-With-Site' => false,
        'Set-Aside' => false,
        'Navigation' => true,
      }
      derived = SubProgram.types.to_h { |type| [type[:value], described_class.derive_is_voucher(SubProgram.new(program_type: type[:value]))] }

      expect(derived).to eq(expected)
    end

    it 'returns false without a sub-program' do
      expect(described_class.derive_is_voucher(nil)).to be false
    end
  end

  describe '.derive_route' do
    it 'returns a non-blank string for any program with a match_route' do
      expect(described_class.derive_route(sub_program)).to be_present
    end
  end

  describe 'building applicability and required housing attributes' do
    let!(:other_route) { create(:route_four) }
    let(:building_one) { create(:building) }
    let(:building_two) { create(:building) }
    let(:sp) { create(:sub_program, program: program, program_type: 'Project-Based', building: building_one) }
    let(:submission) { create(:vacancy_submission, the_program: program, the_sub_program: sp) }
    let(:subsidy) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Rental Subsidy Type') }
    let(:subsidy_none) { subsidy.definition_values.find_by!(value: 'One') }
    let(:subsidy_voucher) { subsidy.definition_values.find_by!(value: 'Two') }
    let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rental Amount') }
    let(:rent_field) { "housing_attribute_texts[#{rent.id}]" }

    def set_unit(record, pairs: [], building_id: building_one.id)
      record.draft_data = record.draft_data.merge(
        'units' => [record.units.first.merge('uid' => 'u1', 'building_id' => building_id, 'housing_attributes' => pairs)],
      )
    end

    def messages(record)
      record.errors.where(:units).map(&:full_message)
    end

    def unit_error_options(record)
      record.errors.where(:units).map { |error| error.options.slice(:unit_index, :field, :field_message) }
    end

    def restrict_to(definition, field, value)
      definition.sync_applicabilities!(field => [value.to_s])
    end

    def rule_for(definition, **attributes)
      create(:housing_attribute_required_rule, definition: definition, **attributes)
    end

    def rent_trigger_rule
      rule_for(rent, trigger_definition: subsidy, trigger_value: subsidy_none)
    end

    describe 'building applicability' do
      let(:parking) { create(:housing_attribute_definition, :applies_everywhere, name: 'Parking') }

      before { restrict_to(parking, 'building_id', building_one.id) }

      it 'rejects an attribute that does not apply to the unit building' do
        set_unit(submission, pairs: [{ 'definition_id' => parking.id }], building_id: building_two.id)

        expect(submission).not_to be_valid
        expect(messages(submission)).to contain_exactly('Unit 1 Parking does not apply to this building')
      end

      it 'keeps the sub-program message for a route mismatch' do
        restrict_to(parking, 'match_route_id', other_route.id)
        set_unit(submission, pairs: [{ 'definition_id' => parking.id }], building_id: building_one.id)

        expect(submission).not_to be_valid
        expect(messages(submission)).to contain_exactly('Unit 1 Parking does not apply to this sub-program')
      end

      it 'accepts the attribute on its building' do
        set_unit(submission, pairs: [{ 'definition_id' => parking.id }], building_id: building_one.id)

        expect(submission).to be_valid
      end

      it 'keeps a held attribute after its building rule changes' do
        parking.sync_applicabilities!('building_id' => [])
        set_unit(submission, pairs: [{ 'definition_id' => parking.id }], building_id: building_two.id)
        submission.save!
        restrict_to(parking, 'building_id', building_one.id)

        submission.reload
        submission.draft_data = submission.draft_data.merge('units' => [submission.units.first.merge('notes' => 'edited')])
        expect(submission).to be_valid
      end
    end

    describe 'building id format' do
      it 'rejects a building id that is not a plain integer' do
        ['5abc', ' 5', '05'].each do |bad|
          set_unit(submission, building_id: bad)
          submission.valid?
          expect(messages(submission)).to include('Unit 1 needs a building'), "expected #{bad.inspect} to be rejected"
        end
      end

      it 'accepts a plain integer building id' do
        set_unit(submission, building_id: '5')
        submission.valid?

        expect(messages(submission)).not_to include('Unit 1 needs a building')
      end
    end

    describe 'required attributes' do
      before { rent_trigger_rule }

      def enforce(record)
        record.enforce_required_housing_attributes = true
        record
      end

      it 'requires the attribute when the trigger value is chosen' do
        set_unit(submission, pairs: [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id }])

        expect(enforce(submission)).not_to be_valid
        expect(unit_error_options(submission)).to contain_exactly(
          { unit_index: 0, field: rent_field, field_message: 'Rental Amount is required' },
        )
        expect(messages(submission)).to contain_exactly('Unit 1 Rental Amount is required')
      end

      it 'accepts the attribute with text when the trigger value is chosen' do
        set_unit(submission, pairs: [
                   { 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id },
                   { 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$900' },
                 ])

        expect(enforce(submission)).to be_valid
      end

      it 'does not require the attribute for another trigger value' do
        set_unit(submission, pairs: [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_voucher.id }])

        expect(enforce(submission)).to be_valid
      end

      it 'does not require attributes when not enforced' do
        set_unit(submission, pairs: [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id }])

        expect(submission).to be_valid
      end

      it 'requires a list attribute with a list-style error and no input field' do
        parking = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Parking Type')
        rule_for(parking, match_route_ids: [program.match_route_id.to_s])
        set_unit(submission, pairs: [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }])

        expect(enforce(submission)).not_to be_valid
        expect(unit_error_options(submission)).to contain_exactly(
          { unit_index: 0, field: nil, field_message: 'Parking Type is required' },
        )
      end

      it 'accepts a required list attribute once an active value is chosen' do
        parking = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Parking Type')
        rule_for(parking, match_route_ids: [program.match_route_id.to_s])
        set_unit(submission, pairs: [
                   { 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' },
                   { 'definition_id' => parking.id, 'definition_value_id' => parking.definition_values.first.id },
                 ])

        expect(enforce(submission)).to be_valid
      end

      it 'does not take text in another attribute for the required one' do
        notes = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Notes')
        set_unit(submission, pairs: [
                   { 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id },
                   { 'definition_id' => notes.id, 'definition_value_id' => nil, 'text_value' => 'something' },
                 ])

        expect(enforce(submission)).not_to be_valid
        expect(messages(submission)).to contain_exactly('Unit 1 Rental Amount is required')
      end

      it 'does not take whitespace-only text for a required free-text attribute' do
        set_unit(submission, pairs: [
                   { 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id },
                   { 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '   ' },
                 ])

        expect(enforce(submission)).not_to be_valid
        expect(messages(submission)).to include('Unit 1 Rental Amount is required')
      end

      context 'with a rule limited to a building' do
        let(:building_rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Building Rent') }

        before { rule_for(building_rent, building_ids: [building_one.id.to_s]) }

        it 'requires the attribute on a unit in that building' do
          set_unit(submission, building_id: building_one.id)

          expect(enforce(submission)).not_to be_valid
          expect(messages(submission)).to contain_exactly('Unit 1 Building Rent is required')
        end

        it 'does not require the attribute on a unit in another building' do
          set_unit(submission, building_id: building_two.id)

          expect(enforce(submission)).to be_valid
        end
      end

      context 'with a rule that only names a route' do
        let(:route_only) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Route Only') }

        it 'requires the attribute on that route for a unit with no pairs' do
          rule_for(route_only, match_route_ids: [program.match_route_id.to_s])
          set_unit(submission)

          expect(enforce(submission)).not_to be_valid
          expect(messages(submission)).to contain_exactly('Unit 1 Route Only is required')
        end

        it 'does not require the attribute on another route' do
          rule_for(route_only, match_route_ids: [other_route.id.to_s])
          set_unit(submission)

          expect(enforce(submission)).to be_valid
        end
      end

      it 'does not require an attribute restricted to another building' do
        rent.applicabilities.create!(field: 'building_id', value: building_one.id.to_s)
        set_unit(submission, pairs: [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id }], building_id: building_two.id)

        expect(enforce(submission)).to be_valid
      end

      it 'does not require a retired attribute' do
        rent.update!(active: false)
        set_unit(submission, pairs: [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id }])

        expect(enforce(submission)).to be_valid
      end

      it 'does not require a list whose values are all retired' do
        retired_list = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Retired List')
        retired_list.definition_values.update_all(active: false)
        rule_for(retired_list, match_route_ids: [program.match_route_id.to_s])
        set_unit(submission, pairs: [{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1' }])

        expect(enforce(submission)).to be_valid
      end

      it 'does not require attributes on a voucher submission' do
        rule_for(create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Voucher Rule'), match_route_ids: [program.match_route_id.to_s])
        voucher = create(:vacancy_submission, :voucher, the_program: program)

        expect(enforce(voucher)).to be_valid
      end

      it 'loads required-rule definitions once for all units' do
        def definition_selects(record)
          count = 0
          counter = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM "housing_attribute_definitions"/) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { record.valid? }
          count
        end

        unit = submission.units.first.merge('building_id' => building_one.id, 'housing_attributes' => [])
        single = create(:vacancy_submission, the_program: program, the_sub_program: sp)
        single.units = [unit]
        triple = create(:vacancy_submission, the_program: program, the_sub_program: sp)
        triple.units = [unit.merge('uid' => 'a'), unit.merge('uid' => 'b'), unit.merge('uid' => 'c')]

        expect(definition_selects(enforce(triple))).to eq(definition_selects(enforce(single)))
      end

      it "loads the units' held definitions and values once for all units" do
        def catalog_selects(record)
          count = 0
          counter = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM "housing_attribute_definition(s|_values)"/) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { record.valid? }
          count
        end

        pairs = [{ 'definition_id' => subsidy.id, 'definition_value_id' => subsidy_none.id }]
        unit = submission.units.first.merge('building_id' => building_one.id, 'housing_attributes' => pairs)
        single = create(:vacancy_submission, the_program: program, the_sub_program: sp)
        single.units = [unit]
        triple = create(:vacancy_submission, the_program: program, the_sub_program: sp)
        triple.units = [unit.merge('uid' => 'a'), unit.merge('uid' => 'b'), unit.merge('uid' => 'c')]

        expect(catalog_selects(enforce(triple))).to eq(catalog_selects(enforce(single)))
      end
    end
  end

  describe '.applicability_context' do
    it 'uses the route of the sub-program program and its type' do
      expect(described_class.applicability_context(sub_program)).to eq(
        'match_route_id' => program.match_route_id.to_s, 'program_type' => 'Project-Based', 'building_id' => nil,
      )
    end

    it 'adds the building id as a string' do
      expect(described_class.applicability_context(sub_program, building_id: 5)).to include('building_id' => '5')
    end

    it 'is all nil without a sub-program' do
      expect(described_class.applicability_context(nil)).to eq('match_route_id' => nil, 'program_type' => nil, 'building_id' => nil)
    end
  end

  describe '.normalize_housing_attributes' do
    let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
    let(:utilities) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Utilities') }
    let(:parking) { create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Parking') }

    it 'builds pairs, resolving each value id to its own definition' do
      one, two = utilities.definition_values.order(:sort_order)
      pairs = described_class.normalize_housing_attributes(
        definition_ids: [laundry.id.to_s, ''],
        value_ids: [one.id.to_s, two.id.to_s, parking.definition_values.first.id.to_s],
      )
      expect(pairs).to contain_exactly(
        { 'definition_id' => laundry.id, 'definition_value_id' => nil },
        { 'definition_id' => utilities.id, 'definition_value_id' => one.id },
        { 'definition_id' => utilities.id, 'definition_value_id' => two.id },
        { 'definition_id' => parking.id, 'definition_value_id' => parking.definition_values.first.id },
      )
    end

    it 'removes duplicate pairs' do
      pairs = described_class.normalize_housing_attributes(definition_ids: [laundry.id, laundry.id], value_ids: [])
      expect(pairs).to eq([{ 'definition_id' => laundry.id, 'definition_value_id' => nil }])
    end

    it 'drops ids that no longer exist, including those of deleted records' do
      gone = create(:housing_attribute_definition, :applies_everywhere, :with_values, name: 'Gone')
      gone_value_id = gone.definition_values.first.id
      deleted_value = utilities.definition_values.second
      deleted_value.destroy!
      gone.destroy!
      pairs = described_class.normalize_housing_attributes(
        definition_ids: [gone.id, laundry.id, 0],
        value_ids: [gone_value_id, deleted_value.id, utilities.definition_values.first.id],
      )
      expect(pairs).to contain_exactly(
        { 'definition_id' => laundry.id, 'definition_value_id' => nil },
        { 'definition_id' => utilities.id, 'definition_value_id' => utilities.definition_values.first.id },
      )
    end
  end

  describe '#held_housing_pairs_by_uid' do
    let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
    let(:pair) { { 'definition_id' => laundry.id, 'definition_value_id' => nil } }
    let(:submission) do
      create(:vacancy_submission, the_program: program, the_sub_program: sub_program).tap do |vs|
        vs.units = [vs.units.first.merge('uid' => 'u1', 'housing_attributes' => [pair]), vs.units.first.merge('housing_attributes' => [pair])]
        vs.save!
      end
    end

    it 'maps stored unit uids to their pairs, using position uids for legacy units' do
      expect(submission.held_housing_pairs_by_uid(sub_program.id)).to eq('u1' => [pair], 'position-1' => [pair])
    end

    it 'is empty for a different sub-program' do
      expect(submission.held_housing_pairs_by_uid(tenant_based_sub_program.id)).to eq({})
    end

    it 'is empty for a new submission' do
      expect(described_class.new.held_housing_pairs_by_uid(sub_program.id)).to eq({})
    end
  end

  describe 'JSONB accessors' do
    describe '#program_id' do
      it 'casts a string value to integer' do
        vs = described_class.new(draft_data: { 'program_id' => '42' })
        expect(vs.program_id).to eq(42)
      end

      it 'returns nil when not set' do
        vs = described_class.new(draft_data: {})
        expect(vs.program_id).to be_nil
      end
    end

    describe '#sub_program_id' do
      it 'casts a string value to integer' do
        vs = described_class.new(draft_data: { 'sub_program_id' => '7' })
        expect(vs.sub_program_id).to eq(7)
      end

      it 'returns nil when not set' do
        vs = described_class.new(draft_data: {})
        expect(vs.sub_program_id).to be_nil
      end
    end

    describe '#voucher?' do
      it 'returns true when is_voucher is true' do
        vs = described_class.new(draft_data: { 'is_voucher' => true })
        expect(vs.voucher?).to be true
      end

      it 'returns false when is_voucher is false' do
        vs = described_class.new(draft_data: { 'is_voucher' => false })
        expect(vs.voucher?).to be false
      end
    end
  end

  describe '#site_display' do
    it 'returns the building name, unit number, and full address for each physical unit' do
      elm = create(:building, name: 'Elm Apartments', address: '123 Main St', city: 'Boston', state: 'MA', zip_code: '02101')
      oak = create(:building, name: 'Oak House', address: '456 Oak Ave', city: 'Cambridge', state: 'MA', zip_code: '02139')
      vs = described_class.new(draft_data: {
                                 'is_voucher' => false,
                                 'units' => [
                                   { 'building_id' => elm.id, 'unit_number' => '1A' },
                                   { 'building_id' => oak.id, 'unit_number' => '2B' },
                                 ],
                               })
      expect(vs.site_display).to eq(
        [
          'Elm Apartments, Unit 1A, 123 Main St, Boston, MA 02101',
          'Oak House, Unit 2B, 456 Oak Ave, Cambridge, MA 02139',
        ],
      )
    end

    it 'falls back to a placeholder when the building can no longer be found' do
      vs = described_class.new(draft_data: {
                                 'is_voucher' => false,
                                 'units' => [{ 'building_id' => 0, 'unit_number' => '1A' }],
                               })
      expect(vs.site_display).to eq(['—'])
    end

    it 'returns an empty array for vouchers' do
      vs = described_class.new(draft_data: { 'is_voucher' => true, 'units' => [{ 'name' => 'V-1' }] })
      expect(vs.site_display).to eq(['N/A'])
    end
  end

  describe '#required_document_names' do
    it 'stores and retrieves an array of document name strings' do
      vs = described_class.new(
        draft_data: { 'required_document_names' => ['Photo ID', 'Lease Agreement'] },
      )
      expect(vs.required_document_names).to eq(['Photo ID', 'Lease Agreement'])
    end

    it 'returns nil when not set' do
      vs = described_class.new(draft_data: {})
      expect(vs.required_document_names).to be_nil
    end
  end

  describe '#voucher_type_display' do
    it 'returns Physical Unit when not a voucher' do
      vs = described_class.new(draft_data: { 'is_voucher' => false })
      expect(vs.voucher_type_display).to eq('Physical Unit')
    end

    it 'returns Voucher when is_voucher is true' do
      vs = described_class.new(draft_data: { 'is_voucher' => true })
      expect(vs.voucher_type_display).to eq('Voucher')
    end
  end

  describe '#changes_requested_display' do
    let(:submission) { create(:vacancy_submission, :changes_requested) }

    it 'returns the reviewer note with the latest created_at, regardless of insert order' do
      create(:vacancy_submission_note, :reviewer_note, vacancy_submission: submission, body: 'Newest request.', created_at: 1.minute.ago)
      create(:vacancy_submission_note, :reviewer_note, vacancy_submission: submission, body: 'Older request.', created_at: 1.hour.ago)
      create(:vacancy_submission_note, vacancy_submission: submission, body: 'Returned for changes.')

      expect(submission.changes_requested_display).to eq('Newest request.')
    end
  end

  describe '.filtered' do
    let!(:awaiting) { create(:vacancy_submission, status: 'awaiting_approval') }
    let!(:changes) { create(:vacancy_submission, status: 'return_changes_requested') }
    let!(:active) { create(:vacancy_submission, status: 'active') }

    it 'returns queue records for the queue filter and when no filter is given' do
      ['queue', nil].each do |status_filter|
        result = described_class.filtered(program_id: nil, status_filter: status_filter)

        expect(result).to contain_exactly(awaiting, changes), "status filter #{status_filter.inspect}"
      end
    end

    it 'returns every submission except archived ones for the all filter' do
      create(:vacancy_submission, :archived)

      result = described_class.filtered(program_id: nil, status_filter: 'all')

      expect(result).to contain_exactly(awaiting, changes, active)
    end

    it 'returns only the specified status' do
      result = described_class.filtered(program_id: nil, status_filter: 'active')
      expect(result).to contain_exactly(active)
    end

    it 'returns only archived submissions for the archived filter' do
      archived = create(:vacancy_submission, :archived)

      expect(described_class.filtered(program_id: nil, status_filter: 'archived')).to contain_exactly(archived)
    end

    it 'returns only submissions for the given program' do
      target_program = create(:program)
      matching = create(:vacancy_submission, status: 'active', the_program: target_program)
      other_program_submission = create(:vacancy_submission, status: 'active')

      result = described_class.filtered(program_id: target_program.id, status_filter: 'all')

      expect(result).to include(matching)
      expect(result).not_to include(other_program_submission, awaiting, changes, active)
    end
  end

  describe '.program_ids_in_use' do
    it 'returns each distinct program id used by any submission regardless of status, and excludes unused programs' do
      active_program = create(:program)
      queue_program = create(:program)
      unused_program = create(:program)
      create(:vacancy_submission, status: 'active', the_program: active_program)
      create(:vacancy_submission, status: 'active', the_program: active_program)
      create(:vacancy_submission, status: 'awaiting_approval', the_program: queue_program)

      result = described_class.program_ids_in_use

      expect(result).to contain_exactly(active_program.id, queue_program.id)
      expect(result).not_to include(unused_program.id)
    end
  end

  describe '.visible_by' do
    let(:user) { create(:user) }
    let(:own_program) { create(:program) }
    let(:other_program) { create(:program) }
    let!(:own_submission) { create(:vacancy_submission, the_program: own_program) }
    let!(:other_submission) { create(:vacancy_submission, the_program: other_program) }
    # Submitted by someone at the user's agency, for a program the agency has no permission row for.
    let!(:agency_mate_submission) do
      create(:vacancy_submission, the_program: create(:program), user: create(:user, agency: user.agency))
    end

    before do
      EntityViewPermission.create!(entity: other_program, agency: create(:agency), editable: true)
    end

    def grant(editable: false, **role_attributes)
      user.roles << create(:role, name: "visible_by #{role_attributes.keys.join(' ')}", **role_attributes)
      EntityViewPermission.create!(entity: own_program, agency: user.agency, editable: editable)
    end

    it 'limits a can_view_assigned_programs user to submissions for programs assigned to their agency' do
      grant(can_view_assigned_programs: true)

      expect(described_class.visible_by(user)).to contain_exactly(own_submission)
    end

    it 'limits a can_edit_assigned_programs user to submissions for programs their agency can edit' do
      grant(can_edit_assigned_programs: true, editable: true)

      expect(described_class.visible_by(user)).to contain_exactly(own_submission)
    end

    it 'excludes programs whose agency permission is view-only for a can_edit_assigned_programs user' do
      grant(can_edit_assigned_programs: true, editable: false)

      expect(described_class.visible_by(user)).to be_empty
    end

    it 'shows a reviewer with no program permission only submissions made by users at their agency' do
      grant(can_review_vacancies: true)

      expect(described_class.visible_by(user)).to contain_exactly(agency_mate_submission)
    end

    it 'shows a reviewer with assigned programs both their agency programs and their agency submitters' do
      grant(can_review_vacancies: true, can_view_assigned_programs: true)

      expect(described_class.visible_by(user)).to contain_exactly(own_submission, agency_mate_submission)
    end

    it 'shows a non-reviewer their own submissions for programs their agency cannot access' do
      grant(can_view_assigned_programs: true)
      own_unpermitted_submission = create(:vacancy_submission, the_program: create(:program), user: user)

      expect(described_class.visible_by(user)).to contain_exactly(own_submission, own_unpermitted_submission)
    end

    it 'returns every submission, including soft-deleted programs, to a can_view_programs user' do
      grant(can_view_programs: true)
      deleted_program = create(:program)
      deleted_submission = create(:vacancy_submission, the_program: deleted_program)
      deleted_program.destroy

      expect(described_class.visible_by(user)).to contain_exactly(own_submission, other_submission, agency_mate_submission, deleted_submission)
    end

    it 'returns every submission to a can_edit_programs user' do
      grant(can_edit_programs: true)

      expect(described_class.visible_by(user)).to contain_exactly(own_submission, other_submission, agency_mate_submission)
    end
  end

  describe '#may?' do
    it 'allows each event only from its statuses' do
      # [status, archived_from_status]
      rows = [
        ['draft', nil],
        ['awaiting_approval', nil],
        ['awaiting_approval', 'active'],
        ['return_changes_requested', nil],
        ['active', nil],
        ['archived', 'awaiting_approval'],
        ['archived', 'return_changes_requested'],
        ['archived', 'active'],
        ['archived', nil],
        ['archived', 'draft'],
        ['archived', 'archived'],
      ]
      drafts = [['draft', nil]]
      returned = [['return_changes_requested', nil]]
      queued = [['awaiting_approval', nil], ['awaiting_approval', 'active'], *returned]
      submitted = [*queued, ['active', nil]]
      archived = rows.select { |status, _| status == 'archived' }
      expected = {
        submit: drafts,
        discard: drafts,
        edit: drafts + returned,
        approve: queued - returned,
        return_for_changes: queued - returned,
        resubmit: returned,
        archive: submitted,
        restore: [['archived', 'awaiting_approval'], ['archived', 'return_changes_requested'], ['archived', 'active']],
        delete: submitted + archived,
      }

      allowed = expected.keys.index_with do |event|
        rows.select { |status, former_status| described_class.new(status: status, archived_from_status: former_status).may?(event) }
      end

      expect(described_class::TRANSITIONS.keys).to match_array(expected.keys)
      expect(allowed.transform_values(&:to_set)).to eq(expected.transform_values(&:to_set))
    end

    it 'raises for an event it does not know' do
      expect { described_class.new(status: 'draft').may?(:publish) }.to raise_error(KeyError)
    end
  end

  describe 'state transition methods' do
    let(:user) { create(:user) }

    def note_rows(record)
      record.vacancy_submission_notes.chronological.map { |note| [note.note_type, note.body, note.user] }
    end

    describe '#approve!' do
      let(:submission) { create(:vacancy_submission, status: 'awaiting_approval') }

      it 'transitions status to active' do
        expect { submission.approve!(user: user) }.to change { submission.reload.status }.to('active')
      end

      it 'creates a status_change note' do
        submission.approve!(user: user)

        expect(note_rows(submission)).to eq([['status_change', 'Approved — status changed to Active.', user]])
      end

      it 'refuses a closed sub-program, creating no voucher, unit or note' do
        SubProgram.find(submission.sub_program_id).update!(closed: true)
        counts = -> { [Voucher.count, Unit.count, VacancySubmissionNote.count] }

        expect do
          expect { submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, /Sub program is closed/)
        end.not_to(change { counts.call })
        expect(submission.reload.status).to eq('awaiting_approval')
      end

      {
        'a physical unit whose sub-program became Tenant-Based' => [[], -> { { program_type: 'Tenant-Based', building: nil } }],
        'a voucher whose sub-program became Project-Based' => [[:voucher], -> { { program_type: 'Project-Based', building: building } }],
      }.each do |description, (traits, change)|
        it "refuses #{description}, creating no voucher, unit or note" do
          submission = create(:vacancy_submission, *traits)
          SubProgram.find(submission.sub_program_id).update!(instance_exec(&change))
          counts = -> { [Voucher.count, Unit.count, VacancySubmissionNote.count] }

          expect do
            expect { submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, /Sub program changed type/)
          end.not_to(change { counts.call })
          expect(submission.reload.status).to eq('awaiting_approval')
        end
      end

      context 'for a Tenant-Based (voucher) submission' do
        let!(:rule) { create(:homeless) }
        let(:voucher_submission) do
          create(
            :vacancy_submission,
            :voucher,
            status: 'awaiting_approval',
            the_program: program,
            the_sub_program: tenant_based_sub_program,
          )
        end

        before do
          voucher_submission.units = [
            {
              'name' => 'Voucher #1',
              'date_ready' => '2026-08-15',
              'requirements' => [
                { 'rule_id' => rule.id.to_s, 'positive' => 'true', 'variable' => '' },
              ],
            },
          ]
          voucher_submission.save!
        end

        it 'creates one Voucher per unit entry with no unit assigned and unavailable' do
          expect { voucher_submission.approve!(user: user) }.to change(Voucher, :count).by(1)
          voucher = Voucher.last
          expect(voucher.sub_program).to eq(tenant_based_sub_program)
          expect(voucher.unit_id).to be_nil
          expect(voucher.available).to eq(false)
        end

        it 'persists the created voucher_id back onto the submission, with no unit_id' do
          voucher_submission.approve!(user: user)
          unit_hash = voucher_submission.reload.units.first
          expect(unit_hash['voucher_id']).to eq(Voucher.last.id)
          expect(unit_hash['unit_id']).to be_nil
        end

        it 'creates an unpublished Opportunity for the voucher' do
          voucher_submission.approve!(user: user)
          opportunity = Voucher.last.opportunity
          expect(opportunity).to be_present
          expect(opportunity.available).to eq(false)
          expect(opportunity.available_candidate).to eq(false)
        end

        it 'attaches requirements directly to the Voucher' do
          voucher_submission.approve!(user: user)
          voucher = Voucher.last
          expect(voucher.requirements.count).to eq(1)
          requirement = voucher.requirements.last
          expect(requirement.rule_id).to eq(rule.id)
          expect(requirement.positive).to eq(true)
        end

        it 'sets date_available from date_ready' do
          voucher_submission.approve!(user: user)
          expect(Voucher.last.date_available).to eq(Date.parse('2026-08-15'))
        end

        it 'defaults date_available to Date.current when date_ready is blank' do
          voucher_submission.units = [{ 'name' => 'Voucher #1' }]
          voucher_submission.save!
          voucher_submission.approve!(user: user)
          expect(Voucher.last.date_available).to eq(Date.current)
        end

        it 'raises ActiveRecord::RecordInvalid and rolls back when sub_program_id does not resolve' do
          voucher_submission.units = [{ 'name' => 'Voucher #1' }]
          voucher_submission.sub_program_id = 0
          voucher_submission.save!(validate: false)

          expect { voucher_submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid)
          expect(voucher_submission.reload.status).to eq('awaiting_approval')
        end
      end

      context 'for a Project-Based (physical unit) submission' do
        let!(:rule) { create(:homeless) }
        let!(:wheelchair_rule) { create(:wheelchair_accessible) }
        let!(:sro_ok_rule) { create(:sro_ok) }
        let!(:bedroom_exact_rule) { create(:bedroom_exact) }
        let!(:age_greater_than_fifty_rule) { create(:age_greater_than_fifty) }
        let!(:age_greater_than_fifty_five_rule) { create(:age_greater_than_fifty_five) }
        let!(:age_greater_than_sixty_rule) { create(:age_greater_than_sixty) }
        let(:physical_submission) do
          create(
            :vacancy_submission,
            status: 'awaiting_approval',
            the_program: program,
            the_sub_program: sub_program,
          )
        end

        before do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'notes' => 'Newly renovated',
              'accessibility' => ['Elevator to unit'],
              'requirements' => [
                { 'rule_id' => rule.id.to_s, 'positive' => 'true', 'variable' => '' },
              ],
            },
          ]
          physical_submission.save!
        end

        it 'does not create a new Building' do
          expect { physical_submission.approve!(user: user) }.not_to change(Building, :count)
        end

        it 'creates a Unit on the submitted existing Building, associated to the new Voucher' do
          expect { physical_submission.approve!(user: user) }.to change(Unit, :count).by(1)
          unit = Unit.last
          expect(unit.building).to eq(building)
          voucher = Voucher.last
          expect(voucher.unit).to eq(unit)
        end

        it 'persists the created unit_id and voucher_id back onto the submission' do
          physical_submission.approve!(user: user)
          unit_hash = physical_submission.reload.units.first
          expect(unit_hash['unit_id']).to eq(Unit.last.id)
          expect(unit_hash['voucher_id']).to eq(Voucher.last.id)
        end

        it 'creates a Unit on the submitted building for each unit entry, without creating buildings' do
          physical_submission.units = [
            { **unit_details, 'building_id' => building.id, 'unit_number' => '1A' },
            { **unit_details, 'building_id' => building.id, 'unit_number' => '1B' },
          ]
          physical_submission.save!

          expect { physical_submission.approve!(user: user) }.to change(Unit, :count).by(2).
            and change(Building, :count).by(0)
          expect(Unit.last(2).map(&:building).uniq).to eq([building])
        end

        it 'raises RecordInvalid and rolls back when the submitted building cannot be found' do
          physical_submission.units = [{ **unit_details, 'building_id' => Building.maximum(:id).to_i + 1000, 'unit_number' => '1A' }]
          physical_submission.save!

          expect { physical_submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid)
          expect(physical_submission.reload.status).to eq('awaiting_approval')
          expect(Unit.count).to eq(0)
          expect(Voucher.count).to eq(0)
        end

        it 'uses unit_number for Unit#name' do
          physical_submission.approve!(user: user)
          expect(Unit.last.name).to eq('1A')
        end

        it 'sets Unit#available to true' do
          physical_submission.approve!(user: user)
          expect(Unit.last.available).to eq(true)
        end

        it 'sets Unit#elevator_accessible to true when accessibility includes Elevator to unit' do
          physical_submission.approve!(user: user)
          expect(Unit.last.elevator_accessible).to eq(true)
        end

        it 'sets Unit#elevator_accessible to true when accessibility includes Ground floor unit' do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'accessibility' => ['Ground floor unit'],
            },
          ]
          physical_submission.save!

          physical_submission.approve!(user: user)
          expect(Unit.last.elevator_accessible).to eq(true)
        end

        it 'sets Unit#elevator_accessible to false when accessibility does not include an elevator option' do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'accessibility' => ['Wheelchair accessible unit'],
            },
          ]
          physical_submission.save!

          physical_submission.approve!(user: user)
          expect(Unit.last.elevator_accessible).to eq(false)
        end

        it 'sets Unit#notes from the submitted per-unit notes' do
          physical_submission.approve!(user: user)
          expect(Unit.last.notes).to eq('Newly renovated')
        end

        it 'attaches unit-level requirements to the Unit, not the Voucher' do
          physical_submission.approve!(user: user)
          unit = Unit.last
          voucher = Voucher.last

          requirement = unit.requirements.find_by(rule_id: rule.id)
          expect(requirement).to be_present
          expect(requirement.positive).to eq(true)
          expect(requirement.requirer).to eq(unit)

          expect(voucher.requirements.count).to eq(0)
        end

        it 'creates an exclusionary Requirement when positive is submitted as false' do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'requirements' => [
                { 'rule_id' => rule.id.to_s, 'positive' => 'false', 'variable' => '' },
              ],
            },
          ]
          physical_submission.save!

          physical_submission.approve!(user: user)
          requirement = Unit.last.requirements.find_by(rule_id: rule.id)
          expect(requirement.positive).to eq(false)
        end

        it 'defaults a Requirement to positive when positive is omitted' do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'requirements' => [
                { 'rule_id' => rule.id.to_s, 'variable' => '' },
              ],
            },
          ]
          physical_submission.save!

          physical_submission.approve!(user: user)
          requirement = Unit.last.requirements.find_by(rule_id: rule.id)
          expect(requirement.positive).to eq(true)
        end

        it 'creates exactly one Rules::Wheelchair Requirement when both wheelchair accessibility options are selected' do
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'accessibility' => ['Wheelchair accessible unit', 'Wheelchair accessible building'],
            },
          ]
          physical_submission.save!

          physical_submission.approve!(user: user)
          unit = Unit.last
          wheelchair_requirements = unit.requirements.select { |r| r.rule.type == wheelchair_rule.type }
          expect(wheelchair_requirements.size).to eq(1)
          expect(wheelchair_requirements.first.positive).to eq(true)
        end

        it 'does not create a Requirement for elevator/ground-floor accessibility (captured by Unit#elevator_accessible)' do
          # Rules::Elevator is intentionally not a seeded rule — elevator/ground-floor
          # accessibility is represented by the Unit#elevator_accessible boolean, which
          # matching consumes directly. Approval must not depend on a Rules::Elevator rule.
          physical_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'accessibility' => ['Elevator to unit', 'Ground floor unit'],
            },
          ]
          physical_submission.save!

          expect { physical_submission.approve!(user: user) }.not_to raise_error
          unit = Unit.last
          expect(unit.elevator_accessible).to eq(true)
          expect(unit.requirements.map { |r| r.rule.type }).to eq(['Rules::BedroomExact'])
        end

        context 'bedrooms' do
          {
            'SRO' => { rule: :sro_ok_rule, variable: nil },
            'Studio' => { rule: :bedroom_exact_rule, variable: '1' },
            'One bedroom' => { rule: :bedroom_exact_rule, variable: '1' },
            'Two bedrooms' => { rule: :bedroom_exact_rule, variable: '2' },
            'Three bedrooms' => { rule: :bedroom_exact_rule, variable: '3' },
            'Four bedrooms' => { rule: :bedroom_exact_rule, variable: '4' },
            'Other/More than four' => { rule: :bedroom_exact_rule, variable: '5' },
            'Three or more bedrooms' => { rule: :bedroom_exact_rule, variable: '3' },
          }.each do |bedroom_option, expectation|
            it "creates the expected Requirement for bedrooms: #{bedroom_option}" do
              physical_submission.units = [
                {
                  **unit_details,
                  'building_id' => building.id,
                  'unit_number' => '1A',
                  'bedrooms' => bedroom_option,
                  'notes' => 'Bedroom details',
                },
              ]
              physical_submission.save!

              physical_submission.approve!(user: user)
              unit = Unit.last
              expect(unit.requirements.count).to eq(1)
              requirement = unit.requirements.last
              expect(requirement.rule.type).to eq(send(expectation[:rule]).type)
              expect(requirement.positive).to eq(true)
              expect(requirement.variable).to eq(expectation[:variable])
            end
          end
        end

        context 'age_limit' do
          let!(:age_greater_than_eightteen_rule) { create(:eighteen_plus) }
          let!(:age_greater_than_twenty_five_rule) { create(:twenty_five_plus) }
          let!(:age_greater_than_sixty_two_rule) { create(:age_greater_than_sixty_two) }

          # Approval looks a rule up by type, so a hand-added rule overlaps it only as the one rule of its type.
          before { Rule.where(type: 'Rules::AgeGreaterThanSixtyTwo').where.not(id: age_greater_than_sixty_two_rule.id).destroy_all }

          def age_unit(age_limit, **attributes)
            { **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'age_limit' => age_limit, **attributes.stringify_keys }
          end

          def age_requirements(unit)
            unit.requirements.reject { |r| r.rule.is_a?(Rules::BedroomExact) }
          end

          def rule_pairs(requirements)
            requirements.map { |r| [r.rule.type, r.positive] }
          end

          {
            'N/A' => [],
            '18-24' => [['Rules::AgeGreaterThanEightteen', true], ['Rules::AgeGreaterThanTwentyFive', false]],
            '50+' => [['Rules::AgeGreaterThanFifty', true]],
            '55+' => [['Rules::AgeGreaterThanFiftyFive', true]],
            '62+' => [['Rules::AgeGreaterThanSixtyTwo', true]],
            '60+' => [['Rules::AgeGreaterThanSixty', true]],
          }.each do |age_limit_option, expected|
            it "creates the expected Requirements for age_limit: #{age_limit_option}" do
              physical_submission.units = [age_unit(age_limit_option)]
              physical_submission.save!

              physical_submission.approve!(user: user)

              expect(rule_pairs(age_requirements(Unit.last))).to match_array(expected)
            end
          end

          it 'replaces the age requirement after an edit and keeps a hand-added one for the same rule' do
            hand_added = { 'rule_id' => age_greater_than_sixty_two_rule.id.to_s, 'positive' => 'true', 'variable' => '' }
            physical_submission.units = [age_unit('62+', requirements: [hand_added])]
            physical_submission.save!
            physical_submission.return_for_changes!(body: 'Wrong age.', user: user)

            edited = physical_submission.draft_data.merge('units' => [age_unit('18-24', requirements: [hand_added])])
            physical_submission.save_edit!(user: user, draft_data: edited)
            physical_submission.resubmit!(user: user)
            physical_submission.approve!(user: user)

            expect(rule_pairs(age_requirements(Unit.last))).to contain_exactly(
              ['Rules::AgeGreaterThanEightteen', true],
              ['Rules::AgeGreaterThanTwentyFive', false],
              ['Rules::AgeGreaterThanSixtyTwo', true],
            )
          end

          it 'keeps a hand-added requirement for the rule the age limit also adds' do
            hand_added = { 'rule_id' => age_greater_than_sixty_two_rule.id.to_s, 'positive' => 'true', 'variable' => '' }
            physical_submission.units = [age_unit('62+', requirements: [hand_added])]
            physical_submission.save!

            physical_submission.approve!(user: user)

            expect(age_requirements(Unit.last).map { |r| [r.rule_id, r.positive] }).to eq([[age_greater_than_sixty_two_rule.id, true]] * 2)
          end

          it 'matches clients aged 18 through 24 for age_limit: 18-24' do
            travel_to Date.new(2026, 6, 15) do
              physical_submission.units = [age_unit('18-24', 'date_ready': Date.current.iso8601)]
              physical_submission.save!
              physical_submission.approve!(user: user)
              turns_eighteen_today = create(:client, date_of_birth: Date.new(2008, 6, 15))
              turns_twenty_five_tomorrow = create(:client, date_of_birth: Date.new(2001, 6, 16))
              turns_eighteen_tomorrow = create(:client, date_of_birth: Date.new(2008, 6, 16))
              turns_twenty_five_today = create(:client, date_of_birth: Date.new(2001, 6, 15))
              clients = Client.where(id: [turns_eighteen_today, turns_twenty_five_tomorrow, turns_eighteen_tomorrow, turns_twenty_five_today].map(&:id))

              matching = age_requirements(Unit.last).reduce(clients) { |scope, requirement| requirement.clients_that_fit(scope) }

              expect(matching).to contain_exactly(turns_eighteen_today, turns_twenty_five_tomorrow)
            end
          end

          def expect_approval_refused(message)
            counts = -> { [Unit.count, Voucher.count, Requirement.count] }

            expect do
              expect { physical_submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, message)
            end.not_to(change { counts.call })
            expect(physical_submission.reload.status).to eq('awaiting_approval')
          end

          it 'creates nothing when one of the 18-24 rules is not configured' do
            Rule.where(type: 'Rules::AgeGreaterThanTwentyFive').destroy_all
            physical_submission.units = [age_unit('18-24')]
            physical_submission.save!

            expect_approval_refused(/Required rule 'Rules::AgeGreaterThanTwentyFive' is not configured/)
          end

          it 'creates nothing when the stored age limit is unknown' do
            physical_submission.units = [age_unit('99+')]
            physical_submission.save!(validate: false)

            expect_approval_refused(/Unit 1 needs an age limit/)
          end
        end

        context 'housing attributes and media links' do
          let(:laundry) { create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry') }
          let(:sauna) { create(:housing_attribute_definition, :applies_everywhere, name: 'Sauna') }
          let(:utilities) { create(:housing_attribute_definition, :applies_everywhere, :with_values, :allow_multiple, name: 'Utilities') }
          let(:heat) { create(:housing_attribute_definition_value, definition: utilities, value: 'Heat') }
          let(:electric) { create(:housing_attribute_definition_value, definition: utilities, value: 'Electric') }

          def draft_unit_with(pairs)
            physical_submission.units = [
              { **unit_details, 'building_id' => building.id, 'unit_number' => '1A', 'housing_attributes' => pairs },
            ]
            physical_submission.save!
          end

          let(:rent) { create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent') }

          it 'attaches free text to the created unit' do
            draft_unit_with([{ 'definition_id' => rent.id, 'definition_value_id' => nil, 'text_value' => '$1,200' }])

            physical_submission.approve!(user: user)

            expect(Unit.last.housing_attributes.pluck(:definition_id, :definition_value_id, :text_value)).to eq([[rent.id, nil, '$1,200']])
          end

          it 'attaches every held pair, including a retired one, to the created unit' do
            draft_unit_with(
              [
                { 'definition_id' => laundry.id, 'definition_value_id' => nil },
                { 'definition_id' => utilities.id, 'definition_value_id' => heat.id },
                { 'definition_id' => utilities.id, 'definition_value_id' => electric.id },
                { 'definition_id' => sauna.id, 'definition_value_id' => nil },
              ],
            )
            sauna.update!(active: false)

            physical_submission.approve!(user: user)

            unit = Unit.last
            expect(unit.housing_attributes.with_catalog.map { |r| [r.definition.name, r.definition_value&.value || r.text_value] }).to contain_exactly(
              ['Laundry', nil], ['Utilities', 'Heat'], ['Utilities', 'Electric'], ['Sauna', nil]
            )
          end

          it 'skips a pair whose definition or value was soft-deleted after submission and attaches the rest' do
            draft_unit_with(
              [
                { 'definition_id' => laundry.id, 'definition_value_id' => nil },
                { 'definition_id' => sauna.id, 'definition_value_id' => nil },
                { 'definition_id' => utilities.id, 'definition_value_id' => heat.id },
                { 'definition_id' => utilities.id, 'definition_value_id' => electric.id },
              ],
            )
            sauna.update_column(:deleted_at, Time.current)
            electric.destroy

            # Draft validation rejects deleted records, both in approve! and in Approval's final save.
            # Skip it so the attach step sees records deleted after validation ran.
            allow(physical_submission).to receive(:save!).and_return(true)
            VacancySubmissions::Approval.new(physical_submission, user: user).call!

            expect(Unit.last.housing_attributes.with_catalog.map { |r| [r.definition.name, r.definition_value&.value || r.text_value] }).to contain_exactly(
              ['Laundry', nil], ['Utilities', 'Heat']
            )
          end

          it 'creates no housing attributes when the draft holds none' do
            draft_unit_with([])

            physical_submission.approve!(user: user)

            expect(Unit.last.housing_attributes).to be_empty
          end

          it 'rolls back approval and names the attribute when it cannot be attached' do
            draft_unit_with([{ 'definition_id' => laundry.id, 'definition_value_id' => nil }])
            # Draft validation rejects every unattachable pair, so force the attach step to fail.
            allow_any_instance_of(HousingAttributes::Apply).to receive(:call).and_return(false)

            expect { physical_submission.approve!(user: user) }.to raise_error(HousingAttributes::Apply::Invalid, /Laundry/)
            expect(physical_submission.reload.status).to eq('awaiting_approval')
            expect(Unit.count).to eq(0)
            expect(Voucher.count).to eq(0)
          end

          it 'creates a HousingMediaLink for each media link, skipping blank urls, defaulting blank labels to Photo' do
            physical_submission.units = [
              {
                **unit_details,
                'building_id' => building.id,
                'unit_number' => '1A',
                'media_links' => [
                  { 'url' => 'https://example.com/photo.jpg', 'label' => 'Kitchen' },
                  { 'url' => 'https://example.com/photo2.jpg', 'label' => '' },
                  { 'url' => '', 'label' => 'Should be skipped' },
                ],
              },
            ]
            physical_submission.save!

            physical_submission.approve!(user: user)
            unit = Unit.last
            media_links = unit.housing_media_links
            expect(media_links.count).to eq(2)
            expect(media_links.pluck(:url)).to contain_exactly('https://example.com/photo.jpg', 'https://example.com/photo2.jpg')
            kitchen_link = media_links.find_by(url: 'https://example.com/photo.jpg')
            expect(kitchen_link.label).to eq('Kitchen')
            defaulted_link = media_links.find_by(url: 'https://example.com/photo2.jpg')
            expect(defaulted_link.label).to eq('Photo')
          end
        end
      end

      context 'failure modes (atomicity and error surfacing)' do
        let(:failing_submission) do
          create(
            :vacancy_submission,
            status: 'awaiting_approval',
            the_program: program,
            the_sub_program: sub_program,
          )
        end

        it 'raises RecordInvalid and rolls back everything when a unit ready date is unparseable' do
          failing_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'date_ready' => 'not-a-date',
            },
          ]
          failing_submission.save!

          expect { failing_submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid)
          expect(failing_submission.reload.status).to eq('awaiting_approval')
          expect(Voucher.count).to eq(0)
          expect(Unit.count).to eq(0)
          expect(Requirement.count).to eq(0)
        end

        it 'raises RecordInvalid and rolls back everything when a required Rule is not configured' do
          # Simulate a misconfigured environment: 'Wheelchair accessible unit' maps to
          # Rules::Wheelchair, so remove that seeded rule to force the find_rule! guard.
          Rule.where(type: 'Rules::Wheelchair').destroy_all
          failing_submission.units = [
            {
              **unit_details,
              'building_id' => building.id,
              'unit_number' => '1A',
              'accessibility' => ['Wheelchair accessible unit'],
            },
          ]
          failing_submission.save!

          expect { failing_submission.approve!(user: user) }.to raise_error(ActiveRecord::RecordInvalid)
          expect(failing_submission.reload.status).to eq('awaiting_approval')
          expect(Voucher.count).to eq(0)
          expect(Unit.count).to eq(0)
        end
      end

      context 'weighting rules' do
        # The :program factory uses MatchRoutes::Default.first, so a WeightingRule on
        # that route applies to the submission's sub-program (match_route is through the
        # program). This mirrors how opportunities_controller/vouchers_controller apply
        # weighting rules when they create vouchers.
        let(:route) { MatchRoutes::Default.first }

        context 'when the route has an active weighting rule' do
          let!(:weighting_rule_rule) { create(:homeless) }
          let!(:weighting_rule) do
            wr = create(:weighting_rule, route: route)
            Requirement.create!(requirer: wr, rule: weighting_rule_rule)
            wr
          end

          let(:physical_submission) do
            create(
              :vacancy_submission,
              status: 'awaiting_approval',
              the_program: program,
              the_sub_program: sub_program,
            )
          end

          it 'copies the weighting rule requirements onto the created Voucher' do
            physical_submission.approve!(user: user)
            expect(Voucher.last.requirements.map(&:rule_id)).to include(weighting_rule_rule.id)
          end

          it 'increments the weighting rule applied_to counter once per created voucher' do
            expect { physical_submission.approve!(user: user) }.to change { weighting_rule.reload.applied_to }.by(1)
          end

          it 'applies weighting rules to Tenant-Based (voucher-only) submissions too' do
            voucher_submission = create(
              :vacancy_submission,
              :voucher,
              status: 'awaiting_approval',
              the_program: program,
              the_sub_program: tenant_based_sub_program,
            )

            voucher_submission.approve!(user: user)
            expect(Voucher.last.requirements.map(&:rule_id)).to include(weighting_rule_rule.id)
            expect(weighting_rule.reload.applied_to).to eq(1)
          end

          it 'applies weighting rules once per voucher for multi-unit submissions' do
            physical_submission.units = [
              { **unit_details, 'building_id' => building.id, 'unit_number' => '1A' },
              { **unit_details, 'building_id' => building.id, 'unit_number' => '1B' },
            ]
            physical_submission.save!

            expect { physical_submission.approve!(user: user) }.to change { weighting_rule.reload.applied_to }.by(2)
            expect(Voucher.last(2).map { |v| v.requirements.map(&:rule_id) }).to all(include(weighting_rule_rule.id))
          end

          it 'does not apply weighting rules when the sub-program has them disabled' do
            sub_program.update!(weighting_rules_active: false)

            expect { physical_submission.approve!(user: user) }.not_to(change { weighting_rule.reload.applied_to })
            expect(Voucher.last.requirements.map(&:rule_id)).not_to include(weighting_rule_rule.id)
          end
        end

        context 'when the route has no weighting rules' do
          let(:physical_submission) do
            create(
              :vacancy_submission,
              status: 'awaiting_approval',
              the_program: program,
              the_sub_program: sub_program,
            )
          end

          it 'approves without error and creates the voucher' do
            expect { physical_submission.approve!(user: user) }.to change(Voucher, :count).by(1)
          end
        end
      end
    end

    describe '#return_for_changes!' do
      let(:submission) { create(:vacancy_submission, status: 'awaiting_approval') }

      it 'transitions status to return_changes_requested' do
        expect do
          submission.return_for_changes!(body: 'Fix the address.', user: user)
        end.to change { submission.reload.status }.to('return_changes_requested')
      end

      it 'creates a reviewer_note and a status_change note' do
        submission.return_for_changes!(body: 'Fix it.', user: user)

        expect(note_rows(submission)).to eq([['reviewer_note', 'Fix it.', user], ['status_change', 'Returned for changes.', user]])
      end

      it 'returns a submission whose units predate the building requirement without validating them' do
        legacy = create(:vacancy_submission, status: 'awaiting_approval')
        legacy.units = [{ 'street' => '123 Main St', 'city' => 'Boston', 'state' => 'MA', 'zip' => '02101' }]
        legacy.save!(validate: false)

        expect do
          legacy.return_for_changes!(body: 'Please pick a building.', user: user)
        end.to change { legacy.reload.status }.to('return_changes_requested')
      end
    end

    describe '#resubmit!' do
      let(:submission) { create(:vacancy_submission, :changes_requested) }

      it 'transitions status to awaiting_approval' do
        expect { submission.resubmit!(user: user) }.to change { submission.reload.status }.to('awaiting_approval')
      end

      it 'creates a status_change note' do
        submission.resubmit!(user: user)

        expect(note_rows(submission)).to eq([['status_change', 'Resubmitted for review.', user]])
      end

      it 'refuses a closed sub-program, adding no note' do
        SubProgram.find(submission.sub_program_id).update!(closed: true)

        expect do
          expect { submission.resubmit!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, /Sub program is closed/)
        end.not_to change(VacancySubmissionNote, :count)
        expect(submission.reload.status).to eq('return_changes_requested')
      end

      it 'refuses a unit whose sub-program became Tenant-Based, adding no note' do
        SubProgram.find(submission.sub_program_id).update!(program_type: 'Tenant-Based', building: nil)

        expect do
          expect { submission.resubmit!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, /Sub program changed type/)
        end.not_to change(VacancySubmissionNote, :count)
        expect(submission.reload.status).to eq('return_changes_requested')
      end

      {
        'whose sub-program was deleted' => -> { SubProgram.find(submission.sub_program_id).destroy },
        'whose program was deleted' => -> { Program.find(submission.program_id).destroy },
        'whose sub-program moved to another program' => -> { SubProgram.find(submission.sub_program_id).update!(program: create(:program)) },
      }.each do |description, change|
        it "refuses a submission #{description}, adding no note" do
          instance_exec(&change)

          expect do
            expect { submission.resubmit!(user: user) }.to raise_error(ActiveRecord::RecordInvalid, /could not be resolved to a Sub-Program/)
          end.not_to change(VacancySubmissionNote, :count)
          expect(submission.reload.status).to eq('return_changes_requested')
        end
      end
    end
  end

  describe 'associations' do
    it 'has many vacancy_submission_notes' do
      vs = create(:vacancy_submission)
      note = create(:vacancy_submission_note, vacancy_submission: vs)
      expect(vs.vacancy_submission_notes).to include(note)
    end

    it 'keeps the row and notes on destroy, and restore brings the submission back with them' do
      vs = create(:vacancy_submission)
      note = create(:vacancy_submission_note, vacancy_submission: vs)

      expect { vs.destroy }.not_to change(VacancySubmissionNote, :count)
      expect(described_class.where(id: vs.id)).to be_empty
      expect(described_class.with_deleted.find(vs.id).deleted_at).to be_present

      described_class.with_deleted.find(vs.id).restore

      expect(described_class.find(vs.id).vacancy_submission_notes).to contain_exactly(note)
    end
  end

  describe 'archive, restore and delete' do
    let(:user) { create(:user) }
    let(:submission) { create(:vacancy_submission) }
    let!(:bedroom_rule) { create(:bedroom_exact) }

    def stored(record)
      described_class.with_deleted.find(record.id).attributes
    end

    def note_bodies(record)
      VacancySubmissionNote.where(vacancy_submission_id: record.id).chronological.pluck(:body)
    end

    # Fails if the block changes the row, its notes or the vouchers.
    def expect_refused(record, error = VacancySubmission::InvalidTransition, &block)
      before = [stored(record), note_bodies(record), Voucher.count]
      expect(&block).to raise_error(error)
      expect([stored(record), note_bodies(record), Voucher.count]).to eq(before)
    end

    {
      'awaiting_approval' => 'Awaiting Approval',
      'return_changes_requested' => 'Return / Changes Requested',
      'active' => 'Active',
    }.each do |status, label|
      it "restores an archived #{status} submission to that status" do
        submission.update!(status: status)

        submission.archive!(user: user)
        expect(stored(submission).values_at('status', 'archived_from_status')).to eq(['archived', status])

        submission.unarchive!(user: user)
        expect(stored(submission).values_at('status', 'archived_from_status')).to eq([status, nil])
        expect(note_bodies(submission)).to eq(['Archived.', "Restored to #{label}."])
      end
    end

    it 'returns a status_change note by the acting user holding the stripped reason' do
      note = submission.archive!(user: user, reason: "  Filled elsewhere.\n")

      expect(note.reload).to have_attributes(body: 'Archived. Filled elsewhere.', note_type: 'status_change', user: user)
    end

    it 'adds no reason to the note when the reason is blank' do
      submission.archive!(user: user, reason: " \n ")

      expect(note_bodies(submission)).to eq(['Archived.'])
    end

    it 'archives and restores a submission that no longer passes validation' do
      submission.units = []
      submission.save!(validate: false)

      submission.archive!(user: user)
      submission.unarchive!(user: user)

      expect(stored(submission)['status']).to eq('awaiting_approval')
    end

    it 'accepts a reason of 2,000 characters, counting a CRLF line break as one' do
      reason = "#{'a' * 1_998}\r\nb"

      submission.archive!(user: user, reason: reason)

      expect(note_bodies(submission)).to eq(["Archived. #{'a' * 1_998}\nb"])
    end

    { 'longer than 2,000 characters' => 'a' * 2_001, 'not a string' => { 'text' => 'x' } }.each do |description, reason|
      it "refuses a reason that is #{description}" do
        before = stored(submission)

        expect { submission.archive!(user: user, reason: reason) }.to raise_error(VacancySubmission::InvalidReason)
        expect(stored(submission)).to eq(before)
        expect(note_bodies(submission)).to be_empty
      end
    end

    it 'refuses to archive an archived submission' do
      submission.archive!(user: user)

      expect_refused(submission) { submission.archive!(user: user) }
    end

    it 'refuses to restore a submission that is not archived' do
      submission.update_columns(archived_from_status: 'active')

      expect_refused(submission) { submission.unarchive!(user: user) }
    end

    [nil, 'draft', 'archived'].each do |former_status|
      it "refuses to restore to a former status of #{former_status.inspect}" do
        submission.update_columns(status: 'archived', archived_from_status: former_status)

        expect_refused(submission) { submission.unarchive!(user: user) }
      end
    end

    context 'with a copy loaded before another change' do
      it 'refuses to approve a submission archived since' do
        stale = described_class.find(submission.id)
        described_class.find(submission.id).archive!(user: user)

        expect_refused(submission) { stale.approve!(user: user) }
      end

      it 'refuses to return a submission archived since' do
        stale = described_class.find(submission.id)
        described_class.find(submission.id).archive!(user: user)

        expect_refused(submission) { stale.return_for_changes!(body: 'Fix it.', user: user) }
      end

      {
        'approve' => ->(vs, user) { vs.approve!(user: user) },
        'return' => ->(vs, user) { vs.return_for_changes!(body: 'Fix it.', user: user) },
      }.each do |name, action|
        it "refuses to #{name} a submission returned since" do
          stale = described_class.find(submission.id)
          described_class.find(submission.id).return_for_changes!(body: 'Wrong unit.', user: user)

          expect_refused(submission) { action.call(stale, user) }
        end
      end

      {
        'approve' => ['awaiting_approval', ->(vs, user, seen) { vs.approve!(user: user, seen_version: seen) }],
        'return' => ['awaiting_approval', ->(vs, user, seen) { vs.return_for_changes!(body: 'Fix it.', user: user, seen_version: seen) }],
        'resubmit' => ['return_changes_requested', ->(vs, user, seen) { vs.resubmit!(user: user, seen_version: seen) }],
        'edit' => ['return_changes_requested', ->(vs, user, seen) { vs.save_edit!(user: user, draft_data: vs.draft_data, seen_version: seen) }],
        'submit' => ['draft', ->(vs, user, seen) { vs.submit!(user: user, seen_version: seen) }],
      }.each do |name, (status, action)|
        it "refuses to #{name} when the data changed after the version the user saw" do
          submission.update_columns(status: status)
          seen = submission.reload.version_token
          newer = described_class.find(submission.id)
          newer.update!(draft_data: newer.draft_data.merge('notes' => 'Newer'))

          expect_refused(submission, VacancySubmission::StaleVersion) { action.call(described_class.find(submission.id), user, seen) }
        end
      end

      it 'refuses to resubmit a submission archived since' do
        returned = create(:vacancy_submission, :changes_requested)
        stale = described_class.find(returned.id)
        described_class.find(returned.id).archive!(user: user)

        expect_refused(returned) { stale.resubmit!(user: user) }
      end

      it 'archives a submission approved since, and restores it to active' do
        stale = described_class.find(submission.id)
        described_class.find(submission.id).approve!(user: user)

        stale.archive!(user: user)
        expect(stored(submission)['archived_from_status']).to eq('active')

        stale.unarchive!(user: user)
        expect(stored(submission)['status']).to eq('active')
      end

      {
        'approve' => ->(vs, user) { vs.approve!(user: user) },
        'return' => ->(vs, user) { vs.return_for_changes!(body: 'Fix it.', user: user) },
        'resubmit' => ->(vs, user) { vs.resubmit!(user: user) },
        'archive' => ->(vs, user) { vs.archive!(user: user) },
        'restore' => ->(vs, user) { vs.unarchive!(user: user) },
        'delete' => ->(vs, user) { vs.delete_submission!(user: user, seen_state: 'not_approved') },
        'edit' => ->(vs, user) { vs.save_edit!(user: user, draft_data: vs.draft_data) },
      }.each do |name, action|
        it "refuses to #{name} a submission deleted since" do
          # Each action gets a status it would accept, so only the deletion can refuse it.
          status = { 'resubmit' => 'return_changes_requested', 'edit' => 'return_changes_requested', 'restore' => 'archived' }.fetch(name, 'awaiting_approval')
          submission.update_columns(status: status, archived_from_status: ('awaiting_approval' if status == 'archived'))
          stale = described_class.find(submission.id)
          described_class.find(submission.id).destroy

          expect_refused(submission) { action.call(stale, user) }
        end
      end

      it 'refuses to delete as not approved a submission approved since' do
        stale = described_class.find(submission.id)
        described_class.find(submission.id).approve!(user: user)

        expect_refused(submission) { stale.delete_submission!(user: user, seen_state: 'not_approved') }
      end
    end

    describe '#delete_submission!' do
      {
        ['awaiting_approval', nil] => 'not_approved',
        ['return_changes_requested', nil] => 'not_approved',
        ['active', nil] => 'approved',
        ['archived', 'awaiting_approval'] => 'not_approved',
        ['archived', 'active'] => 'approved',
      }.each do |(status, former_status), state|
        it "soft deletes a #{[status, former_status].compact.join(' from ')} submission seen as #{state}" do
          submission.update_columns(status: status, archived_from_status: former_status)

          submission.delete_submission!(user: user, seen_state: state)

          expect(described_class.where(id: submission.id)).to be_empty
          expect(stored(submission)['deleted_at']).to be_present
          expect(VacancySubmissionNote.where(vacancy_submission_id: submission.id)).to contain_exactly(
            have_attributes(body: 'Deleted.', note_type: 'status_change', user: user),
          )
        end
      end

      [nil, '', 'approved'].each do |seen_state|
        it "refuses an unapproved submission seen as #{seen_state.inspect}" do
          expect_refused(submission) { submission.delete_submission!(user: user, seen_state: seen_state) }
        end
      end

      it 'leaves the voucher, unit and opportunity of an approved submission unchanged' do
        submission.approve!(user: user)
        unit_hash = submission.units.first
        voucher = Voucher.find(unit_hash['voucher_id'])
        records = -> { [Voucher.find(voucher.id), Unit.find(unit_hash['unit_id']), Opportunity.find_by!(voucher_id: voucher.id)].map(&:attributes) }

        expect { submission.delete_submission!(user: user, seen_state: 'approved') }.not_to(change { records.call })
      end
    end

    it 'records one PaperTrail version for each archive, restore and delete' do
      PaperTrail.enabled = true
      PaperTrail.request(enabled: true) do
        expect { submission.archive!(user: user) }.to change { submission.versions.reload.count }.by(1)
        expect { submission.unarchive!(user: user) }.to change { submission.versions.reload.count }.by(1)
        expect { submission.delete_submission!(user: user, seen_state: 'not_approved') }.to change { submission.versions.reload.count }.by(1)
        expect(submission.versions.reload.map(&:event).last(3)).to contain_exactly('update', 'update', 'destroy')
      end
    ensure
      PaperTrail.enabled = false
    end

    describe '#approved?' do
      {
        ['awaiting_approval', nil] => false,
        ['return_changes_requested', nil] => false,
        ['active', nil] => true,
        ['archived', 'awaiting_approval'] => false,
        ['archived', 'active'] => true,
        ['archived', nil] => false,
      }.each do |(status, former_status), expected|
        it "is #{expected} for #{[status, former_status].compact.join(' from ')}" do
          vs = build(:vacancy_submission, status: status, archived_from_status: former_status)

          expect(vs.approved?).to eq(expected)
        end
      end
    end

    it 'labels the archived status' do
      expect(build(:vacancy_submission, :archived).status_display).to eq('Archived')
    end
  end

  describe '#save_edit!' do
    let(:author) { create(:user) }
    let(:building) { create(:building) }
    let(:requirement) { { 'rule_id' => '7', 'positive' => 'true', 'variable' => '1' } }
    let(:unit) { { **unit_details, 'uid' => 'u1', 'building_id' => building.id.to_s, 'unit_number' => '1A', 'requirements' => [] } }

    def record_with(*traits)
      record = create(:vacancy_submission, *traits, user: author, the_program: program, the_sub_program: sub_program)
      record.update!(draft_data: record.draft_data.merge('units' => [unit], 'required_document_names' => []))
      record
    end

    def reload_of(record)
      described_class.find(record.id)
    end

    def note_rows(record)
      record.vacancy_submission_notes.reload.map { |note| [note.note_type, note.body, note.user] }
    end

    def save_elsewhere(record, **changes)
      newer = reload_of(record)
      newer.update!(draft_data: newer.draft_data.merge('units' => [unit.merge(changes.stringify_keys)]))
    end

    def posted(record, **fields)
      VacancySubmissions::DraftData.new(
        params: ActionController::Parameters.new(fields.deep_stringify_keys).permit!,
        submission: record,
        sub_program: sub_program,
        can_assign_requirements: false,
      )
    end

    it 'saves an incomplete draft and adds no note' do
      draft = record_with(:draft)
      data = draft.draft_data.merge('units' => [{ 'uid' => 'u1', 'unit_number' => '' }], 'notes' => 'Still typing')

      draft.save_edit!(user: author, draft_data: data)

      expect(reload_of(draft).draft_data).to eq(data)
      expect(note_rows(draft)).to be_empty
    end

    it 'saves a new record as a draft' do
      record = described_class.new(user: author, status: 'draft')
      data = { 'program_id' => program.id, 'sub_program_id' => sub_program.id }

      record.save_edit!(user: author, draft_data: data)

      expect(reload_of(record).attributes.values_at('status', 'draft_data')).to eq(['draft', data])
      expect(note_rows(record)).to be_empty
    end

    it 'adds a note naming the changed parts of a returned submission' do
      returned = record_with(:changes_requested)
      data = returned.draft_data.merge('units' => [unit.merge('unit_number' => '2B')], 'notes' => 'Moved')

      returned.save_edit!(user: author, draft_data: data)

      expect(reload_of(returned).draft_data).to eq(data)
      expect(note_rows(returned)).to eq([['status_change', 'Updated: Vacancy, Notes.', author]])
    end

    it 'adds no note to a returned submission when nothing changed' do
      returned = record_with(:changes_requested)

      returned.save_edit!(user: author, draft_data: returned.draft_data.deep_dup)

      expect(note_rows(returned)).to be_empty
    end

    it 'leaves the row and notes untouched when a returned submission would be invalid' do
      returned = record_with(:changes_requested)
      before = reload_of(returned).attributes
      data = returned.draft_data.merge('units' => [unit.merge('unit_number' => '')])

      expect { returned.save_edit!(user: author, draft_data: data) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(reload_of(returned).attributes).to eq(before)
      expect(note_rows(returned)).to be_empty
      expect(returned.units.sole['unit_number']).to eq('')
    end

    it 'requires the required housing attributes of a returned submission' do
      returned = record_with(:changes_requested)
      rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
      create(:housing_attribute_required_rule, definition: rent, match_route_ids: [program.match_route_id])

      expect { returned.save_edit!(user: author, draft_data: returned.draft_data) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(returned.errors.where(:units).map(&:message)).to eq(['Unit 1 Rent is required'])
    end

    context 'with a draft copy of a submission returned for changes since it was loaded' do
      let(:record) { record_with(:draft) }
      let!(:stale) { reload_of(record) }

      before { reload_of(record).update!(status: 'return_changes_requested') }

      it 'adds the note naming the changed parts' do
        stale.save_edit!(user: author, draft_data: posted(stale, notes: 'Later'))

        expect(note_rows(record)).to eq([['status_change', 'Updated: Notes.', author]])
      end

      it 'requires the required housing attributes' do
        rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
        create(:housing_attribute_required_rule, definition: rent, match_route_ids: [program.match_route_id])

        expect { stale.save_edit!(user: author, draft_data: posted(stale, notes: 'Later')) }.to raise_error(ActiveRecord::RecordInvalid)
        expect(stale.errors.where(:units).map(&:message)).to eq(['Unit 1 Rent is required'])
      end
    end

    { 'a draft' => [:draft, []], 'a returned submission' => [:changes_requested, ['Updated: Notes.']] }.each do |kind, (trait, notes)|
      context "with a copy of #{kind} loaded before another save" do
        let(:record) { record_with(trait) }
        let!(:stale) { reload_of(record) }

        it 'keeps the newer units when the section was not posted' do
          save_elsewhere(record, unit_number: '3C')

          stale.save_edit!(user: author, draft_data: posted(stale, notes: 'Later'))

          expect(reload_of(record).units.pluck('unit_number')).to eq(['3C'])
          expect(note_rows(record).map(&:second)).to eq(notes)
        end

        it 'keeps the newer requirements when posted by a user who cannot assign them' do
          save_elsewhere(record, requirements: [requirement])

          stale.save_edit!(user: author, draft_data: posted(stale, units_posted: '1', units: { '0' => unit.except('requirements') }))

          expect(reload_of(record).units.sole['requirements']).to eq([requirement])
        end
      end
    end
  end

  describe '#bedrooms_display' do
    it 'translates the stored options and leaves unknown stored text as it is' do
      Translation.where(key: 'SRO').destroy_all
      Translation.create!(key: 'SRO', text: 'Single room')
      Translation.invalidate_translation_cache('SRO')
      submission = build(:vacancy_submission)
      submission.units = [{ 'bedrooms' => 'SRO' }, { 'bedrooms' => 'Six bedrooms' }, { 'bedrooms' => '' }]

      expect(submission.bedrooms_display).to eq(['Single room', 'Six bedrooms'])
    end
  end

  describe 'drafts' do
    def user_with(**permissions)
      create(:user).tap { |u| u.roles << create(:role, **permissions) }
    end

    let(:author) { user_with(can_add_vacancies: true, can_view_programs: true) }
    let(:program) { create(:program) }
    let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: create(:building)) }
    let!(:draft) { draft_with }

    def draft_with(**attributes)
      create(:vacancy_submission, :draft, user: author, the_program: program, the_sub_program: sub_program, **attributes)
    end

    def stored(record = draft)
      described_class.with_deleted.find(record.id).attributes
    end

    def incomplete_data
      draft.draft_data.merge('units' => [{ 'uid' => 'u1', 'unit_number' => '' }], 'notes' => 'Still typing')
    end

    it 'saves with no units or a blank unit' do
      [[], [{ 'uid' => 'u1', 'unit_number' => '', 'building_id' => '' }]].each do |units|
        draft.draft_data = draft.draft_data.merge('units' => units)

        expect(draft.save).to be(true), "units #{units.inspect} were refused"
      end
    end

    ['program_id', 'sub_program_id'].each do |key|
      it "does not save without a #{key}" do
        draft.draft_data = draft.draft_data.merge(key => nil)

        expect(draft).not_to be_valid
        expect(draft.errors.attribute_names).to eq([key.to_sym])
      end
    end

    describe '.visible_by' do
      let(:viewers) do
        assigned = user_with(can_view_assigned_programs: true)
        EntityViewPermission.create!(entity: program, agency: assigned.agency, editable: false)
        {
          'a user who can view all programs' => user_with(can_view_programs: true),
          'a user who can edit all programs' => user_with(can_edit_programs: true),
          'a reviewer at the author\'s agency' => user_with(can_review_vacancies: true).tap { |u| u.update!(agency: author.agency) },
          'a user assigned to the program' => assigned,
        }
      end

      it 'returns a draft to its author only, and to the others once submitted' do
        viewers.each do |description, viewer|
          expect(described_class.visible_by(viewer)).to be_empty, "#{description} saw the draft"
        end
        expect(described_class.visible_by(author)).to contain_exactly(draft)

        draft.submit!(user: author)

        viewers.each do |description, viewer|
          expect(described_class.visible_by(viewer)).to contain_exactly(draft), "#{description} did not see the submission"
        end
      end

      it 'keeps the conditions of the relation it is chained onto' do
        submitted = create(:vacancy_submission, user: author, the_program: program, the_sub_program: sub_program)

        viewers.each_value do |viewer|
          expect(described_class.where(id: draft.id).visible_by(viewer)).to be_empty
          expect(described_class.where(id: submitted.id).visible_by(viewer)).to contain_exactly(submitted)
        end
        expect(described_class.by_status('draft').visible_by(author)).to contain_exactly(draft)
      end
    end

    it 'is left out of the queue and listed under all and draft' do
      expect(described_class.filtered(program_id: nil, status_filter: 'queue')).to be_empty
      expect(described_class.filtered(program_id: nil, status_filter: 'all')).to contain_exactly(draft)
      expect(described_class.filtered(program_id: nil, status_filter: 'draft')).to contain_exactly(draft)
    end

    it 'is labelled and confirmed for deletion as a draft' do
      expect(draft.draft?).to be(true)
      expect(draft.status_display).to eq('Draft')
      expect(draft.deletion_state).to eq('draft')
    end

    {
      'approve' => ->(vs, user) { vs.approve!(user: user) },
      'return' => ->(vs, user) { vs.return_for_changes!(body: 'Fix it', user: user) },
      'resubmit' => ->(vs, user) { vs.resubmit!(user: user) },
      'archive' => ->(vs, user) { vs.archive!(user: user) },
      'delete as a submitted submission' => ->(vs, user) { vs.delete_submission!(user: user, seen_state: 'draft') },
    }.each do |action, run|
      it "refuses to #{action}" do
        before = stored

        expect { run.call(draft, author) }.to raise_error(described_class::InvalidTransition)
        expect(stored).to eq(before)
        expect(draft.vacancy_submission_notes).to be_empty
      end
    end

    it 'submits, dating the submission and logging it' do
      travel_to Time.zone.local(2026, 3, 4, 12) do
        draft.submit!(user: author)
      end

      draft.reload
      expect(draft.status).to eq('awaiting_approval')
      expect(draft.submitted_at).to eq(Time.zone.local(2026, 3, 4, 12))
      expect(draft.vacancy_submission_notes.map { |note| [note.note_type, note.body, note.user] }).to eq([['status_change', 'Initial submission.', author]])
    end

    it 'leaves the stored draft unchanged and keeps the posted data in memory when submit fails' do
      before = stored
      data = incomplete_data

      expect { draft.submit!(user: author, draft_data: data) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(stored).to eq(before)
      expect(draft.vacancy_submission_notes.reload).to be_empty
      expect([draft.status, draft.submitted_at, draft.notes]).to eq(['draft', nil, 'Still typing'])
    end

    it 'stays an unsaved draft when a new submission fails to submit' do
      submission = described_class.new(user: author, status: 'draft')

      expect { submission.submit!(user: author, draft_data: incomplete_data) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(submission).to be_new_record
      expect([submission.status, submission.submitted_at]).to eq(['draft', nil])
      expect(described_class.with_deleted.count).to eq(1)
    end

    it 'refuses an attribute retired after the draft was saved' do
      laundry = create(:housing_attribute_definition, :applies_everywhere, name: 'Laundry')
      units = [draft.units.first.merge('uid' => 'u1', 'housing_attributes' => [{ 'definition_id' => laundry.id, 'definition_value_id' => nil }])]
      draft.update!(draft_data: draft.draft_data.merge('units' => units))
      laundry.update!(active: false)

      expect { draft.submit!(user: author) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(draft.errors.where(:units).map(&:message)).to eq(['Unit 1 Laundry is retired'])
      expect(stored['status']).to eq('draft')
    end

    it 'requires the required housing attributes' do
      rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
      create(:housing_attribute_required_rule, definition: rent, match_route_ids: [program.match_route_id])

      expect { draft.submit!(user: author) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(draft.errors.where(:units).map(&:message)).to eq(['Unit 1 Rent is required'])
    end

    it 'refuses a closed sub-program on the sub-program field' do
      sub_program.update!(closed: true)

      expect { draft.submit!(user: author) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(draft.errors.attribute_names).to eq([:sub_program_id])
      expect(stored['status']).to eq('draft')
    end

    it "refuses another program's sub-program on the sub-program field" do
      other = create(:sub_program, program: create(:program), program_type: 'Project-Based', building: create(:building))
      draft.update!(draft_data: draft.draft_data.merge('sub_program_id' => other.id))

      expect { draft.submit!(user: author) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(draft.errors.attribute_names).to eq([:sub_program_id])
      expect(stored['status']).to eq('draft')
    end

    it 'refuses a program the author can no longer access on the program field' do
      outsider = user_with(can_add_vacancies: true)
      record = draft_with(user: outsider)

      expect { record.submit!(user: outsider) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(record.errors.attribute_names).to eq([:program_id])
      expect(stored(record)['status']).to eq('draft')
    end

    it 'does not apply the program check to a later save by someone without access' do
      draft.submit!(user: author)
      sub_program.update!(closed: true)

      expect(draft.save).to be(true)
    end

    describe 'stale copies of a draft submitted meanwhile' do
      let!(:stale) { described_class.find(draft.id) }

      before { described_class.find(draft.id).submit!(user: author) }

      {
        'save it' => ->(vs, user) { vs.save_edit!(user: user, draft_data: vs.draft_data.merge('notes' => 'stale')) },
        'submit it again' => ->(vs, user) { vs.submit!(user: user) },
        'discard it' => ->(vs, user) { vs.discard!(user: user) },
      }.each do |action, run|
        it "refuses to #{action}" do
          before = stored

          expect { run.call(stale, author) }.to raise_error(described_class::InvalidTransition)
          expect(stored).to eq(before)
          expect(draft.vacancy_submission_notes.reload.map(&:body)).to eq(['Initial submission.'])
        end
      end
    end

    it 'requires the required housing attributes to resubmit' do
      returned = create(:vacancy_submission, :changes_requested, user: author, the_program: program, the_sub_program: sub_program)
      rent = create(:housing_attribute_definition, :applies_everywhere, :free_text, name: 'Rent')
      create(:housing_attribute_required_rule, definition: rent, match_route_ids: [program.match_route_id])

      expect { returned.resubmit!(user: author) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(returned.errors.where(:units).map(&:message)).to eq(['Unit 1 Rent is required'])
      expect(stored(returned)['status']).to eq('return_changes_requested')
    end

    it 'selects the row for update when it changes status' do
      record = draft
      statements = []
      collect = ->(*, payload) { statements << payload[:sql] }

      ActiveSupport::Notifications.subscribed(collect, 'sql.active_record') { record.discard!(user: author) }

      expect(statements).to include(a_string_matching(/\ASELECT .+ FROM "vacancy_submissions" .+ FOR UPDATE/))
    end

    it 'discards by soft deleting, adding no note' do
      draft.discard!(user: author)

      expect(described_class.with_deleted.find(draft.id)).to be_deleted
      expect(VacancySubmissionNote.where(vacancy_submission_id: draft.id)).to be_empty
    end

    it 'refuses a discard by someone other than the author' do
      before = stored

      expect { draft.discard!(user: user_with(can_add_vacancies: true)) }.to raise_error(described_class::InvalidTransition)
      expect(stored).to eq(before)
    end

    it 'falls back to created_at for a submitted row with no submitted_at, not for a draft' do
      submitted = create(:vacancy_submission, submitted_at: nil, created_at: 3.days.ago)

      expect(submitted.reload.submitted_at).to eq(submitted.created_at)
      expect(draft.reload.submitted_at).to be_nil
    end

    it 'does not count a draft or a deleted submission as holding a housing attribute' do
      heating = create(:housing_attribute_definition, :with_values, name: 'Heating')
      pairs = heating.definition_values.map { |value| { 'definition_id' => heating.id, 'definition_value_id' => value.id } }
      hold = ->(record) { record.update_column(:draft_data, record.draft_data.merge('units' => [{ 'uid' => 'u1', 'housing_attributes' => pairs }])) }
      deleted = create(:vacancy_submission)
      [draft, deleted].each(&hold)
      deleted.destroy

      expect(described_class.holding_housing_attribute_definition(heating.id)).to be_empty
      expect(described_class.holding_multiple_housing_attribute_values(heating.id)).to be_empty
      expect(described_class.housing_attribute_definition_counts).to eq({})
      expect(HousingAttributeDefinitions::Usage.new(heating).entries).to be_empty
      expect(heating.destroy).to be_truthy
    end

    [:awaiting_approval, :archived].each do |state|
      it "counts an #{state} submission as holding a housing attribute" do
        laundry = create(:housing_attribute_definition, :with_values, name: 'Laundry')
        record = state == :archived ? create(:vacancy_submission, :archived) : create(:vacancy_submission)
        pairs = laundry.definition_values.first(2).map { |value| { 'definition_id' => laundry.id, 'definition_value_id' => value.id } }
        record.update_column(:draft_data, record.draft_data.merge('units' => [{ 'housing_attributes' => pairs }]))

        expect(described_class.holding_housing_attribute_definition(laundry.id)).to contain_exactly(record)
        expect(described_class.holding_multiple_housing_attribute_values(laundry.id)).to contain_exactly(record)
        expect(described_class.housing_attribute_definition_counts).to eq(laundry.id => 1)
        expect(laundry).to be_in_use
      end
    end
  end
end
