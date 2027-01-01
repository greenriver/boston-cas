###
# Copyright 2016 - 2025 Green River Data Analysis, LLC
#
# License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
###

# frozen_string_literal: true

class VacancySubmission < ApplicationRecord
  # A status change or edit that the stored row no longer allows.
  class InvalidTransition < StandardError; end
  # The row was saved after the page the user acted from was rendered.
  class StaleVersion < InvalidTransition; end
  class InvalidReason < StandardError; end

  has_paper_trail
  acts_as_paranoid

  belongs_to :user, optional: true
  # No dependent option: notes are kept with a soft-deleted submission.
  has_many :vacancy_submission_notes

  store_accessor :draft_data,
                 :program_id, :sub_program_id, :route, :is_voucher, :units,
                 :required_document_names, :notes

  # Accessibility options captured by the Unit#elevator_accessible boolean rather
  # than a Requirement rule — both simply set elevator_accessible to true.
  ELEVATOR_ACCESSIBILITY_OPTIONS = ['Elevator to unit', 'Ground floor unit'].freeze

  # Accessibility checkboxes shown on the vacancy form. Wheelchair options map to
  # the Requirement rule they enforce; the elevator / ground-floor options map to
  # nil because they are captured by the Unit#elevator_accessible boolean
  # (see ELEVATOR_ACCESSIBILITY_OPTIONS) rather than a Requirement.
  #
  # It's unclear if the wheelchair requirements should always be enforced or if we
  # need a mechanism to mark them optional. For instance, someone who isn't a
  # wheelchair user can live comfortably in a wheelchair accessible building.
  ACCESSIBILITY_OPTIONS = {
    'Wheelchair accessible unit' => Rules::Wheelchair,
    'Wheelchair accessible building' => Rules::Wheelchair,
  }.merge(ELEVATOR_ACCESSIBILITY_OPTIONS.index_with { nil }).freeze

  MORE_THAN_FOUR_BEDROOMS = 'Other/More than four'

  # Rules::BedroomExact has no Studio option, so Studio matches as one bedroom.
  # Pathways assessments offer at most five bedrooms, so more than four matches as exactly five.
  # Keys are stored in draft units and read back at approval; change the wording shown to users
  # with a Translation for the key, not by renaming the key.
  BEDROOM_OPTIONS = {
    'SRO' => { rule_class: Rules::SroOk, variable: nil },
    'Studio' => { rule_class: Rules::BedroomExact, variable: 1 },
    'One bedroom' => { rule_class: Rules::BedroomExact, variable: 1 },
    'Two bedrooms' => { rule_class: Rules::BedroomExact, variable: 2 },
    'Three bedrooms' => { rule_class: Rules::BedroomExact, variable: 3 },
    'Four bedrooms' => { rule_class: Rules::BedroomExact, variable: 4 },
    MORE_THAN_FOUR_BEDROOMS => { rule_class: Rules::BedroomExact, variable: 5 },
  }.freeze

  # Stored in some drafts but not offered on the form.
  LEGACY_BEDROOM_OPTIONS = { 'Three or more bedrooms' => BEDROOM_OPTIONS['Three bedrooms'] }.freeze
  ALL_BEDROOM_OPTIONS = BEDROOM_OPTIONS.merge(LEGACY_BEDROOM_OPTIONS).freeze

  # Each AgeGreaterThan rule includes the age it names, so "Can't" 25 leaves 24 as the oldest.
  # Rules::Youth is not used for 18-24: it also matches clients flagged as youth at any age.
  AGE_LIMIT_OPTIONS = {
    'N/A' => [],
    '18-24' => [
      { rule_class: Rules::AgeGreaterThanEightteen, positive: true },
      { rule_class: Rules::AgeGreaterThanTwentyFive, positive: false },
    ],
    '50+' => [{ rule_class: Rules::AgeGreaterThanFifty, positive: true }],
    '55+' => [{ rule_class: Rules::AgeGreaterThanFiftyFive, positive: true }],
    '62+' => [{ rule_class: Rules::AgeGreaterThanSixtyTwo, positive: true }],
  }.freeze

  # Stored in some units but not offered on the form.
  LEGACY_AGE_LIMIT_OPTIONS = { '60+' => [{ rule_class: Rules::AgeGreaterThanSixty, positive: true }] }.freeze
  ALL_AGE_LIMIT_OPTIONS = AGE_LIMIT_OPTIONS.merge(LEGACY_AGE_LIMIT_OPTIONS).freeze

  STATUS_LABELS = {
    'draft' => 'Draft',
    'awaiting_approval' => 'Awaiting Approval',
    'return_changes_requested' => 'Return / Changes Requested',
    'active' => 'Active',
    'archived' => 'Archived',
  }.freeze
  STATUSES = STATUS_LABELS.keys.freeze
  # The statuses a submission can be archived from and restored to.
  SUBMITTED_STATUSES = ['awaiting_approval', 'return_changes_requested', 'active'].freeze
  REVIEW_QUEUE_STATUSES = ['awaiting_approval', 'return_changes_requested'].freeze
  MAX_ARCHIVE_REASON_LENGTH = 2_000
  # Each event and the statuses it is allowed from.
  TRANSITIONS = {
    submit: ['draft'],
    discard: ['draft'],
    edit: ['draft', 'return_changes_requested'],
    approve: ['awaiting_approval'],
    return_for_changes: ['awaiting_approval'],
    resubmit: ['return_changes_requested'],
    archive: SUBMITTED_STATUSES,
    restore: ['archived'],
    delete: [*SUBMITTED_STATUSES, 'archived'],
  }.freeze

  # Set on submitter saves; approval and return-for-changes leave it unset.
  attr_accessor :enforce_required_housing_attributes
  # Set while submit! saves, to check the user can still submit to the program and sub-program.
  attr_accessor :submitting_user

  before_validation :drop_voucher_housing_attributes

  validates :status, inclusion: { in: STATUSES }
  validate :required_draft_fields
  validate :submittable_program, if: :submitting_user

  scope :queue,     -> { where(status: REVIEW_QUEUE_STATUSES) }
  scope :by_status, ->(s) { where(status: s) }
  # Only the author sees a draft.
  scope :visible_by, ->(user) do
    own_or_submitted = arel_table[:status].not_eq('draft').or(arel_table[:user_id].eq(user.id))
    return where(own_or_submitted) if user.can_view_programs? || user.can_edit_programs?

    submitter_ids = user.can_review_vacancies? ? User.where(agency_id: user.agency_id).select(:id) : [user.id]
    where("(draft_data ->> 'program_id')::integer IN (?)", Program.visible_or_editable_by(user).select(:id)).
      or(where(user_id: submitter_ids)).
      where(own_or_submitted)
  end

  # The housing attribute scopes leave out drafts, so a draft never blocks an admin's change to
  # the catalog.

  scope :holding_housing_attribute_definition, ->(definition_id) do
    where.not(status: 'draft').where(<<~SQL.squish, definition_id)
      EXISTS (
        SELECT 1
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(draft_data -> 'units') = 'array' THEN draft_data -> 'units' ELSE '[]'::jsonb END) AS unit,
             jsonb_array_elements(CASE WHEN jsonb_typeof(unit -> 'housing_attributes') = 'array' THEN unit -> 'housing_attributes' ELSE '[]'::jsonb END) AS pair
        WHERE (pair ->> 'definition_id')::bigint = ?
      )
    SQL
  end

  scope :holding_multiple_housing_attribute_values, ->(definition_id) do
    where.not(status: 'draft').where(<<~SQL.squish, definition_id)
      EXISTS (
        SELECT 1
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(draft_data -> 'units') = 'array' THEN draft_data -> 'units' ELSE '[]'::jsonb END) AS unit
        WHERE (
          SELECT COUNT(DISTINCT pair ->> 'definition_value_id')
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(unit -> 'housing_attributes') = 'array' THEN unit -> 'housing_attributes' ELSE '[]'::jsonb END) AS pair
          WHERE (pair ->> 'definition_id')::bigint = ?
        ) > 1
      )
    SQL
  end

  def self.housing_attribute_definition_counts
    where.not(status: 'draft').joins(<<~SQL.squish).group(Arel.sql("(pair ->> 'definition_id')::bigint")).distinct.count('vacancy_submissions.id')
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(draft_data -> 'units') = 'array' THEN draft_data -> 'units' ELSE '[]'::jsonb END) AS unit
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(unit -> 'housing_attributes') = 'array' THEN unit -> 'housing_attributes' ELSE '[]'::jsonb END) AS pair
    SQL
  end

  def self.filtered(program_id:, status_filter:)
    scope = all
    scope = scope.where("draft_data ->> 'program_id' = ?", program_id.to_s) if program_id.present?
    case status_filter.to_s
    when 'queue', ''
      scope.queue
    when 'all'
      scope.where.not(status: 'archived')
    else
      scope.by_status(status_filter)
    end
  end

  def self.program_ids_in_use
    distinct.pluck(Arel.sql("(draft_data ->> 'program_id')::integer")).compact
  end

  def self.derive_route(sub_program)
    sub_program&.match_route&.title
  end

  # Approval creates a unit only for sub-program types with buildings.
  def self.derive_is_voucher(sub_program)
    sub_program.present? && !sub_program.has_buildings?
  end

  # Definitions (with group) and values the units' stored pairs point at, each indexed by id.
  # Soft-deleted ones are absent.
  def self.housing_attribute_lookup(units)
    pairs = Array(units).flat_map { |unit| Array(unit['housing_attributes']) }
    {
      definitions: HousingAttributeDefinition.where(id: pairs.map { |pair| pair['definition_id'] }.uniq).includes(:group).index_by(&:id),
      values: HousingAttributeDefinitionValue.where(id: pairs.filter_map { |pair| pair['definition_value_id'] }.uniq).index_by(&:id),
    }
  end

  def self.applicability_context(sub_program, building_id: nil)
    {
      'match_route_id' => sub_program&.program&.match_route_id&.to_s,
      'program_type' => sub_program&.program_type,
      'building_id' => building_id&.to_s,
    }
  end

  # Builds housing attribute pairs from the ids posted by the form. A value id
  # carries its own definition. Ids that no longer match a record are dropped.
  def self.normalize_housing_attributes(definition_ids:, value_ids:, texts: {})
    value_ids = integer_ids(value_ids)
    definition_ids = integer_ids(definition_ids)
    values = HousingAttributeDefinitionValue.where(id: value_ids).index_by(&:id)
    pairs = definition_ids.map { |id| { 'definition_id' => id, 'definition_value_id' => nil } }
    pairs += value_ids.filter_map do |id|
      values[id] && { 'definition_id' => values[id].definition_id, 'definition_value_id' => id }
    end
    pairs += text_pairs(texts)
    existing_housing_attribute_pairs(pairs)
  end

  # Blank text means the attribute is not on the unit. Entries that are not a String keyed by an
  # integer id are dropped.
  def self.text_pairs(texts)
    return [] unless texts.is_a?(Hash)

    texts.filter_map do |key, text|
      id = Integer(key, exception: false)
      next unless id && text.is_a?(String) && text.strip.present?

      { 'definition_id' => id, 'definition_value_id' => nil, 'text_value' => text.squish }
    end
  end
  private_class_method :text_pairs

  # Cleans the pairs built from posted ids and texts: integer ids, no duplicates, and nothing
  # that points at a definition or value that no longer exists.
  def self.existing_housing_attribute_pairs(pairs)
    pairs = pairs.filter_map do |pair|
      definition_id = Integer(pair['definition_id'], exception: false)
      next unless definition_id

      value_id = Integer(pair['definition_value_id'], exception: false) if pair['definition_value_id'].present?
      next if pair['definition_value_id'].present? && value_id.nil?

      text = pair['text_value']
      next if pair.key?('text_value') && !text.is_a?(String)

      cleaned = { 'definition_id' => definition_id, 'definition_value_id' => value_id }
      cleaned['text_value'] = text.squish if text.present?
      cleaned
    end.uniq
    pairs = single_text_pairs(pairs)
    definition_ids = HousingAttributeDefinition.where(id: pairs.map { |pair| pair['definition_id'] }).pluck(:id)
    value_ids = HousingAttributeDefinitionValue.where(id: pairs.filter_map { |pair| pair['definition_value_id'] }).pluck(:id)
    pairs.select do |pair|
      definition_ids.include?(pair['definition_id']) && (pair['definition_value_id'].nil? || value_ids.include?(pair['definition_value_id']))
    end
  end

  # One text pair per definition, and no bare pair beside it.
  def self.single_text_pairs(pairs)
    text_definition_ids = pairs.select { |pair| pair['text_value'] }.map { |pair| pair['definition_id'] }
    seen = []
    pairs.select do |pair|
      id = pair['definition_id']
      next true unless text_definition_ids.include?(id)
      next false if pair['definition_value_id'].nil? && !pair['text_value']

      seen.exclude?(id) && seen << id
    end
  end
  private_class_method :single_text_pairs

  def self.integer_ids(ids)
    Array(ids).filter_map { |id| Integer(id, exception: false) }.uniq
  end
  private_class_method :integer_ids

  def self.units_with_uids(units)
    Array(units).each_with_index.map do |unit, index|
      unit['uid'].present? ? unit : unit.merge('uid' => "position-#{index}")
    end
  end

  # Approval saves each media link as a HousingMediaLink, so a URL is valid here only if it is valid there.
  def self.media_link_url?(value)
    link = HousingMediaLink.new(url: value)
    link.validate
    link.errors[:url].empty?
  end

  # Looking up a translation creates a record for an unknown key, so only the fixed options are translated.
  def self.bedrooms_label(bedrooms)
    BEDROOM_OPTIONS.key?(bedrooms) ? Translation.translate(bedrooms) : bedrooms
  end

  # The requirements an age limit adds to a unit. A blank or unknown age limit adds none.
  def self.age_limit_rules(age_limit)
    ALL_AGE_LIMIT_OPTIONS.fetch(age_limit, [])
  end

  def program_id
    super&.to_i
  end

  def sub_program_id
    super&.to_i
  end

  def voucher?
    is_voucher
  end

  # Rows written without a submitted_at were submitted when they were created.
  def submitted_at
    super || (created_at unless draft?)
  end

  def draft?
    status == 'draft'
  end

  # Units have no database id. The form posts each unit's uid so VacancySubmissions::DraftData
  # can find the stored unit it came from. A unit saved without a uid gets one from its
  # stored position, which holds until the next successful save.
  def units_with_uids
    self.class.units_with_uids(units)
  end

  # Housing attribute pairs already saved on each unit, keyed by unit uid. Pairs are only held
  # while the sub-program is the one the draft was saved with.
  def held_housing_pairs_by_uid(posted_sub_program_id)
    return {} unless persisted?

    stored = draft_data_in_database || {}
    return {} unless stored['sub_program_id'].to_i == posted_sub_program_id.to_i

    self.class.units_with_uids(stored['units']).to_h { |unit| [unit['uid'], Array(unit['housing_attributes'])] }
  end

  def requirements_by_unit_uid
    units_with_uids.to_h { |unit| [unit['uid'], Array(unit['requirements'])] }
  end

  def self.buildings_by_id(submissions)
    building_ids = submissions.flat_map { |submission| Array(submission.units).pluck('building_id') }
    Building.where(id: building_ids.compact_blank.uniq).index_by(&:id)
  end

  def site_display(buildings_by_id: self.class.buildings_by_id([self]))
    return ['N/A'] if voucher?

    Array(units).map do |u|
      building = buildings_by_id[u['building_id'].to_i]
      next '—' if building.nil?

      [
        building.name,
        ("Unit #{u['unit_number']}" if u['unit_number'].present?),
        *building.building_address,
      ].compact.reject(&:blank?).join(', ').presence || '—'
    end
  end

  def voucher_type_display
    voucher? ? 'Voucher' : 'Physical Unit'
  end

  def status_display
    STATUS_LABELS[status] || status.to_s.humanize
  end

  def bedrooms_display
    return ['—'] if voucher?

    Array(units).pluck('bedrooms').compact_blank.map { |bedrooms| self.class.bedrooms_label(bedrooms) }
  end

  def changes_requested_display
    return '—' if status != 'return_changes_requested'

    latest_reviewer_note&.body || '—'
  end

  def latest_reviewer_note
    vacancy_submission_notes.reviewer_notes.chronological.last
  end

  def may?(event)
    return false unless status.in?(TRANSITIONS.fetch(event))

    event != :restore || archived_from_status.in?(SUBMITTED_STATUSES)
  end

  # Identifies the saved state a page shows. Pages post it back as seen_version.
  def version_token
    updated_at&.utc&.iso8601(6)
  end

  # The sub-program an approval would create vouchers in. The units are stored for one kind of
  # sub-program, with or without buildings, so a change of kind needs an edit first.
  def open_sub_program!
    sub_program = Program.find_by(id: program_id)&.sub_programs&.find_by(id: sub_program_id)
    problem = if sub_program.nil?
      'could not be resolved to a Sub-Program'
    elsif sub_program.closed?
      'is closed'
    elsif self.class.derive_is_voucher(sub_program) != voucher?.present?
      'changed type after this vacancy was last saved. The vacancy must be edited before it can be approved.'
    end
    return sub_program unless problem

    errors.add(:sub_program_id, problem)
    raise ActiveRecord::RecordInvalid.new(self)
  end

  # True once approval has created vouchers, including for a submission archived since.
  def approved?
    status == 'active' || (status == 'archived' && archived_from_status == 'active')
  end

  # What a delete confirmation tells the user it is deleting.
  def deletion_state
    return 'draft' if draft?

    approved? ? 'approved' : 'not_approved'
  end

  # Sends a draft to reviewers. On failure the status goes back to draft, and draft_data keeps what
  # was passed in.
  def submit!(user:, draft_data: nil, seen_version: nil)
    transition!(:submit, seen_version: seen_version) do
      self.draft_data = draft_data.to_h if draft_data
      self.status = 'awaiting_approval'
      self.submitted_at = Time.current
      self.submitting_user = user
      self.enforce_required_housing_attributes = true
      save!
      add_status_note!(user, 'Initial submission.')
    end
  rescue ActiveRecord::ActiveRecordError
    self.status = 'draft'
    self.submitted_at = nil
    raise
  ensure
    self.submitting_user = nil
  end

  def discard!(user:)
    transition!(:discard) do
      raise InvalidTransition unless user_id == user.id

      destroy!
    end
  end

  def approve!(user:, seen_version: nil)
    transition!(:approve, seen_version: seen_version) do
      update!(status: 'active')
      VacancySubmissions::Approval.new(self, user: user).call!
      add_status_note!(user, 'Approved — status changed to Active.')
    end
  end

  def return_for_changes!(body:, user:, seen_version: nil)
    transition!(:return_for_changes, seen_version: seen_version) do
      # Returning is how a reviewer sends a submission back to be fixed, so it
      # must work even when the draft is invalid (e.g. units captured under an
      # older address mechanism). Only the reviewer note is required here; that
      # is enforced in the controller.
      self.status = 'return_changes_requested'
      save!(validate: false)
      vacancy_submission_notes.create!(
        user: user,
        note_type: 'reviewer_note',
        body: body,
      )
      add_status_note!(user, 'Returned for changes.')
    end
  end

  def resubmit!(user:, seen_version: nil)
    transition!(:resubmit, seen_version: seen_version) do
      open_sub_program!
      self.enforce_required_housing_attributes = true
      update!(status: 'awaiting_approval')
      add_status_note!(user, 'Resubmitted for review.')
    end
  end

  # Returns the status note, which carries the reason to the submitter's email.
  def archive!(user:, reason: nil)
    reason = clean_archive_reason(reason)
    transition!(:archive) do
      self.archived_from_status = status
      self.status = 'archived'
      save!(validate: false)
      add_status_note!(user, [VacancySubmissionNote::ARCHIVED_PREFIX, reason].compact.join(' '))
    end
  end

  # Not named restore!, which acts_as_paranoid uses to undelete.
  def unarchive!(user:)
    transition!(:restore) do
      self.status = archived_from_status
      self.archived_from_status = nil
      save!(validate: false)
      add_status_note!(user, "Restored to #{status_display}.")
    end
  end

  # seen_state is the deletion_state the user confirmed.
  def delete_submission!(user:, seen_state:)
    transition!(:delete) do
      raise InvalidTransition unless seen_state == deletion_state

      add_status_note!(user, 'Deleted.')
      destroy!
    end
  end

  # Saves an edit to a draft or returned submission. A returned submission must hold every required
  # attribute and gets a note of what changed. draft_data.to_h is called under the row lock.
  def save_edit!(user:, draft_data:, seen_version: nil)
    transition!(:edit, seen_version: seen_version) do
      stored = self.draft_data
      self.draft_data = draft_data.to_h
      if draft?
        save!
      else
        sections = VacancySubmissions::DraftChanges.new(stored, self.draft_data).sections
        self.enforce_required_housing_attributes = true
        save!
        add_status_note!(user, "Updated: #{sections.join(', ')}.") if sections.any?
      end
    end
  end

  private

  # with_lock reloads the row, soft-deleted or not, so the check sees changes made
  # since this copy was loaded. It raises on unsaved changes: assign inside the block.
  # A new record has no row to lock. A blank seen_version skips the version check.
  def transition!(event, seen_version: nil)
    checked = proc do
      raise InvalidTransition if deleted? || !may?(event)
      raise StaleVersion if seen_version.present? && seen_version != version_token

      yield
    end
    new_record? ? self.class.transaction(&checked) : with_lock(&checked)
  end

  def add_status_note!(user, body)
    vacancy_submission_notes.create!(user: user, note_type: 'status_change', body: body)
  end

  # A textarea posts CRLF line breaks, which the browser's length limit counts as one character.
  def clean_archive_reason(reason)
    raise InvalidReason unless reason.nil? || reason.is_a?(String)

    text = reason.to_s.gsub("\r\n", "\n").strip
    raise InvalidReason if text.length > MAX_ARCHIVE_REASON_LENGTH

    text.presence
  end

  def drop_voucher_housing_attributes
    return unless voucher?

    self.units = Array(units).map { |unit| unit.except('housing_attributes') }
  end

  def required_draft_fields
    errors.add(:program_id, :blank) if program_id.blank?
    errors.add(:sub_program_id, :blank) if sub_program_id.blank?
    validate_units unless draft?
  end

  # Unlike the form, this gives no exemption to the stored program and sub-program.
  def submittable_program
    return if program_id.blank? || sub_program_id.blank?

    program = Program.visible_or_editable_by(submitting_user).find_by(id: program_id)
    return errors.add(:program_id, 'is not available to you') unless program

    errors.add(:sub_program_id, 'is closed or not available') unless program.sub_programs.open.exists?(id: sub_program_id)
  end

  def validate_units
    unit_list = Array(units)
    if unit_list.empty?
      errors.add(:units, voucher? ? 'Add at least one voucher' : 'Add at least one unit')
      return
    end
    # On first submit nothing counts as already held, so every attribute is checked as newly added.
    held_pairs = status_in_database == 'draft' ? {} : held_housing_pairs_by_uid(sub_program_id)
    sub_program = SubProgram.find_by(id: sub_program_id)
    route_context = self.class.applicability_context(sub_program)
    applicable = voucher? ? {} : HousingAttributeDefinition.active.applicable_to(route_context, ignore: ['building_id']).includes(:applicabilities, :definition_values, required_when_rules: :trigger_definition).index_by(&:id)
    lookup = voucher? ? {} : self.class.housing_attribute_lookup(unit_list).merge(applicable: applicable)
    unit_list.each_with_index do |unit, index|
      building_valid = unit['building_id'].to_s.match?(/\A[1-9]\d*\z/)
      if voucher?
        add_unit_error(index, 'name', 'needs a name', 'Enter a name') if unit['name'].blank?
      else
        add_unit_error(index, 'building_id', 'needs a building', 'Select a building') unless building_valid
        add_unit_error(index, 'unit_number', 'needs a unit number', 'Enter a unit number') if unit['unit_number'].blank?
        add_unit_error(index, 'date_ready', 'needs a ready date', 'Enter the date the unit will be ready') if unit['date_ready'].blank?
        add_unit_error(index, 'age_limit', 'needs an age limit', 'Select an age limit') unless ALL_AGE_LIMIT_OPTIONS.key?(unit['age_limit'])
        add_unit_error(index, 'bedrooms', 'needs a number of bedrooms', 'Select the number of bedrooms') unless ALL_BEDROOM_OPTIONS.key?(unit['bedrooms'])
        add_unit_error(index, 'notes', 'needs a note with the number of bedrooms', 'Enter the number of bedrooms') if unit['bedrooms'] == MORE_THAN_FOUR_BEDROOMS && unit['notes'].blank?
        add_unit_error(index, 'accessibility', 'has an unknown accessibility option', 'Select accessibility from the listed options') unless Array(unit['accessibility']).compact_blank.all? { |option| ACCESSIBILITY_OPTIONS.key?(option) }
      end
      validate_requirement_variables(unit, index)
      validate_media_link_urls(unit, index)
      next if voucher?

      context = self.class.applicability_context(sub_program, building_id: (unit['building_id'] if building_valid))
      validate_unit_housing_attributes(unit, index, held_pairs, lookup, context)
      validate_required_housing_attributes(unit, index, applicable, context) if enforce_required_housing_attributes
    end
  end

  # Checks only attributes shown for the unit (see HousingAttributeDefinition#vacancy_checkable?).
  def validate_required_housing_attributes(unit, unit_index, applicable, context)
    pairs = Array(unit['housing_attributes'])
    applicable.each_value do |definition|
      next unless definition.vacancy_checkable?(context) && definition.required_for?(context, pairs)
      next if required_value_given?(definition, pairs)

      message = "#{definition.name} is required"
      field = definition.free_text? ? "housing_attribute_texts[#{definition.id}]" : nil
      add_unit_error(unit_index, field, message, message)
    end
  end

  def required_value_given?(definition, pairs)
    own = pairs.select { |pair| pair['definition_id'].to_i == definition.id }
    if definition.list?
      own.any? { |pair| pair['definition_value_id'].present? }
    else
      own.any? { |pair| pair['text_value'].to_s.strip.present? }
    end
  end

  # Pairs the draft already held are exempt from the retired and applicability checks, so an
  # admin retiring or restricting an attribute does not block saving other changes. A held pair
  # still has to match its definition.
  def validate_unit_housing_attributes(unit, unit_index, held_pairs, lookup, context)
    pairs = Array(unit['housing_attributes'])
    held = Array(held_pairs.delete(unit['uid'].presence || "position-#{unit_index}")).map { |pair| pair_key(pair) }
    return if pairs.empty?

    pairs.each do |pair|
      definition = lookup[:definitions][pair['definition_id']]
      next unless definition

      value = lookup[:values][pair['definition_value_id']]
      text_message = definition.text_error(pair['text_value'])
      if text_message
        add_unit_error(unit_index, "housing_attribute_texts[#{definition.id}]", text_message, text_message)
        next
      end

      message = housing_attribute_error(definition, value, pair, held.include?(pair_key(pair)), lookup[:applicable], context)
      # List selects and checkboxes share one input name per unit, so the error goes on the unit.
      add_unit_error(unit_index, nil, message, message) if message
    end
    validate_unit_value_counts(pairs, unit_index, lookup)
  end

  def validate_unit_value_counts(pairs, unit_index, lookup)
    pairs.group_by { |pair| pair['definition_id'] }.each do |definition_id, definition_pairs|
      message = lookup[:definitions][definition_id]&.value_count_error(definition_pairs.filter_map { |pair| pair['definition_value_id'] })
      add_unit_error(unit_index, nil, message, message) if message
    end
  end

  def pair_key(pair)
    [pair['definition_id'], pair['definition_value_id']]
  end

  def housing_attribute_error(definition, value, pair, held, applicable, context)
    return "value does not belong to #{definition.name}" if pair['definition_value_id'].present? && (value.nil? || value.definition_id != definition.id || !definition.list?)
    return "#{definition.name} needs a value" if definition.list? && value.nil?
    return if held

    return "#{definition.name} is retired" unless definition.active?
    return "#{definition.name}: #{value.value} is retired" if value && !value.active?

    route_fit = applicable[definition.id]
    return "#{definition.name} does not apply to this sub-program" unless route_fit

    "#{definition.name} does not apply to this building" unless route_fit.applies_to?(context)
  end

  # unit_index and field locate the form input that the form marks with field_message. field is a
  # path under the unit: "media_links[0][url]" means vacancy_submission[units][<unit_index>][media_links][0][url].
  def add_unit_error(unit_index, field, message, field_message)
    label = "#{voucher? ? 'Voucher' : 'Unit'} #{unit_index + 1}"
    errors.add(:units, "#{label} #{message}", unit_index: unit_index, field: field, field_message: field_message)
  end

  def validate_media_link_urls(unit, unit_index)
    Array(unit['media_links']).each_with_index do |link, link_index|
      next if link['url'].blank? || self.class.media_link_url?(link['url'])

      add_unit_error(unit_index, "media_links[#{link_index}][url]", "media link #{link_index + 1} must be a valid http or https URL", 'Must be a valid http or https URL')
    end
  end

  # Requirements attached to a unit/voucher may reference a rule that needs a
  # variable (e.g. bedroom count, HMIS projects). The draft form can submit
  # such a rule with a blank variable, so guard it here rather than deferring
  # the failure to approval time.
  def validate_requirement_variables(unit, unit_index)
    Array(unit['requirements']).each_with_index do |req, req_index|
      next if req['rule_id'].blank? || req['variable'].present?

      rule = Rule.find_by(id: req['rule_id'])
      next unless rule&.variable_requirement?

      add_unit_error(unit_index, "requirements_attributes[#{req_index}][variable]", "requirement #{rule.name} requires a value", "#{rule.name} requires a value")
    end
  end
end
