###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MatchDecisionReasons::Base, type: :model do
  describe 'renaming' do
    it 'rejects a new name for a reason that application code looks up by name' do
      reason = create(:match_decision_reason, name: 'Vacancy filled by other client')

      expect(reason.update(name: 'Unit filled')).to be(false)
      expect(reason.errors[:name]).to contain_exactly('cannot be changed because the application looks up this reason by name')
      expect(reason.reload.name).to eq('Vacancy filled by other client')
    end

    it 'rejects a new name for a reason offered as a not-working-with-client choice' do
      reason = create(:match_decision_reason, name: 'Hospitalized')

      expect(reason.update(name: 'In hospital')).to be(false)
      expect(reason.reload.name).to eq('Hospitalized')
    end

    it 'locks every name offered as a not-working-with-client choice' do
      decision = MatchDecisions::MatchRecommendationShelterAgency.new

      expect(described_class::LOCKED_NAMES).to include(*decision.step_not_working_with_client_reasons)
    end

    it 'allows other attribute changes on a reason with a locked name' do
      reason = create(:match_decision_reason, name: 'Vacancy filled by other client', active: true)

      expect(reason.update(active: false)).to be(true)
      expect(reason.reload.active).to be(false)
    end

    it 'allows renaming a reason that application code does not look up by name' do
      reason = create(:match_decision_reason, name: 'Client Deceased')

      expect(reason.update(name: 'Client deceased')).to be(true)
      expect(reason.reload.name).to eq('Client deceased')
    end
  end

  describe '#name_locked?' do
    it 'is true for a saved reason with each name the application looks up' do
      described_class::LOCKED_NAMES.each do |name|
        expect(create(:match_decision_reason, name: name).name_locked?).to be(true)
      end
    end

    it 'is false for a saved reason with any other name' do
      expect(create(:match_decision_reason, name: 'Client Deceased').name_locked?).to be(false)
    end

    it 'is false for a new record given a locked name' do
      expect(described_class.new(name: 'Other').name_locked?).to be(false)
    end

    it 'checks the saved name, not an unsaved edit' do
      reason = create(:match_decision_reason, name: 'Other')
      reason.name = 'Something else'

      expect(reason.name_locked?).to be(true)
    end
  end
end
