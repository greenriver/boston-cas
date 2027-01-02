###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Client default contacts', type: :request do
  let!(:client) { create :client }
  let!(:existing_contact) { create :contact }
  let!(:existing_join) { ClientContact.create!(client: client, contact: existing_contact, shelter_agency: true) }
  let(:user) { create :user }
  let(:replacement_params) do
    { client_contacts: { shelter_agency_contact_ids: [user.contact.id.to_s] } }
  end

  let(:editable_field_marker) { 'data-input-name="client_contacts[shelter_agency_contact_ids][]"' }

  def shelter_agency_contact_ids
    ClientContact.where(client_id: client.id, shelter_agency: true).distinct.pluck(:contact_id)
  end

  before(:each) { sign_in user }

  context 'when the user has no client permissions' do
    it 'returns 404 for the edit page' do
      get edit_client_contacts_path(client)

      expect(response).to have_http_status(:not_found)
    end

    it 'returns 404 for update and keeps the existing default contacts' do
      patch client_contacts_path(client), params: replacement_params, xhr: true

      expect(response).to have_http_status(:not_found)
      expect(shelter_agency_contact_ids).to contain_exactly(existing_contact.id)
    end
  end

  context 'when the user can view the client but cannot edit match contacts' do
    before(:each) { user.roles << create(:role, can_view_all_clients: true) }

    it 'renders the read-only edit page with the existing contact' do
      get edit_client_contacts_path(client)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(existing_contact.email)
      expect(response.body).not_to include(editable_field_marker)
    end

    it 'redirects update to root and keeps the existing default contacts' do
      patch client_contacts_path(client), params: replacement_params

      expect(response).to redirect_to(root_path)
      expect(shelter_agency_contact_ids).to contain_exactly(existing_contact.id)
    end

    it 'returns 403 for a modal form update and keeps the existing default contacts' do
      patch client_contacts_path(client), params: replacement_params, xhr: true

      expect(response).to have_http_status(:forbidden)
      expect(shelter_agency_contact_ids).to contain_exactly(existing_contact.id)
    end
  end

  context 'when the user can edit match contacts but cannot edit the client' do
    before(:each) { user.roles << create(:role, can_view_all_clients: true, can_edit_match_contacts: true) }

    it 'returns 403 for a modal form update and keeps the existing default contacts' do
      patch client_contacts_path(client), params: replacement_params, xhr: true

      expect(response).to have_http_status(:forbidden)
      expect(shelter_agency_contact_ids).to contain_exactly(existing_contact.id)
    end
  end

  context 'when the user can edit all clients but cannot edit match contacts' do
    before(:each) { user.roles << create(:role, can_edit_all_clients: true) }

    it 'renders editable contact fields on the edit page' do
      get edit_client_contacts_path(client)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(editable_field_marker)
    end

    it 'replaces the default contacts through the modal form' do
      patch client_contacts_path(client), params: replacement_params, xhr: true

      expect(response).to have_http_status(:ok)
      expect(shelter_agency_contact_ids).to contain_exactly(user.contact.id)
    end

    it 'replaces the default contacts through the full-page form and redirects to the client' do
      patch client_contacts_path(client), params: replacement_params

      expect(response).to redirect_to(client_path(client))
      expect(flash[:notice]).to eq('Default Client Contacts updated')
      expect(shelter_agency_contact_ids).to contain_exactly(user.contact.id)
    end
  end

  describe 'rows and edit history when contacts are saved' do
    let(:removed_contact) { create(:contact) }
    let(:added_contact) { create(:contact) }
    let!(:removed_join) { ClientContact.create!(client: client, contact: removed_contact, shelter_agency: true) }
    let!(:other_clients_join) { ClientContact.create!(client: create(:client), contact: removed_contact, shelter_agency: true) }

    before(:each) { user.roles << create(:role, can_edit_all_clients: true) }

    around do |example|
      PaperTrail.enabled = true
      example.run
    ensure
      PaperTrail.enabled = false
    end

    def save_contacts(ids_by_type)
      @last_version_id = PaperTrail::Version.maximum(:id).to_i
      params = ids_by_type.to_h { |type, ids| ["#{type}_contact_ids", ids.map(&:to_s)] }
      patch client_contacts_path(client), params: { client_contacts: params }, xhr: true
    end

    def versions
      PaperTrail::Version.where(item_type: 'ClientContact').where('id > ?', @last_version_id).pluck(:event, :item_id, :whodunnit)
    end

    def rows
      ClientContact.where(client_id: client.id).pluck(:id, :contact_id)
    end

    it 'keeps the row of a contact that stays, and records who removed and added the others' do
      save_contacts(shelter_agency: [existing_contact.id, added_contact.id])

      expect(response).to have_http_status(:ok)
      added_join = ClientContact.find_by!(client_id: client.id, contact_id: added_contact.id)
      expect(rows).to contain_exactly([existing_join.id, existing_contact.id], [added_join.id, added_contact.id])
      expect(removed_join.reload).to be_deleted
      expect(versions).to contain_exactly(
        ['destroy', removed_join.id, user.id.to_s],
        ['create', added_join.id, user.id.to_s],
      )
      expect(client.reload.shelter_agency_contacts).to contain_exactly(existing_contact, added_contact)
      expect(other_clients_join.reload).not_to be_deleted
    end

    it 'records nothing when nothing changed' do
      save_contacts(shelter_agency: [existing_contact.id, removed_contact.id])

      expect(rows).to contain_exactly([existing_join.id, existing_contact.id], [removed_join.id, removed_contact.id])
      expect(versions).to be_empty
    end

    it 'removes a contact from one type and keeps its row for another' do
      hsp_join = ClientContact.create!(client: client, contact: removed_contact, hsp: true)

      save_contacts(shelter_agency: [existing_contact.id], hsp: [removed_contact.id])

      expect(rows).to contain_exactly([existing_join.id, existing_contact.id], [hsp_join.id, removed_contact.id])
      expect(versions).to contain_exactly(['destroy', removed_join.id, user.id.to_s])
    end

    it 'leaves one row when a contact was stored twice for the same type' do
      ClientContact.create!(client: client, contact: existing_contact, shelter_agency: true)

      save_contacts(shelter_agency: [existing_contact.id, removed_contact.id])

      expect(rows).to contain_exactly([existing_join.id, existing_contact.id], [removed_join.id, removed_contact.id])
    end

    it 'removes one type from a row that holds two' do
      removed_join.update!(hsp: true)

      save_contacts(shelter_agency: [existing_contact.id, removed_contact.id])

      expect(client.reload.shelter_agency_contacts).to contain_exactly(existing_contact, removed_contact)
      expect(client.hsp_contacts).to be_empty
    end

    it 'saves the contacts of every type' do
      ids = ClientContact.contact_types.index_with { [create(:contact).id] }

      save_contacts(ids)

      stored = ids.to_h { |type, _| [type, ClientContact.where(client_id: client.id, type => true).pluck(:contact_id)] }
      expect(stored).to eq(ids)
    end

    it 'removes nothing when adding a contact fails' do
      allow_any_instance_of(ClientContact).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)

      save_contacts(shelter_agency: [existing_contact.id, added_contact.id])

      expect(response).to have_http_status(:unprocessable_entity)
      expect(rows).to contain_exactly([existing_join.id, existing_contact.id], [removed_join.id, removed_contact.id])
    end

    it 'ignores a contact id that does not exist and saves the rest' do
      save_contacts(shelter_agency: [existing_contact.id, added_contact.id, Contact.maximum(:id) + 1])

      expect(response).to have_http_status(:ok)
      expect(rows.map(&:last)).to contain_exactly(existing_contact.id, added_contact.id)
    end
  end
end
