# Managing Housing Attributes

## Contents

1. [The Attribute Bank](#the-attribute-bank)
2. [Groups](#groups)
3. [Values](#values)
4. [Where an Attribute Applies](#where-an-attribute-applies)
5. [Retiring an Attribute or Value](#retiring-an-attribute-or-value)

---

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Values** — whether the attribute has a list of values to pick from (for example, "Bedrooms: One, Two") or is simply present or absent (for example, "Dishwasher").
- **Active** — a checkmark means users can currently apply it.
- **Usage** — the number of buildings, units and vacancy submissions using the attribute; click it to see them. Records you cannot open are listed without a link.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Use **Sort order** to control the order: lower numbers come first, and a group is placed by its lowest-numbered attribute.

## Values

Values are the choices users pick from on an attribute with **Has values** checked.

> **Note:** Renaming an attribute or value changes it everywhere it is used, because buildings and units point to the bank entry rather than copying the text.

**Has values** cannot be changed while any building, unit or draft vacancy submission uses the attribute.

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes** and/or **Program types**. On vacancy submissions, the attribute is then offered only when the match route and program type both fit. Building and unit screens list every active attribute.

## Retiring an Attribute or Value

Clear **Active** to stop offering one. Buildings and units that already have it keep it.
