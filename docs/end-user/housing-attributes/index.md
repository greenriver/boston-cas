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

Go to **Admin > Configuration > Housing Attributes** in the sidebar menu (`/admin/housing_attribute_definitions`). This page lists every attribute that can be applied to a building or unit. Users pick from this list; they can no longer type their own.

Each row shows:

- **Name** — the attribute as users see it.
- **Values** — whether the attribute has a list of values to pick from (for example, "Bedrooms: One, Two") or is simply present or absent (for example, "Dishwasher").
- **Active** — a checkmark means users can currently apply it.
- **Usage** — how many attribute rows buildings and units currently hold. A value-list attribute has one row per value.

Click **Add a Housing Attribute** to create one, or **Edit** to change one.

## Groups

Attributes are shown under group headings, such as "Funding" or "Amenities". Type a new group name or pick an existing one when you create or edit an attribute. Use **Sort order** to control the order: lower numbers come first, and a group is placed by its lowest-numbered attribute.

## Values

Check **Has values** if users should pick from a list. Add values with **Add value**. For each value you can change the wording, the sort order and whether it is active.

> **Note:** Renaming an attribute or value changes it everywhere it is used, because buildings and units point to the bank entry rather than copying the text.

**Has values** cannot be changed once an attribute is in use.

## Where an Attribute Applies

By default an attribute is offered everywhere. To limit it, choose one or more **Match routes** and/or **Program types**. On vacancy submissions, the attribute is then offered only when the match route and program type both fit. Building and unit screens list every active attribute. Leave a field empty to remove that restriction.

## Retiring an Attribute or Value

Attributes and values are never deleted from this page. Clear **Active** to stop offering one. Buildings and units that already have it keep it.

## Merging Duplicates

If the same thing was entered more than once (for example, "Dishwasher" and "Dish washer"), merge the duplicate into the one you want to keep. Buildings and units using the duplicate are moved to the one you keep.

1. Open the duplicate and click **Merge into…**.
2. Choose the attribute to keep and click **Continue**.
3. Review the summary and click **Merge**.

Things to know:

- You can only merge into an attribute that is active.
- Draft vacancy submissions that use the duplicate are updated too.
- If a building or unit already has the one you keep, the duplicate is removed from it.
- Merging an attribute without values into one with values asks which value the moved buildings and units should get.
- Merging an attribute with values into one without values removes the values. The page shows how many rows will lose their value.
- When both have values, values with the same text (ignoring capitalization) are matched up, and any the kept attribute lacks are added to it.
- To merge two values of one attribute, use **Merge one value into another** on the same page.
- The duplicate is retired and cannot be restored from this page. Merging cannot be undone.
