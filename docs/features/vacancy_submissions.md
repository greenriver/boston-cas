# Vacancy Submissions

A vacancy submission is a request to make one or more units or vouchers available in a sub-program. A submitter fills it in, a reviewer approves it or returns it for changes, and approval creates the vouchers. The record is `VacancySubmission`.

This doc covers the workflow, who can see a submission, and who is emailed about it. For setup steps, see [Setting Up Vacancy Submission Notifications](../end-user/vacancy-submission-notifications/index.md). Housing attributes on the form are covered in [Managing Housing Attributes](../end-user/housing-attributes/index.md).

The Vacancy Submissions menu item appears when the site configuration's `vacancy_submission_mechanism` is not `traditional`.

## Access and email are separate

Three things decide what a user sees and receives:

| Input | Where it is set | What it decides |
|---|---|---|
| Permissions | Roles | Which submissions the user can see, and what they can do |
| Development Officer default contact | Sub-program | Which sub-programs the user oversees |
| `User#vacancy_submission_emails` | User account | Which of the emails they qualify for are sent |

The dependency runs one way. Reviewer and Development Officer emails go only to users who can see the submission, because the email contains its details and links to it. The email setting never changes access.

## Workflow

`VacancySubmission::TRANSITIONS` is the source for which status allows which event.

| Action | From | To | Permission | Emails |
|---|---|---|---|---|
| Save a draft | new, Draft | Draft | `can_add_vacancies` | none |
| Submit | new, Draft | Awaiting Approval | `can_add_vacancies` | submitted |
| Return for changes | Awaiting Approval | Return / Changes Requested | `can_review_vacancies` | changes requested |
| Edit a returned submission | Return / Changes Requested | unchanged | `can_add_vacancies` | none |
| Resubmit | Return / Changes Requested | Awaiting Approval | `can_add_vacancies` | resubmitted |
| Approve | Awaiting Approval | Active | `can_review_vacancies` | approved |
| Archive | any submitted status | Archived | `can_review_vacancies` | archived |
| Restore | Archived | the status it was archived from | `can_review_vacancies` | restored |
| Discard a draft | Draft | deleted | `can_add_vacancies`, author only | none |
| Delete | any status but Draft | deleted | `can_review_vacancies` | none |

Every action also requires that the user can see the submission. Anyone with `can_add_vacancies` who can see a returned submission can edit and resubmit it, not only its author.

`VacancySubmissions::Approval` creates the vouchers, and the units for sub-programs with buildings, in the same transaction as the status change.

## Who can see a submission

`VacancySubmission.visible_by(user)` is the only access rule. The list, the detail page, every action and the notifier use it. Access from each permission adds up:

| Permission | Submissions shown |
|---|---|
| `can_view_all_vacancy_submissions` | All |
| `can_view_assigned_vacancy_submissions` | Those in sub-programs where the user is a Development Officer default contact |
| `can_add_vacancies` or `can_review_vacancies` | The user's own, and those submitted by anyone in their agency |

- Only the author sees a draft, whatever permissions others have.
- "Agency" means the submitter's agency, not the agency a program is assigned to.
- Program permissions, such as `can_view_programs`, don't affect which submissions a user sees. They do decide which programs a submitter can choose on the form (`VacancySubmissions::ProgramChoices`).

Development Officer contacts are `SubProgramContact` rows with `do` set. `SubProgramContact.development_officers` joins them to contacts. Match on `contacts.user_id` rather than `User#contact`, because a user can have more than one contact record.

## Who is emailed

`VacancySubmissions::Notifier` chooses the recipients. The controller calls it after the change has committed.

| Event | Submitter | Reviewers | Development Officers |
|---|---|---|---|
| Submitted, resubmitted | | ✓ | ✓ |
| Changes requested, approved | ✓ | | ✓ |
| Archived, restored | ✓ | | |

- **Submitter** is the user who created the submission. Others in their agency are not emailed. Submitters are emailed about their own submission even if they can no longer see it.
- **Reviewers** are active users with `can_review_vacancies` who can see the submission.
- **Development Officers** are active users who are a Development Officer default contact on the submission's sub-program and can see the submission. Any permission that gives access counts.

The user's `vacancy_submission_emails` setting then applies:

| Value | Effect |
|---|---|
| `all` (default) | Every email the user qualifies for |
| `assigned` | Reviewer emails only for sub-programs where the user is a Development Officer contact. Submitter and Development Officer emails are unaffected. |
| `none` | No vacancy submission emails |

Two rules apply to every event:

- The person who took the action is not emailed about it. During impersonation that is the administrator, so the impersonated user is still emailed.
- Nobody gets two emails for one event. The reviewer or submitter email replaces the Development Officer one.

## Delivery and failures

`VacancySubmissionsMailer` is a `DatabaseMailer`. It stores a `Message`, which is sent right away or in the daily digest according to the user's `email_schedule`.

- The mailer repeats the checks for the `none` setting, a deleted submission and, except for submitter emails, access when the queued job runs, because each can change after the email is queued.
- Delivery finds the recipient by contact email. A user with no contact at their login email gets nothing, and the notifier logs a warning with the user's id.
- When a submitted or resubmitted vacancy has no reviewer to email, the notifier logs a warning. Nothing is shown to the submitter.
- A failure to choose recipients or queue an email is logged and sent to Sentry. It doesn't undo the action or stop the other emails.
