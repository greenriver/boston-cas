# Managing Housing Attributes

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Type** — No value (for example, "Dishwasher"), List of values (for example, "Bedrooms: One, Two"), or Free text (for example, "Monthly Rent: $1,200"), typed on each building, unit or vacancy submission.
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link.

Renaming an attribute or value changes it everywhere it is used, because buildings and units point to the bank entry rather than copying the text.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Manage groups** on the attribute page to add, rename, reorder or delete groups. Groups appear by their own sort order, then name; attributes within a group appear by their sort order. A group can be deleted once no attribute uses it.

## Free Text

Text is required wherever a free text attribute is added. It is a single line of up to 255 characters. On a vacancy submission, leave it blank when it does not apply. Do not enter client information.

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes** and/or **Program types**. On vacancy submissions, the attribute is then offered only when the match route and program type both fit. Building and unit screens ignore these limits.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it. An attribute with values is no longer offered once all of its values are retired.

## Deleting an Attribute

An attribute can be deleted only while no building, unit or vacancy submission has it. Deleted units still count, and the Usage page lists only current units, buildings and submissions, so a deleted unit you cannot see there can block a delete; the edit page says when this is the case. The type cannot be changed, so delete the attribute and create a new one to change it.
