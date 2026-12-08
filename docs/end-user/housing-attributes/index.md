# Managing Housing Attributes

## Contents

1. [The Attribute Bank](#the-attribute-bank)
2. [Groups](#groups)
3. [Values](#values)
4. [Where an Attribute Applies](#where-an-attribute-applies)
5. [Retiring an Attribute or Value](#retiring-an-attribute-or-value)
6. [Merging Duplicates](#merging-duplicates)

---

## The Attribute Bank

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list.

Each row shows:

- **Values** — whether the attribute has a list of values to pick from (for example, "Bedrooms: One, Two") or is simply present or absent (for example, "Dishwasher").
- **Active** — a checkmark means users can currently apply it.
- **Usage** — how many times buildings and units use the attribute. A value-list attribute counts once per value. Draft vacancy submissions are not counted.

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

## Merging Duplicates

If the same thing was entered more than once (for example, "Dishwasher" and "Dish washer"), merge the duplicate into the one you want to keep. Buildings and units using the duplicate are moved to the one you keep. Open the duplicate and click **Merge into…**.

Things to know:

- You can only merge into an attribute that is active.
- If a building or unit already has the one you keep, the duplicate is removed from it.
- Merging an attribute with values into one without values removes the values.
- When both have values, values with the same text (ignoring capitalization) are matched up, and any the kept attribute lacks are added to it.
- To merge two values of one attribute, use **Merge one value into another** on the same page.
- The duplicate is removed from the list. Merging cannot be undone.
