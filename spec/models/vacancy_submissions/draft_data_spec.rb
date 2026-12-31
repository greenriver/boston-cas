###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissions::DraftData do
  let(:program) { create(:program) }
  let(:building) { create(:building) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }
  let(:stored_requirement) { { 'rule_id' => '7', 'positive' => 'true', 'variable' => '' } }
  let(:stored_unit) { { 'uid' => 'u1', 'building_id' => building.id.to_s, 'unit_number' => '1A', 'requirements' => [stored_requirement] } }
  let(:submission) do
    record = create(:vacancy_submission, :draft, the_program: program, the_sub_program: sub_program)
    record.update!(draft_data: record.draft_data.merge('units' => [stored_unit], 'required_document_names' => ['ID Card']))
    record
  end

  def form_params(**fields)
    ActionController::Parameters.new(fields.deep_stringify_keys).permit!
  end

  def draft_data(params, to: sub_program, can_assign_requirements: false)
    described_class.new(params: params, submission: submission, sub_program: to, can_assign_requirements: can_assign_requirements)
  end

  describe '#to_h' do
    let(:posted_requirements) { { '0' => { rule_id: '9', positive: 'false', variable: '2' } } }
    let(:posted_unit) { { uid: 'u1', unit_number: '2B', requirements_attributes: posted_requirements } }

    it 'keeps the stored units and documents when their sections were not posted' do
      result = draft_data(form_params(notes: ' Call first ')).to_h

      expect(result.values_at('units', 'required_document_names', 'notes')).to eq([[stored_unit], ['ID Card'], 'Call first'])
    end

    it 'clears the units and documents of a section posted empty' do
      result = draft_data(form_params(units_posted: '1', required_documents_posted: '1')).to_h

      expect(result.values_at('units', 'required_document_names')).to eq([[], []])
    end

    context 'with another sub-program' do
      let(:other) { create(:sub_program, program: program, program_type: 'Project-Based', building: building) }

      [{ units_posted: '1' }, { required_documents_posted: '1' }].each do |markers|
        it "raises when only #{markers.keys.sole} is posted and the other section holds entries" do
          expect { draft_data(form_params(**markers), to: other).to_h }.to raise_error(described_class::SectionNotLoaded)
        end
      end

      it 'gives empty sections when neither is posted and none holds entries' do
        submission.update!(draft_data: submission.draft_data.merge('units' => [], 'required_document_names' => nil))

        result = draft_data(form_params, to: other).to_h

        expect(result.values_at('sub_program_id', 'units', 'required_document_names')).to eq([other.id, [], []])
      end
    end

    it 'ignores posted requirements and keeps the stored ones without the permission' do
      unit = draft_data(form_params(units: { '0' => posted_unit })).to_h['units'].sole

      expect(unit.values_at('unit_number', 'requirements')).to eq(['2B', [stored_requirement]])
      expect(unit).not_to have_key('requirements_attributes')
    end

    it 'stores the posted requirements with the permission' do
      unit = draft_data(form_params(units: { '0' => posted_unit }), can_assign_requirements: true).to_h['units'].sole

      expect(unit['requirements']).to eq([{ 'rule_id' => '9', 'positive' => 'false', 'variable' => '2' }])
      expect(unit).not_to have_key('requirements_attributes')
    end

    it 'stores none of the posted housing attribute id and text fields on a unit' do
      attribute_fields = {
        housing_attribute_definition_ids: ['1'],
        housing_attribute_value_ids: ['2'],
        housing_attribute_texts: { '3' => 'Corner unit' },
      }

      unit = draft_data(form_params(units: { '0' => posted_unit.merge(attribute_fields) })).to_h['units'].sole

      expect(unit.keys & attribute_fields.keys.map(&:to_s)).to eq([])
    end

    it 'gives the stored requirements of a uid posted twice to one unit only' do
      units = { '0' => { uid: 'u1' }, '1' => { uid: 'u1' } }

      result = draft_data(form_params(units: units)).to_h

      expect(result['units'].pluck('requirements')).to eq([[stored_requirement], []])
    end

    it 'gives no units when they are posted as an array' do
      result = draft_data(form_params(units: [{ unit_number: '9Z' }])).to_h

      expect(result['units']).to eq([])
    end

    it 'takes the program, route and voucher flag from the sub-program, not the posted values' do
      other = create(:sub_program, program: create(:program), program_type: 'Tenant-Based')
      posted = form_params(program_id: program.id.to_s, sub_program_id: sub_program.id.to_s, route: 'Posted route', is_voucher: false, units_posted: '1', required_documents_posted: '1')

      result = draft_data(posted, to: other).to_h

      expect(result.values_at('program_id', 'sub_program_id', 'route', 'is_voucher')).
        to eq([other.program_id, other.id, other.program.match_route.title, true])
    end

    it 'drops the stored voucher flag on a move to a project-based sub-program' do
      voucher = create(:sub_program, program: program, program_type: 'Tenant-Based')
      submission.update!(draft_data: submission.draft_data.merge('sub_program_id' => voucher.id, 'is_voucher' => true))

      expect(draft_data(form_params(units_posted: '1', required_documents_posted: '1')).to_h['is_voucher']).to eq(false)
    end

    it 'merges into the values stored when it is called, not when it is built' do
      builder = draft_data(form_params)
      newer = stored_unit.merge('unit_number' => '3C')
      submission.update!(draft_data: submission.draft_data.merge('units' => [newer]))

      expect(builder.to_h['units']).to eq([newer])
    end

    it 'refuses unfiltered unit params' do
      params = ActionController::Parameters.new('units' => { '0' => { 'uid' => 'u1', 'unit_id' => '5' } })

      expect { draft_data(params).to_h }.to raise_error(ActionController::UnfilteredParameters)
    end
  end
end
