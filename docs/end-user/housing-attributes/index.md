# Managing Housing Attributes

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Type** — No value (for example, "Dishwasher"), List of values (for example, "Bedrooms: One, Two"), or Free text (for example, "Monthly Rent: $1,200"). Free text is typed on each building, unit or vacancy submission, as a single line of up to 255 characters. Do not enter client information.
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link.

Renaming an attribute or value changes it everywhere it is used.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Manage groups** on the attribute page to add, rename, reorder or delete groups. Groups appear by their own sort order, then name; attributes within a group appear by their sort order. A group can be deleted once no attribute uses it.

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes** and/or **Program types**. On vacancy submissions, the attribute is then offered only when the match route and program type both fit. Building and unit screens ignore these limits. Voucher submissions do not take housing attributes.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it. A List of values attribute is no longer offered once all of its values are retired.

## Deleting an Attribute

An attribute can be deleted only while no building, unit or vacancy submission has it. Deleted units still count, and the Usage page lists only current units, buildings and submissions, so a deleted unit you cannot see there can block a delete; the edit page says when an attribute cannot be deleted. To change the type of an unused attribute, delete it and create a new one.
