# Managing Housing Attributes

## The Attribute Catalog

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Type** — No value (for example, "Dishwasher"), List of values (for example, "Bedrooms: One, Two"), or Free text (for example, "Monthly Rent: $1,200"). Free text is typed on each building, unit or vacancy submission, as a single line of up to 255 characters. Do not enter client information.
  A list takes one value per building, unit or vacancy submission unit unless **Allow multiple values** is checked on the attribute form; the Type column then reads "List of values (multiple)". The box cannot be cleared while a building, a unit (deleted units included) or a unit on a vacancy submission counted under **Usage** holds more than one value.
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link, and the buildings and values on vacancy submissions you cannot open are hidden. Archived vacancy submissions count; drafts and deleted submissions do not.

Renaming an attribute or value changes it everywhere it is used.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Manage groups** on the attribute page to add, rename, reorder or delete groups. Groups appear by their own sort order, then name; attributes within a group appear by their sort order. A group can be deleted once no attribute uses it.

## Where an Attribute Applies

**Applicability** on the attribute form controls which vacancy submissions offer the attribute. It has three fields: **Match routes**, **Program types** and **Buildings**.

- With nothing chosen in any field, the attribute is not offered on vacancy submissions.
- With at least one choice, the attribute is offered when every field that has choices fits. A field left empty adds no limit.
- A new attribute starts with all active match routes chosen. A route activated later is not added to existing attributes; choose it on each attribute that should use it.

Building and unit pages ignore these choices.

The building is chosen for each unit, so the attribute shows or hides as the building changes; an attribute already saved on the unit stays. On a draft, remove an attribute that does not apply to the new building before submitting. Voucher submissions do not take housing attributes.

## Required on Vacancy Submissions

List of values and Free text attributes can be required. Set this under **Required when** on the attribute form.

- A rule needs at least one match route, program type, building or **When attribute**. To require an attribute on every route, pick all the routes.
- Required is checked when the submitter submits a vacancy, saves changes to a returned one, or resubmits it. Saving a draft, approving or returning does not check it.
- A rule whose **When attribute** is not offered on that form never applies.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it. Vacancy submissions already sent for review keep it too. A draft that has it cannot be submitted until it is removed. A List of values attribute is no longer offered once all of its values are retired.

## Deleting an Attribute

An attribute can be deleted only while no building, unit or vacancy submission counted under **Usage** has it. Deleted units also block a delete, although the Usage page does not list them; the edit page says when this applies. An attribute used as the **When attribute** in another attribute's rule cannot be deleted until that rule is changed; the message naming that attribute appears after you click **Delete**. To change the type of an unused attribute, delete it and create a new one.
