# Managing Housing Attributes

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Type** — No value (for example, "Dishwasher"), List of values (for example, "Bedrooms: One, Two"), or Free text (for example, "Monthly Rent: $1,200"). Free text is typed on each building, unit or vacancy submission, as a single line of up to 255 characters. Do not enter client information.
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link.

Renaming an attribute or value changes it everywhere it is used.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Manage groups** on the attribute page to add, rename, reorder or delete groups. Groups appear by their own sort order, then name; attributes within a group appear by their sort order. A group can be deleted once no attribute uses it.

On the group form, under **Vacancy Submissions**, **Placement** puts the group above or below the Unit Details section of each unit on the vacancy submission form (default: below).

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes**, **Program types** and/or **Buildings**, under **Vacancy Submissions** on the attribute form. On vacancy submissions, the attribute is then offered only when the match route, program type and building all fit. The building is chosen for each unit, so the attribute shows or hides as the building changes; an attribute the unit already holds stays. Building and unit screens ignore these limits. Voucher submissions do not take housing attributes.

## Required on Vacancy Submissions

List of values and Free text attributes can be required. Under **Required when** on the attribute form, **Add rule** and choose any of **Match routes**, **Program types**, **Buildings**, and a **When attribute** (optionally with a **Has value**). The attribute is required on a unit when every part of any rule fits. Leave a part empty to match everything.

- A rule needs at least one part. To require an attribute on every route, pick all the routes.
- A rule cannot name a route, program type or building outside **Applies to**.
- Required is checked when the submitter saves or resubmits. Approving or returning a submission does not check it.
- A rule whose **When attribute** is not offered on that form never applies.
- An attribute used as a **When attribute** cannot be deleted until the rule is removed.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it. A List of values attribute is no longer offered once all of its values are retired.

## Deleting an Attribute

An attribute can be deleted only while no building, unit or vacancy submission has it. Deleted units still count, and the Usage page lists only current units, buildings and submissions, so a deleted unit you cannot see there can block a delete; the edit page says when an attribute cannot be deleted. To change the type of an unused attribute, delete it and create a new one.
