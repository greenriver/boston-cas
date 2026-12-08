###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CasSeeds::MatchDecisionReasons do
  describe '#run!' do
    it 'creates catalog reasons from db/seeds/match_decision_reasons.csv with their referral_result' do
      described_class.new.run!

      other = MatchDecisionReasons::Base.find_by(name: 'Other')
      cori = MatchDecisionReasons::Base.find_by(name: 'CORI')

      expect(other).to be_present
      expect(other.referral_result).to be_nil
      expect(cori.referral_result).to eq(MatchDecisionReasons::Base::PROVIDER_REJECTED)
    end

    it 'maps CLIENT_REJECTED reasons correctly' do
      described_class.new.run!

      client_deceased = MatchDecisionReasons::Base.find_by(name: 'Client deceased')

      expect(client_deceased.referral_result).to eq(MatchDecisionReasons::Base::CLIENT_REJECTED)
    end

    it 'rolls back every reason when seeding fails partway, so the next run seeds them all' do
      allow(MatchDecisionReasons::Base).to receive(:where).and_call_original
      allow(MatchDecisionReasons::Base).to receive(:where).with(name: 'CORI').and_raise(ActiveRecord::RecordInvalid)

      expect { described_class.new.run! }.to raise_error(ActiveRecord::RecordInvalid)
      expect(MatchDecisionReasons::Base.with_deleted.count).to eq(0)

      allow(MatchDecisionReasons::Base).to receive(:where).and_call_original
      described_class.new.run!

      expect(MatchDecisionReasons::Base.find_by(name: 'CORI')).to be_present
    end

    it 'does not re-create a seeded reason that an admin renamed' do
      described_class.new.run!
      MatchDecisionReasons::Base.find_by!(name: 'Unwilling to live in SRO').update!(name: 'Unwilling or cannot live in Single Room Occupancy (SRO)')

      described_class.new.run!

      expect(MatchDecisionReasons::Base.with_deleted.where(name: 'Unwilling to live in SRO')).to be_empty
    end

    it 'seeds nothing when the only existing reason is soft-deleted' do
      create(:match_decision_reason, name: 'Admin-created reason').destroy

      described_class.new.run!

      expect(MatchDecisionReasons::Base.with_deleted.pluck(:name)).to contain_exactly('Admin-created reason')
    end
  end
end
