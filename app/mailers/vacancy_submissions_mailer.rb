###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# Notifies staff about vacancy-submission workflow transitions. Delivered
# through the CAS Message/Contact pipeline (see DatabaseMailer). Email bodies
# are authored in Markdown from translatable fragments (Translation.translate)
# and rendered to HTML with Redcarpet via MarkdownHelper for the HTML part.
class VacancySubmissionsMailer < DatabaseMailer
  helper MarkdownHelper

  def submitted_for_review(vacancy_submission, reviewer)
    setup(vacancy_submission, reviewer)
    @body = reviewer_body('A new vacancy submission is awaiting your review.')
    mail_unless_deleted(subject: Translation.translate('Vacancy submission awaiting review'))
  end

  def resubmitted_for_review(vacancy_submission, reviewer)
    setup(vacancy_submission, reviewer)
    @body = reviewer_body('A vacancy submission has been resubmitted for your review.')
    mail_unless_deleted(subject: Translation.translate('Vacancy submission resubmitted for review'))
  end

  def changes_requested(vacancy_submission, submitter)
    setup(vacancy_submission, submitter)
    @intro = changes_requested_intro
    @note = latest_reviewer_note&.body.presence || '—'
    @outro = view_submission_link
    @body = [@intro, '', quote(@note), '', @outro].join("\n")
    mail_unless_deleted(subject: Translation.translate('Changes requested on your vacancy submission'))
  end

  # Takes the archive note, not its reason, so the text is not copied into the queued job.
  def archived(vacancy_submission, submitter, note)
    setup(vacancy_submission, submitter)
    @reason = note.archive_reason
    @intro = archived_intro
    @outro = view_submission_link
    @body = [@intro, *(['', quote(@reason)] if @reason), '', @outro].join("\n")
    mail_unless_deleted(subject: Translation.translate('Your vacancy submission has been archived'))
  end

  def restored(vacancy_submission, submitter, status_label)
    setup(vacancy_submission, submitter)
    @body = [restored_intro(status_label), '', view_submission_link].join("\n")
    mail_unless_deleted(subject: Translation.translate('Your vacancy submission has been restored'))
  end

  private

  def setup(vacancy_submission, recipient)
    @submission = vacancy_submission
    @recipient = recipient
    @url = vacancy_submission_url(@submission, host: ENV['FQDN'])
  end

  # A queued email can run after its submission is deleted, when its link would not open.
  def mail_unless_deleted(subject:)
    return if @submission.deleted?

    mail to: @recipient.email, subject: subject
  end

  def reviewer_body(intro_key)
    [
      Translation.translate(intro_key),
      '',
      "- **#{Translation.translate('Program')}:** #{program_name}",
      "- **#{Translation.translate('Submitted by')}:** #{submitter_name}",
      '',
      view_submission_link,
    ].join("\n")
  end

  def changes_requested_intro
    [
      Translation.translate('Changes have been requested on your vacancy submission before it can be approved.'),
      '',
      "- **#{Translation.translate('Program')}:** #{program_name}",
      "- **#{Translation.translate('Reviewer')}:** #{reviewer_name}",
      '',
      "**#{Translation.translate('Requested changes')}:**",
    ].join("\n")
  end

  def archived_intro
    [
      Translation.translate('Your vacancy submission has been archived.'),
      '',
      "- **#{Translation.translate('Program')}:** #{program_name}",
      *(['', "**#{Translation.translate('Reason')}:**"] if @reason),
    ].join("\n")
  end

  def restored_intro(status_label)
    [
      Translation.translate('Your vacancy submission has been restored.'),
      '',
      "- **#{Translation.translate('Program')}:** #{program_name}",
      "- **#{Translation.translate('Status')}:** #{status_label}",
    ].join("\n")
  end

  def view_submission_link
    "[#{Translation.translate('View submission')}](#{@url})"
  end

  def quote(text)
    text.lines(chomp: true).map { |line| "> #{line}".rstrip }.join("\n")
  end

  def latest_reviewer_note
    return @latest_reviewer_note if defined?(@latest_reviewer_note)

    @latest_reviewer_note = @submission.latest_reviewer_note
  end

  def program_name
    Program.find_by(id: @submission.program_id)&.name || '—'
  end

  def submitter_name
    @submission.user&.name.presence || '—'
  end

  def reviewer_name
    latest_reviewer_note&.user&.name.presence || 'the CAS Admin'
  end
end
