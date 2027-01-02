###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sub-program default contacts', type: :request do
  def user_with(**permissions)
    create(:user).tap { |u| u.roles << create(:role, **permissions) }
  end

  let(:route) { MatchRoutes::Default.first.tap { |r| r.update!(contacts_editable_by_hsa: false) } }
  let(:program) { create(:program, match_route: route) }
  let(:sub_program) { create(:sub_program, program: program, program_type: 'Project-Based', building: create(:building)) }

  let(:program_editor) { user_with(can_view_programs: true, can_edit_programs: true) }
  let(:contact_editor) { user_with(can_view_programs: true, can_edit_programs: true, can_edit_match_contacts: true) }

  let(:stored_do) { create(:contact) }
  let(:stored_shelter) { create(:contact) }
  let(:stored_hsa) { create(:contact) }
  let(:new_contact) { create(:contact) }

  let!(:do_row) { add_row(:do, stored_do) }
  let!(:shelter_row) { add_row(:shelter_agency, stored_shelter) }
  let!(:hsa_row) { add_row(:housing_subsidy_admin, stored_hsa) }

  def add_row(type, contact)
    SubProgramContact.create!(sub_program: sub_program, contact: contact, type => true)
  end

  def rows(type)
    SubProgramContact.where(sub_program_id: sub_program.id, type => true).pluck(:contact_id)
  end

  # Every contact form on the page saves by remote request, posting the pickers the user can edit.
  def save_contacts(ids_by_type, program_id: program.id)
    params = ids_by_type.to_h { |type, contacts| ["#{type}_contact_ids", contacts.map { |c| c.id.to_s }] }
    patch program_sub_program_contacts_path(program_id, sub_program), params: { program_contacts: params }, xhr: true
  end

  # The contacts the edit page posts for a user who can edit every picker.
  def all_stored
    { shelter_agency: [stored_shelter], housing_subsidy_admin: [stored_hsa], do: [stored_do] }
  end

  it 'redirects to the edit page with a notice and saves the posted contacts without a remote request' do
    sign_in contact_editor
    params = { shelter_agency_contact_ids: [stored_shelter.id.to_s], housing_subsidy_admin_contact_ids: [stored_hsa.id.to_s], do_contact_ids: [new_contact.id.to_s] }

    patch program_sub_program_contacts_path(program.id, sub_program), params: { program_contacts: params }

    expect(response).to redirect_to(edit_program_sub_program_contacts_path(program, sub_program))
    expect(flash[:notice]).to eq('Contacts updated')
    expect(rows(:do)).to contain_exactly(new_contact.id)
    expect(rows(:shelter_agency)).to contain_exactly(stored_shelter.id)
    expect(rows(:housing_subsidy_admin)).to contain_exactly(stored_hsa.id)
  end

  describe 'setting Development Officer contacts' do
    it 'keeps the stored contacts when an editor without the contact permission adds themselves' do
      sign_in program_editor

      save_contacts({ do: [program_editor.contact] })

      expect(response).to have_http_status(:ok)
      expect(rows(:do)).to contain_exactly(stored_do.id)
    end

    it 'adds the editor who has the contact permission' do
      program_editor.roles << create(:role, can_edit_match_contacts: true)
      sign_in program_editor

      save_contacts(all_stored.merge(do: [stored_do, program_editor.contact]))

      expect(response).to have_http_status(:ok)
      expect(rows(:do)).to contain_exactly(stored_do.id, program_editor.contact.id)
    end

    it 'saves only the posted contacts that exist' do
      sign_in contact_editor
      unused_id = Contact.with_deleted.maximum(:id).to_i + 1_000

      save_contacts(all_stored.merge(do: [new_contact, Contact.new(id: unused_id)]))

      expect(response).to have_http_status(:ok)
      expect(rows(:do)).to contain_exactly(new_contact.id)
    end

    it 'adds one row for a contact id posted twice' do
      sign_in contact_editor

      save_contacts(all_stored.merge(do: [new_contact, new_contact]))

      expect(rows(:do)).to contain_exactly(new_contact.id)
    end

    it 'removes the last Development Officer for an editor with the contact permission' do
      sign_in contact_editor

      save_contacts(all_stored.except(:do))

      expect(rows(:do)).to be_empty
      expect(rows(:shelter_agency)).to contain_exactly(stored_shelter.id)
      expect(rows(:housing_subsidy_admin)).to contain_exactly(stored_hsa.id)
    end
  end

  describe 'permission to edit the sub-program' do
    let(:editor) { user_with(can_view_assigned_programs: true, can_edit_assigned_programs: true, can_edit_match_contacts: true) }

    def expect_refused
      expect(response).to redirect_to(root_path)
      expect(rows(:do)).to contain_exactly(stored_do.id)
      expect(rows(:shelter_agency)).to contain_exactly(stored_shelter.id)
      expect(rows(:housing_subsidy_admin)).to contain_exactly(stored_hsa.id)
    end

    it 'changes nothing for a user with the contact permission and no program edit permission' do
      viewer = user_with(can_view_programs: true, can_edit_match_contacts: true)
      sign_in viewer

      save_contacts({ do: [viewer.contact] })

      expect_refused
    end

    it 'changes nothing for an assigned-program editor whose agency can only view the program' do
      EntityViewPermission.create!(entity: program, agency: editor.agency, editable: false)
      sign_in editor

      save_contacts({ do: [editor.contact] })

      expect_refused
    end

    it 'saves for an assigned-program editor whose agency can edit the program' do
      EntityViewPermission.create!(entity: program, agency: editor.agency, editable: true)
      sign_in editor

      save_contacts(all_stored.merge(do: [stored_do, editor.contact]))

      expect(rows(:do)).to contain_exactly(stored_do.id, editor.contact.id)
    end
  end

  describe 'rows of a type the editor cannot edit' do
    before do
      route.update!(contacts_editable_by_hsa: true)
      sign_in program_editor
    end

    it 'keeps one added while the save is in progress' do
      allow(SubProgramContacts).to receive(:new).and_wrap_original do |original, **attributes|
        original.call(**attributes).tap { add_row(:do, new_contact) }
      end

      save_contacts({ housing_subsidy_admin: [stored_hsa] })

      expect(rows(:do)).to contain_exactly(stored_do.id, new_contact.id)
    end

    it 'keeps that type on a row that also holds an editable one being removed' do
      hsa_row.update!(do: true)

      save_contacts({})

      expect(rows(:housing_subsidy_admin)).to be_empty
      expect(rows(:do)).to contain_exactly(stored_do.id, stored_hsa.id)
    end
  end

  describe 'on a route where the housing subsidy administrator picker is editable' do
    before do
      route.update!(contacts_editable_by_hsa: true)
      sign_in program_editor
    end

    it 'replaces those contacts and leaves the rows of every other type in place' do
      save_contacts({ housing_subsidy_admin: [new_contact] })

      expect(rows(:housing_subsidy_admin)).to contain_exactly(new_contact.id)
      expect(SubProgramContact.where(id: [do_row.id, shelter_row.id]).count).to eq(2)
      expect(rows(:do)).to contain_exactly(stored_do.id)
    end

    it 'removes the last housing subsidy administrator' do
      save_contacts({})

      expect(rows(:housing_subsidy_admin)).to be_empty
      expect(rows(:do)).to contain_exactly(stored_do.id)
      expect(rows(:shelter_agency)).to contain_exactly(stored_shelter.id)
    end

    it 'keeps the other types when their ids are posted anyway' do
      save_contacts({ housing_subsidy_admin: [stored_hsa], shelter_agency: [new_contact], do: [new_contact] })

      expect(rows(:shelter_agency)).to contain_exactly(stored_shelter.id)
      expect(rows(:do)).to contain_exactly(stored_do.id)
    end
  end

  describe 'on a route where that picker is read-only' do
    before { sign_in program_editor }

    it 'keeps the housing subsidy administrators an editor without the contact permission posts' do
      save_contacts({ housing_subsidy_admin: [new_contact] })

      expect(rows(:housing_subsidy_admin)).to contain_exactly(stored_hsa.id)
    end

    it "takes the route from the sub-program, not from the program in the request's path" do
      other_route = MatchRoutes::Base.where.not(id: route.id).first
      other_route.update!(contacts_editable_by_hsa: true)
      other_program = create(:program, match_route: other_route)

      save_contacts({ housing_subsidy_admin: [new_contact] }, program_id: other_program.id)

      expect(rows(:housing_subsidy_admin)).to contain_exactly(stored_hsa.id)
    end
  end

  it 'removes nothing when adding a contact fails' do
    sign_in contact_editor
    allow_any_instance_of(SubProgramContact).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)

    save_contacts(all_stored.merge(do: [new_contact]))

    expect(response).to have_http_status(:unprocessable_entity)
    expect(SubProgramContact.where(sub_program_id: sub_program.id).ids).to contain_exactly(do_row.id, shelter_row.id, hsa_row.id)
  end

  describe 'edit history' do
    around do |example|
      PaperTrail.enabled = true
      example.run
    ensure
      PaperTrail.enabled = false
    end

    def versions
      PaperTrail::Version.where(item_type: 'SubProgramContact').where('id > ?', @last_version_id)
    end

    before do
      sign_in contact_editor
      @last_version_id = PaperTrail::Version.maximum(:id).to_i
    end

    it 'records who added a contact, with nothing for the unchanged ones' do
      save_contacts(all_stored.merge(do: [stored_do, new_contact]))

      added = SubProgramContact.find_by!(contact_id: new_contact.id)
      expect(versions.pluck(:event, :item_id, :whodunnit)).to contain_exactly(['create', added.id, contact_editor.id.to_s])
    end

    it 'records who removed a contact' do
      save_contacts(all_stored.except(:do))

      expect(versions.pluck(:event, :item_id, :whodunnit)).to contain_exactly(['destroy', do_row.id, contact_editor.id.to_s])
    end
  end
end
