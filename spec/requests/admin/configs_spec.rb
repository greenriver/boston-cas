###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin::Configs', type: :request do
  let(:role) { create(:admin_role, can_manage_config: true) }
  let(:user) { create(:user) }
  let!(:config) do
    Config.where(id: 1).first_or_create.tap { |c| c.update!(include_client_name_in_notifications: true) }
  end

  before do
    user.roles << role
    sign_in user
  end

  def turn_client_names_off
    patch admin_configs_path, params: { config: { include_client_name_in_notifications: '0' } }
  end

  describe 'PATCH update' do
    it 'turns client names in match notifications off' do
      turn_client_names_off

      expect(config.reload.include_client_name_in_notifications).to be(false)
    end

    context 'as a user without can_manage_config' do
      let(:role) { create(:admin_role, can_manage_config: false) }

      it 'leaves the setting on' do
        turn_client_names_off

        expect(config.reload.include_client_name_in_notifications).to be(true)
      end
    end

    describe 'history' do
      around do |example|
        was_enabled = PaperTrail.enabled?
        PaperTrail.enabled = true
        example.run
      ensure
        PaperTrail.enabled = was_enabled
      end

      it 'records who turned client names off, with the value before and after' do
        expect { turn_client_names_off }.to change { PaperTrail::Version.where(item_type: 'Config', item_id: config.id).count }.by(1)

        version = PaperTrail::Version.where(item_type: 'Config', item_id: config.id).order(:id).last
        expect(version.whodunnit).to eq(user.id.to_s)
        expect(version.user_id).to eq(user.id)
        expect(version.reify.include_client_name_in_notifications).to be(true)
        expect(config.reload.include_client_name_in_notifications).to be(false)
      end
    end
  end

  describe 'GET index' do
    it 'offers the client name setting' do
      get admin_configs_path

      expect(response.body).to include('config[include_client_name_in_notifications]')
      expect(response.body).to include('Include client names in match notifications')
    end
  end
end
