###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HousingAttributes::Apply do
  let(:building) { create(:building) }
  let(:unit) { create(:unit, building: building) }
  let(:utilities) { create(:housing_attribute_definition, :with_values, :allow_multiple, name: 'Utilities') }
  let(:parking) { create(:housing_attribute_definition, :with_values, name: 'Parking') }
  let(:laundry) { create(:housing_attribute_definition, name: 'Laundry') }
  let(:one) { utilities.definition_values.find_by!(value: 'One') }
  let(:two) { utilities.definition_values.find_by!(value: 'Two') }

  def apply(definition, value_ids = [], **options)
    described_class.new(housingable: unit, definition: definition, value_ids: value_ids, **options)
  end

  describe 'free text' do
    let(:rent) { create(:housing_attribute_definition, :free_text, name: 'Rent') }

    it 'creates one row holding the stripped text' do
      expect(apply(rent, text_value: "  $1,200 \n").call).to be(true)
      expect(unit.housing_attributes.pluck(:definition_id, :definition_value_id, :text_value)).to eq([[rent.id, nil, '$1,200']])
    end

    it 'updates the held row in place and records the change' do
      PaperTrail.enabled = true
      PaperTrail.request(enabled: true) do
        row = create(:housing_attribute, housingable: unit, definition: rent, text_value: '$1,200')

        expect(apply(rent, text_value: '$1,300').call).to be(true)
        expect(unit.housing_attributes.pluck(:id, :text_value)).to eq([[row.id, '$1,300']])
        version = row.versions.last
        expect([version.event, version.reify.text_value]).to eq(['update', '$1,200'])
      end
    ensure
      PaperTrail.enabled = false
    end

    it 'rejects blank or over-long text and value ids, and saves nothing' do
      expect(apply(rent, text_value: ' ').tap(&:call).errors).to eq(['Rent needs text'])
      expect(apply(rent, text_value: 'a' * 256).tap(&:call).errors).to eq(['Rent text is too long (maximum is 255 characters)'])
      expect(apply(rent, [one.id], text_value: 'x').tap(&:call).errors).to eq(['Rent does not take values'])
      expect(unit.housing_attributes).to be_empty
    end

    it 'rejects text on list and value-less attributes' do
      expect(apply(laundry, text_value: 'x').tap(&:call).errors).to eq(['Laundry does not take text'])
      expect(apply(utilities, [one.id], text_value: 'x').tap(&:call).errors).to eq(['Utilities does not take text'])
      expect(unit.housing_attributes).to be_empty
    end
  end

  describe '#call' do
    context 'when the first insert hits a real duplicate' do
      let(:service) { apply(utilities, [two.id], enforce_active: false) }
      let(:held_value_ids_calls) { [] }

      before do
        create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
        create(:housing_attribute, housingable: unit, definition: utilities, definition_value: two)
        # The first sync sees no held values, so create! of Two violates the real unique index.
        allow(service).to receive(:held_value_ids).and_wrap_original do |original|
          held_value_ids_calls << :held_value_ids
          held_value_ids_calls.size == 1 ? [] : original.call
        end
      end

      it 'redoes a rolled-back removal and skips the existing row when a real duplicate add is retried' do
        expect(service.call).to be(true)

        expect(service.errors).to be_empty
        expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
        expect(HousingAttribute.only_deleted.where(definition_value: one).count).to eq(1)
        expect(held_value_ids_calls.size).to eq(2)
      end

      it 'recovers from a real duplicate add when called inside an open transaction' do
        result = nil
        ActiveRecord::Base.transaction { result = service.call }

        expect(result).to be(true)
        expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
        expect(HousingAttribute.where(definition: utilities).count).to eq(1)
        expect(HousingAttribute.only_deleted.where(definition_value: one).count).to eq(1)
      end
    end

    it 'reports a generic error, not database text, when duplicates keep failing' do
      allow_any_instance_of(HousingAttribute).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique, 'PG::UniqueViolation: idx_housing_attributes')

      service = apply(utilities, [one.id])

      expect(service.call).to be(false)
      expect(service.errors.join).not_to match(/PG::|idx_|unique/i)
      expect(service.errors).to eq(['Utilities could not be saved. Please try again.'])
    end

    it 'adds new values and removes unselected ones for a valued definition' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      service = apply(utilities, [two.id])

      expect(service.call).to be(true)
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
    end

    it 'ignores blank ids posted by a multi-select' do
      expect(apply(utilities, ['', one.id.to_s]).call).to be(true)
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
    end

    it 'keeps a held inactive value and rejects a newly added inactive value' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      one.update!(active: false)
      two.update!(active: false)

      service = apply(utilities, [one.id, two.id])

      expect(service.call).to be(false)
      expect(service.errors).to eq(['Two is retired'])
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
    end

    it 'accepts a newly added inactive value when enforce_active is false' do
      two.update!(active: false)

      expect(apply(utilities, [two.id], enforce_active: false).call).to be(true)
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
    end

    it 'rejects a newly added inactive definition but keeps a held one' do
      laundry.update!(active: false)
      service = apply(laundry)
      expect(service.call).to be(false)
      expect(service.errors).to eq(['Laundry is retired'])

      create(:housing_attribute, housingable: unit, definition: laundry)
      expect(apply(laundry).call).to be(true)
      expect(unit.housing_attributes.reload.count).to eq(1)
    end

    it 'rejects a value id from another definition' do
      other_value = parking.definition_values.first

      service = apply(utilities, [other_value.id])

      expect(service.call).to be(false)
      expect(service.errors).to eq(['Value does not belong to Utilities'])
      expect(unit.housing_attributes.reload).to be_empty
    end

    it 'rejects an empty value list for a valued definition and leaves held rows alone' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)

      service = apply(utilities, [])

      expect(service.call).to be(false)
      expect(service.errors).to eq(['Choose at least one value'])
      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
    end

    it 'rejects a second value for a single-value list and keeps the held one' do
      values = parking.definition_values.order(:sort_order).to_a
      create(:housing_attribute, housingable: unit, definition: parking, definition_value: values.first)

      service = apply(parking, values.map(&:id))

      expect(service.call).to be(false)
      expect(service.errors).to eq(['Parking takes only one value'])
      expect(unit.housing_attributes.reload.map { _1.definition_value.value }).to contain_exactly('One')
    end

    it 'swaps the held value of a single-value list' do
      first, second = parking.definition_values.order(:sort_order).to_a
      create(:housing_attribute, housingable: unit, definition: parking, definition_value: first)

      expect(apply(parking, [second.id]).call).to be(true)
      expect(unit.housing_attributes.reload.map { _1.definition_value.value }).to contain_exactly('Two')
    end

    it 'rejects values for a value-less definition' do
      service = apply(laundry, [one.id])

      expect(service.call).to be(false)
      expect(service.errors).to eq(['Laundry does not take values'])
      expect(unit.housing_attributes.reload).to be_empty
    end

    it 'creates a single row for a value-less definition and is idempotent' do
      2.times { expect(apply(laundry).call).to be(true) }

      expect(unit.housing_attributes.reload.where(definition: laundry).count).to eq(1)
    end

    it 'does not touch rows another unit holds for the same definition' do
      other_unit = create(:unit, building: building, name: 'Other unit')
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: other_unit, definition: utilities, definition_value: one)

      expect(apply(utilities, [two.id]).call).to be(true)

      expect(unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('Two')
      expect(other_unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
    end

    it 'does not touch rows of other definitions' do
      create(:housing_attribute, housingable: unit, definition: laundry)

      apply(utilities, [one.id]).call

      expect(unit.housing_attributes.reload.map { _1.definition.name }).to contain_exactly('Laundry', 'Utilities')
    end
  end

  describe '#call!' do
    it 'raises an error naming the attribute and creates nothing when invalid' do
      expect { apply(utilities, []).call! }.to raise_error(HousingAttributes::Apply::Invalid, 'Utilities: Choose at least one value')
      expect(unit.housing_attributes.reload).to be_empty
    end

    it 'returns true when valid' do
      expect(apply(utilities, [one.id]).call!).to be(true)
    end
  end

  describe '.remove' do
    it 'soft-deletes every row for the definition and leaves others' do
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: two)
      create(:housing_attribute, housingable: unit, definition: laundry)

      described_class.remove(housingable: unit, definition: utilities)

      expect(unit.housing_attributes.reload.map { _1.definition.name }).to contain_exactly('Laundry')
      expect(HousingAttribute.only_deleted.where(definition: utilities).count).to eq(2)
    end

    it 'leaves rows another unit holds for the same definition' do
      other_unit = create(:unit, building: building, name: 'Other unit')
      create(:housing_attribute, housingable: unit, definition: utilities, definition_value: one)
      create(:housing_attribute, housingable: other_unit, definition: utilities, definition_value: one)

      described_class.remove(housingable: unit, definition: utilities)

      expect(unit.housing_attributes.reload).to be_empty
      expect(other_unit.housing_attributes.reload.map { _1.definition_value&.value }).to contain_exactly('One')
    end
  end
end
