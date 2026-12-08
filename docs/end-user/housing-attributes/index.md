# Managing Housing Attributes

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Values** — whether the attribute has a list of values to pick from (for example, "Bedrooms: One, Two") or is simply present or absent (for example, "Dishwasher").
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link.

Renaming an attribute or value changes it everywhere it is used, because buildings and units point to the bank entry rather than copying the text.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Sort order** to control the order: lower numbers come first, and a group is placed by its lowest-numbered attribute.

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes** and/or **Program types**. On vacancy submissions, the attribute is then offered only when the match route and program type both fit. Building and unit screens ignore these limits.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it. An attribute with values is no longer offered once all of its values are retired.
