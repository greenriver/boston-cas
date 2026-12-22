/*
 * Copyright 2016 - 2025 Green River Data Analysis, LLC
 *
 * License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
 */

import { Controller } from '@hotwired/stimulus'

const NOT_APPLICABLE_SELECTOR = '[data-vacancy-unit-housing-attributes-target="notApplicable"]'
const MARKER_SELECTOR = '[data-vacancy-unit-housing-attributes-target="marker"]'

// Per unit card: hides housing attribute fields that do not apply to the
// selected building, shows a required mark on fields whose Required when
// rules fit, keeps the "(not applicable)" suffix on held fields current, and
// offers only the held values of a held list outside its buildings.
// The server decides; this only marks. select2 announces changes with a
// jQuery-triggered `change`, which native listeners never receive.
export default class extends Controller {
  static targets = ['field', 'group']

  connect() {
    this.refresh = () => this.update()
    if (typeof $ !== 'undefined') {
      $(this.element).on('change.vacancy-unit-housing-attributes input.vacancy-unit-housing-attributes', this.refresh)
    } else {
      this.element.addEventListener('change', this.refresh)
      this.element.addEventListener('input', this.refresh)
    }
    this.update()
  }

  disconnect() {
    if (typeof $ !== 'undefined') {
      $(this.element).off('.vacancy-unit-housing-attributes')
    } else {
      this.element.removeEventListener('change', this.refresh)
      this.element.removeEventListener('input', this.refresh)
    }
  }

  update() {
    const buildingId = this.buildingId()
    this.fieldTargets.forEach((field) => {
      const fits = this.buildingFits(this.parse(field.dataset.buildingIds), buildingId)
      field.classList.toggle('d-none', !fits)
      field.querySelectorAll('input, select, textarea').forEach((input) => {
        input.disabled = !fits
      })
    })
    this.fieldTargets.forEach((field) => {
      const suffix = field.querySelector(NOT_APPLICABLE_SELECTOR)
      if (!suffix) return

      const outsideBuilding = !this.buildingFits(this.parse(field.dataset.ownBuildingIds), buildingId)
      this.offerValues(field, outsideBuilding)
      suffix.hidden = !(field.dataset.notApplicableOther === 'true' || outsideBuilding)
    })
    this.groupTargets.forEach((group) => {
      const fields = Array.from(group.querySelectorAll('[data-vacancy-unit-housing-attributes-target="field"]'))
      group.classList.toggle('d-none', fields.length > 0 && fields.every((field) => field.classList.contains('d-none')))
    })

    const held = this.heldValues()
    this.fieldTargets.forEach((field) => {
      const marker = field.querySelector(MARKER_SELECTOR)
      if (!marker) return

      const visible = !field.classList.contains('d-none')
      const rules = this.parse(field.dataset.requiredRules)
      marker.hidden = !(visible && rules.some((rule) => this.buildingFits(rule.building_ids, buildingId) && this.triggered(rule, held)))
    })
  }

  // Options are removed rather than disabled because select2 caches each
  // option's disabled state.
  offerValues(field, heldOnly) {
    const select = field.querySelector('select')
    if (!select) return

    this.valueOptions ||= new WeakMap()
    if (!this.valueOptions.has(select)) this.valueOptions.set(select, Array.from(select.options))
    const offered = this.valueOptions.get(select).filter((option) => !(heldOnly && 'unheld' in option.dataset))
    if (offered.length === select.options.length) return

    const chosen = Array.from(select.selectedOptions).map((option) => option.value)
    select.replaceChildren(...offered)
    offered.forEach((option) => { option.selected = chosen.includes(option.value) })
    if (typeof $ !== 'undefined') $(select).trigger('change.select2')
  }

  buildingId() {
    const select = this.element.querySelector('select[name$="[building_id]"]')
    return select ? select.value : ''
  }

  buildingFits(ids, buildingId) {
    return ids.length === 0 || ids.includes(buildingId)
  }

  parse(json) {
    try {
      return JSON.parse(json || '[]')
    } catch (_error) {
      return []
    }
  }

  // Map of definition id => array of chosen value ids (empty for a checked
  // box or text). Only enabled, named inputs count, as only they are posted.
  heldValues() {
    const held = new Map()
    this.fieldTargets.forEach((field) => {
      const definitionId = field.dataset.definitionId
      const values = []
      let given = false
      field.querySelectorAll('input, select, textarea').forEach((input) => {
        if (input.disabled || !input.name) return

        if (input.tagName === 'SELECT') {
          Array.from(input.selectedOptions).forEach((option) => {
            if (option.value) {
              values.push(option.value)
              given = true
            }
          })
        } else if (input.type === 'checkbox') {
          if (input.checked) given = true
        } else if (input.value.trim() !== '') {
          given = true
        }
      })
      if (given) held.set(definitionId, values)
    })
    return held
  }

  triggered(rule, held) {
    if (!rule.trigger_definition_id) return true
    if (!held.has(rule.trigger_definition_id)) return false

    return !rule.trigger_value_id || held.get(rule.trigger_definition_id).includes(rule.trigger_value_id)
  }
}
