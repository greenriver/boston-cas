###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe VacancySubmissions::DraftChanges do
  let(:pairs) { [{ 'definition_id' => 1, 'definition_value_id' => 2 }, { 'definition_id' => 3, 'definition_value_id' => nil, 'text_value' => 'x' }] }
  let(:data) do
    {
      'program_id' => 1,
      'sub_program_id' => 2,
      'is_voucher' => false,
      'units' => [{ 'uid' => 'u1', 'unit_number' => '1A', 'housing_attributes' => pairs }],
      'required_document_names' => ['ID Card'],
      'notes' => 'Call first',
    }
  end

  def sections(before, after)
    described_class.new(before, after).sections
  end

  describe '#sections' do
    it 'names each part of the form that differs' do
      after = {
        'program_id' => 4,
        'sub_program_id' => 5,
        'is_voucher' => true,
        'units' => [{ 'uid' => 'u1', 'name' => 'Voucher #1' }],
        'required_document_names' => [],
        'notes' => nil,
      }

      expect(sections(data, after)).to eq(['Program', 'Sub-Program', 'Unit Type', 'Vacancy', 'Required Documents', 'Notes'])
    end

    it 'names only the part that differs' do
      # No units: a change of voucher flag also changes how units compare.
      before = data.merge('units' => [])
      changes = {
        'program_id' => 4,
        'sub_program_id' => 5,
        'is_voucher' => true,
        'units' => [{ 'uid' => 'u1' }],
        'required_document_names' => [],
        'notes' => nil,
      }

      named = changes.to_h { |key, value| [key, sections(before, before.merge(key => value))] }

      expect(named).to eq(
        'program_id' => ['Program'],
        'sub_program_id' => ['Sub-Program'],
        'is_voucher' => ['Unit Type'],
        'units' => ['Vacancy'],
        'required_document_names' => ['Required Documents'],
        'notes' => ['Notes'],
      )
    end

    it 'names nothing for equal data' do
      expect(sections(data, data.deep_dup)).to eq([])
    end

    it "ignores the order of a unit's housing attribute pairs" do
      after = data.merge('units' => [data['units'].first.merge('housing_attributes' => pairs.reverse)])

      expect(sections(data, after)).to eq([])
    end

    it "names the vacancy when a unit's housing attribute pairs change" do
      after = data.merge('units' => [data['units'].first.merge('housing_attributes' => pairs.first(1))])

      expect(sections(data, after)).to eq(['Vacancy'])
    end

    it 'ignores the housing attributes of voucher units' do
      before = data.merge('is_voucher' => true)
      after = before.merge('units' => [before['units'].first.except('housing_attributes')])

      expect(sections(before, after)).to eq([])
    end
  end
end
