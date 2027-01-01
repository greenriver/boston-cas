###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

module VacancySubmissions
  # Resolves recipients and enqueues the vacancy-submission workflow emails.
  # Called from the controller after a transition commits so mail is never
  # enqueued inside the transaction that performs the state change. The change is
  # already saved, so a failure here is reported and not raised: callers must not
  # tell the user that nothing was saved.
  #
  # actor is whoever took the action, and gets no email about it. Nobody gets two emails for one
  # event: the reviewer or submitter email replaces the Development Officer one.
  class Notifier
    def initialize(vacancy_submission, actor:)
      @vacancy_submission = vacancy_submission
      @actor = actor
    end

    def notify_submitted!
      reporting_failure(:submitted) { notify_review_queue(:submitted_for_review, :development_officer_submitted) }
    end

    def notify_resubmitted!
      reporting_failure(:resubmitted) { notify_review_queue(:resubmitted_for_review, :development_officer_resubmitted) }
    end

    def notify_changes_requested!
      reporting_failure(:changes_requested) { notify_submitter_and_officers(:changes_requested, :development_officer_changes_requested) }
    end

    def notify_approved!
      reporting_failure(:approved) { notify_submitter_and_officers(:approved, :development_officer_approved) }
    end

    # The archive note is passed to the mailer, which reads the reason from it.
    def notify_archived!(note:)
      reporting_failure(:archived) { deliver(:archived, submitters, note) }
    end

    # The status label is passed now, so a later status change does not reword the email.
    def notify_restored!
      reporting_failure(:restored) { deliver(:restored, submitters, @vacancy_submission.status_display) }
    end

    private

    # Exception messages can hold names or addresses, so only the class is logged here and for
    # each recipient.
    def reporting_failure(event)
      yield
    rescue StandardError => e
      Rails.logger.error("VacancySubmission ##{@vacancy_submission.id} #{event} emails failed: #{e.class}")
      Sentry.capture_exception(e)
    end

    def notify_review_queue(reviewer_email, officer_email)
      officers = development_officers
      reviewers = reviewers_among(officers)
      warn_without_reviewer(reviewer_email) if wanted(reviewers).empty?
      deliver(reviewer_email, reviewers)
      deliver(officer_email, officers - reviewers)
    end

    def notify_submitter_and_officers(submitter_email, officer_email)
      deliver(submitter_email, submitters)
      deliver(officer_email, development_officers - submitters)
    end

    # A reviewer who also has the "assigned" permission reviews only the sub-programs where they
    # are a Development Officer.
    def reviewers_among(officers)
      User.vacancy_reviewers.select do |reviewer|
        next false if reviewer.can_view_assigned_vacancy_submissions? && officers.exclude?(reviewer)

        VacancySubmission.visible_by(reviewer).exists?(@vacancy_submission.id)
      end
    end

    def development_officers
      contacts = SubProgramContact.development_officers.where(sub_program_id: @vacancy_submission.sub_program_id)
      User.active.where(id: contacts.select(Contact.arel_table[:user_id])).select(&:can_view_assigned_vacancy_submissions?)
    end

    def submitters
      [@vacancy_submission.user].compact
    end

    def wanted(users)
      users.select { |user| user.receive_vacancy_submission_emails? && user.id != @actor&.id }
    end

    # Queues one recipient at a time, so a failure for one does not stop the others.
    def deliver(email, users, *arguments)
      wanted(users).each do |user|
        warn_without_contact(user)
        VacancySubmissionsMailer.public_send(email, @vacancy_submission, user, *arguments).deliver_later
      rescue StandardError => e
        Rails.logger.error("VacancySubmission ##{@vacancy_submission.id} #{email} email for user ##{user.id} failed: #{e.class}")
        Sentry.capture_exception(e)
      end
    end

    # Database delivery finds recipients by contact email.
    def warn_without_contact(user)
      return if Contact.exists?(user_id: user.id, email: user.email)

      Rails.logger.warn("VacancySubmission ##{@vacancy_submission.id} email for user ##{user.id} has no contact with a matching address")
    end

    def warn_without_reviewer(email)
      Rails.logger.warn("VacancySubmission ##{@vacancy_submission.id} #{email} has no reviewer to email")
    end
  end
end
