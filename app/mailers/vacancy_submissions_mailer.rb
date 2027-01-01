###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# Notifies staff about vacancy-submission workflow transitions. Delivered
# through the CAS Message/Contact pipeline (see DatabaseMailer). The text part
# is Markdown built from translatable fragments (Translation.translate). The
# HTML part renders only those fragments as Markdown, and escapes the names,
# notes and reasons that users type.
class VacancySubmissionsMailer < DatabaseMailer
  helper MarkdownHelper

  def submitted_for_review(vacancy_submission, reviewer)
    setup(vacancy_submission, reviewer)
    compose(intro: Translation.translate('A new vacancy submission is awaiting your review.'), details: [program_detail, submitter_detail])
    deliver_if_wanted(subject: Translation.translate('Vacancy submission awaiting review'))
  end

  def resubmitted_for_review(vacancy_submission, reviewer)
    setup(vacancy_submission, reviewer)
    compose(intro: Translation.translate('A vacancy submission has been resubmitted for your review.'), details: [program_detail, submitter_detail])
    deliver_if_wanted(subject: Translation.translate('Vacancy submission resubmitted for review'))
  end

  def changes_requested(vacancy_submission, submitter)
    setup(vacancy_submission, submitter)
    compose(
      intro: Translation.translate('Changes have been requested on your vacancy submission before it can be approved.'),
      details: [program_detail, reviewer_detail],
      **requested_changes,
    )
    deliver_if_wanted(subject: Translation.translate('Changes requested on your vacancy submission'), recheck_visibility: false)
  end

  def approved(vacancy_submission, submitter)
    setup(vacancy_submission, submitter)
    compose(intro: Translation.translate('Your vacancy submission has been approved.'), details: [program_detail])
    deliver_if_wanted(subject: Translation.translate('Your vacancy submission has been approved'), recheck_visibility: false)
  end

  # Takes the archive note, not its reason, so the text is not copied into the queued job.
  def archived(vacancy_submission, submitter, note)
    setup(vacancy_submission, submitter)
    reason = note.archive_reason
    compose(
      intro: Translation.translate('Your vacancy submission has been archived.'),
      details: [program_detail],
      quote: reason,
      quote_label: (Translation.translate('Reason') if reason),
    )
    deliver_if_wanted(subject: Translation.translate('Your vacancy submission has been archived'), recheck_visibility: false)
  end

  def restored(vacancy_submission, submitter, status_label)
    setup(vacancy_submission, submitter)
    compose(
      intro: Translation.translate('Your vacancy submission has been restored.'),
      details: [program_detail, [Translation.translate('Status'), status_label]],
    )
    deliver_if_wanted(subject: Translation.translate('Your vacancy submission has been restored'), recheck_visibility: false)
  end

  def development_officer_submitted(vacancy_submission, officer)
    setup(vacancy_submission, officer)
    compose(intro: Translation.translate('A vacancy has been submitted in a sub-program where you are a Development Officer.'), details: [program_detail, submitter_detail])
    deliver_if_wanted(subject: Translation.translate('Vacancy submitted in your sub-program'))
  end

  def development_officer_resubmitted(vacancy_submission, officer)
    setup(vacancy_submission, officer)
    compose(intro: Translation.translate('A vacancy has been resubmitted in a sub-program where you are a Development Officer.'), details: [program_detail, submitter_detail])
    deliver_if_wanted(subject: Translation.translate('Vacancy resubmitted in your sub-program'))
  end

  def development_officer_changes_requested(vacancy_submission, officer)
    setup(vacancy_submission, officer)
    compose(
      intro: Translation.translate('Changes have been requested on a vacancy in a sub-program where you are a Development Officer.'),
      details: [program_detail, submitter_detail, reviewer_detail],
      **requested_changes,
    )
    deliver_if_wanted(subject: Translation.translate('Changes requested on a vacancy in your sub-program'))
  end

  def development_officer_approved(vacancy_submission, officer)
    setup(vacancy_submission, officer)
    compose(intro: Translation.translate('A vacancy in a sub-program where you are a Development Officer has been approved.'), details: [program_detail, submitter_detail])
    deliver_if_wanted(subject: Translation.translate('Vacancy approved in your sub-program'))
  end

  private

  def setup(vacancy_submission, recipient)
    @submission = vacancy_submission
    @recipient = recipient
    @url = vacancy_submission_url(@submission, host: ENV['FQDN'])
  end

  def compose(intro:, details:, quote: nil, quote_label: nil)
    @intro = intro
    @details = details
    @quote = quote
    @quote_label = quote_label
    @link = "[#{Translation.translate('View submission')}](#{@url})"
    @body = [
      intro,
      '',
      *details.map { |label, value| "- **#{label}:** #{value}" },
      *(['', "**#{quote_label}:**"] if quote_label),
      *(['', quoted(quote)] if quote),
      '',
      @link,
    ].join("\n")
  end

  # Run when the queued job runs: the submission, the recipient's setting and their access can all
  # have changed since. Submitters hear about their own submission whether or not they can view it.
  def deliver_if_wanted(subject:, recheck_visibility: true)
    # A deleted submission's link would not open.
    return if @submission.deleted?
    return unless @recipient.receives_vacancy_submission_emails?
    return if recheck_visibility && !VacancySubmission.visible_by(@recipient).exists?(@submission.id)

    mail to: @recipient.email, subject: subject, delivery_method_options: { one_message_per_user: true } do |format|
      format.html { render 'body' }
      format.text { render 'body' }
    end
  end

  def program_detail
    [Translation.translate('Program'), Program.find_by(id: @submission.program_id)&.name || '—']
  end

  def submitter_detail
    [Translation.translate('Submitted by'), @submission.user&.name.presence || '—']
  end

  def reviewer_detail
    [Translation.translate('Reviewer'), latest_reviewer_note&.user&.name.presence || 'the CAS Admin']
  end

  def requested_changes
    { quote: latest_reviewer_note&.body.presence || '—', quote_label: Translation.translate('Requested changes') }
  end

  def quoted(text)
    text.lines(chomp: true).map { |line| "> #{line}".rstrip }.join("\n")
  end

  def latest_reviewer_note
    return @latest_reviewer_note if defined?(@latest_reviewer_note)

    @latest_reviewer_note = @submission.latest_reviewer_note
  end
end
