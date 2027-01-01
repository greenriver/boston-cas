# Setting Up Vacancy Submission Notifications

This guide is for administrators. It explains how to set up each type of user so that they see the right vacancy submissions and get the right emails.

Vacancy submissions are available when **Admin > Configuration > Site Configuration > Vacancy Submission Mechanism** is set to **Vacancy Submissions**. They are listed under **Property > Vacancy Submissions**.

## Contents

1. [Who Gets Which Email](#who-gets-which-email)
2. [Choose a Setup for Each User](#choose-a-setup-for-each-user)
3. [Set the Permissions](#set-the-permissions)
4. [Assign Development Officers to Sub-Programs](#assign-development-officers-to-sub-programs)
5. [Choose a User's Emails](#choose-a-users-emails)
6. [If Someone Gets the Wrong Emails](#if-someone-gets-the-wrong-emails)

---

## Who Gets Which Email

| When a vacancy is… | Submitter | Reviewers | Development Officers |
|---|---|---|---|
| Submitted or resubmitted | | ✓ | ✓ |
| Returned for changes | ✓ | | ✓ |
| Approved | ✓ | | ✓ |
| Archived or restored | ✓ | | |

- The **submitter** is the person who created the submission. Others in their agency who can add or review vacancies can see it, but are not emailed.
- **Reviewers** are emailed only about submissions they can see.
- **Development Officers** are emailed only about sub-programs where they are a Development Officer default contact.

Nobody is emailed about their own action, and nobody gets two emails about the same event. Saving a draft, editing a returned submission and deleting a submission don't send emails.

---

## Choose a Setup for Each User

Find the description that fits the user. The next three sections explain how to make each setting.

| Type of user | Permissions | Development Officer contact? | Vacancy submission emails |
|---|---|---|---|
| **Administrator** who can review everything but doesn't want emails | Can review vacancies, Can view all vacancy submissions | No | None |
| **Reviewer for all programs** | Can review vacancies, Can view all vacancy submissions | No | All they can receive |
| **Reviewer for some programs** who can see everything but only wants emails about their own programs | Can review vacancies, Can view all vacancy submissions | Yes, on each of their sub-programs | Review requests only… |
| **Submitter**, such as a housing subsidy administrator or property manager | Can add vacancies, and access to the programs they submit for | No | All they can receive |
| **Development Officer** who follows their own programs and doesn't review | Can view assigned vacancy submissions | Yes, on each of their sub-programs | All they can receive |

A reviewer who is also a Development Officer contact gets the Development Officer emails for those sub-programs too, so they hear when another reviewer returns or approves a submission.

If a reviewer should *see* only their own sub-programs, give them **Can view assigned vacancy submissions** instead of **Can view all vacancy submissions**. They will also see submissions from their own agency.

---

## Set the Permissions

Permissions belong to roles, so a change affects everyone with that role. If only some of them need it, create a separate role.

1. Go to **Admin > Access > Roles** and turn on the role under **Show/Hide Roles**.
2. Under **Housing Inventory**, check the permissions from the table below, then click **Save Changes**.
3. Go to **Admin > Access > Users**, click **Edit Account** for the user, and check the role under **CAS Roles for Access Permissions**.

| Permission | What it allows |
|---|---|
| **Can add vacancies** | Create, edit and resubmit vacancy submissions. Also shows submissions from the user's own agency. |
| **Can review vacancies** | Approve, return, archive, restore and delete submissions. Also shows submissions from the user's own agency. |
| **Can view all vacancy submissions** | See every submission. |
| **Can view assigned vacancy submissions** | See submissions in sub-programs where the user is a Development Officer contact. |

Permissions add up. A user with several roles can see everything that any of them allows. Only the person who started a draft can see it.

**Can review vacancies** alone shows only submissions from the reviewer's own agency. Reviewers who work with other agencies also need one of the two view permissions.

Submitters can choose only programs they have access to. That comes from the program permissions, such as **Can view assigned programs** together with the program being assigned to their agency.

---

## Assign Development Officers to Sub-Programs

To do this you need permission to edit the program, and **Can edit match contacts**.

1. Open the sub-program from **Program > Programs**.
2. Click the **Default Contacts** tab.
3. Under **Development Officer Contacts**, choose the person. The choice is saved right away.
4. Repeat for each sub-program they oversee.

The label depends on the sub-program's match route, and can be reworded under **Admin > Configuration > Translations**.

> **Note:** Default contacts are also added to new matches in that sub-program, so the person may get match notifications too.

Being a contact doesn't give access by itself. The user also needs a permission that lets them see the submission, or they won't be emailed.

---

## Choose a User's Emails

Go to **Admin > Access > Users**, click **Edit Account** for the user, and find **Vacancy submission emails** under **Additional Options**.

- **All they can receive** — every email listed for them in [Who Gets Which Email](#who-gets-which-email). New accounts start with this.
- **Review requests only for sub-programs where they are a Development Officer contact** — limits the emails a reviewer gets when a vacancy is submitted or resubmitted. It doesn't limit emails about their own submissions.
- **None** — no vacancy submission emails.

This setting changes emails only. It never changes what the user can see.

---

## If Someone Gets the Wrong Emails

**A reviewer gets emails for programs they don't handle.** Set their emails to **Review requests only…**, and add them as a Development Officer contact on the sub-programs they do handle.

**A reviewer gets no review requests.** Check that:

- their emails aren't set to **None**
- they can open the submission. **Can review vacancies** alone covers only their own agency.
- if they are set to **Review requests only…**, they are a Development Officer contact on that sub-program. With no sub-programs, they get no review requests.

**A Development Officer gets no emails.** Check that they are a contact on that *sub-program*, that they have **Can view assigned vacancy submissions** or **Can view all vacancy submissions**, and that their emails aren't set to **None**.

**A submitter wasn't told about a change.** Only the person who created the submission is emailed, even if a colleague resubmitted it. They get nothing if their emails are set to **None** or if they made the change themselves.

**Nothing arrives at all.** Check that the account is active and that the email address on the user's contact record matches the one they log in with. Users who chose the **Daily** email schedule on their account page get these emails in a daily digest.
