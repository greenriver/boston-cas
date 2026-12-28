/*
 * Copyright 2016 - 2025 Green River Data Analysis, LLC
 *
 * License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
 */

import { Controller } from '@hotwired/stimulus'

export default class extends Controller {
  static targets = [
    'programSelect',
    'subProgramSelect',
    'routeContainer',
    'requirementsContainer',
    'documentsContainer',
    'vacancyContainer',
  ]

  static values = {
    programs: Array,
    initialProgram: Number,
    initialSubProgram: Number,
    vacancySubmissionId: Number,
    keepEntries: Boolean,
  }

  connect() {
    this.isInitializing = true
    this.sectionRequestIds = {}
    this.entries = {}
    this.programMap = {}
    this.programsValue.forEach((p) => {
      this.programMap[p.id] = p
    })

    if (typeof $ !== 'undefined') {
      $(this.programSelectTarget).on('change.vacancy-form', () => {
        this.onProgramChange()
      })
      $(this.subProgramSelectTarget).on('change.vacancy-form', () => {
        this.onSubProgramChange()
      })
    } else {
      this.programSelectTarget.addEventListener('change', () => this.onProgramChange())
      this.subProgramSelectTarget.addEventListener('change', () => this.onSubProgramChange())
    }

    if (this.initialProgramValue) {
      this.populateSubPrograms(this.initialProgramValue, this.initialSubProgramValue)
    }
    this.isInitializing = false
    // The page renders the sections that post entries; request only what it lacks.
    const showsInitialSubProgram = this.subProgramSelectTarget.value === String(this.initialSubProgramValue)
    this.constructor.sectionDefs.forEach((def) => {
      const container = `${def.target}Target`
      if (showsInitialSubProgram && this.hasPostedMarker(this[container])) {
        this.applyErrors(this[container])
      } else {
        this.refreshSection(def)
      }
    })
    this.updateSubmitButtons()
  }

  disconnect() {
    if (typeof $ !== 'undefined') {
      $(this.programSelectTarget).off('change.vacancy-form')
      $(this.subProgramSelectTarget).off('change.vacancy-form')
    }
  }

  onProgramChange() {
    const value = parseInt(this.programSelectTarget.value, 10)
    this.populateSubPrograms(value, null)
  }

  onSubProgramChange() {
    this.refreshAll()
  }

  populateSubPrograms(programId, selectedSubProgramId) {
    const sub = this.subProgramSelectTarget
    sub.innerHTML = ''

    const program = this.programMap[programId]
    if (!programId || !program) {
      sub.disabled = true
      this.refreshAll()
      return
    }

    program.sub_programs.forEach((sp) => {
      const selected = selectedSubProgramId && String(sp.id) === String(selectedSubProgramId)
      const option = new Option(sp.name, sp.id, false, selected)
      option.dataset.isVoucher = sp.is_voucher
      option.dataset.programType = sp.program_type || ''
      sub.append(option)
    })

    sub.disabled = false
    if (typeof $ !== 'undefined') {
      // Runs onSubProgramChange, which refreshes the sections.
      $(sub).trigger('change')
    } else {
      this.refreshAll()
    }
  }

  static sectionDefs = [
    { target: 'routeContainer', section: 'route', emptyHtml: '' },
    { target: 'requirementsContainer', section: 'requirements', emptyHtml: '<p class="text-muted">Select a sub-program to see inherited requirements.</p>' },
    { target: 'documentsContainer', section: 'required_documents', emptyHtml: '' },
    { target: 'vacancyContainer', section: 'vacancy', emptyHtml: '<p class="text-muted">Select a sub-program to see unit type information.</p>' },
  ]

  refreshAll() {
    this.constructor.sectionDefs.forEach(def => this.refreshSection(def))
    this.updateSubmitButtons()
  }

  hasPostedMarker(container) {
    return container.querySelector('[name$="_posted]"]') !== null
  }

  // A save sent while a section is missing would drop that section's entries.
  updateSubmitButtons() {
    const missing = this.subProgramSelectTarget.value !== '' &&
      [this.documentsContainerTarget, this.vacancyContainerTarget].some(el => !this.hasPostedMarker(el))
    // jquery_ujs disables the buttons after a submit; a late response must not enable them.
    if (missing === this.sectionMissing) return
    this.sectionMissing = missing
    this.element.querySelectorAll('input[type=submit]').forEach((button) => { button.disabled = missing })
  }

  async refreshSection({ target, section, emptyHtml }) {
    if (this.isInitializing) return

    const hasProp = `has${target[0].toUpperCase()}${target.slice(1)}Target`
    if (!this[hasProp]) return

    const containerProp = `${target}Target`
    // Responses can arrive out of order; only the latest request per section
    // may replace the container, or it would discard what the user entered.
    const requestId = (this.sectionRequestIds[target] || 0) + 1
    this.sectionRequestIds[target] = requestId

    const container = this[containerProp]
    if (this.keepEntriesValue && this.hasPostedMarker(container)) this.rememberEntries(target, container)

    const subProgramId = this.subProgramSelectTarget.value
    if (!subProgramId) {
      container.innerHTML = emptyHtml
      // A refused save shows only what was posted, so keep posting the entries. Voucher fields
      // lack the unit details, so prefer the unit copy.
      const kept = this.entries[`${target}-false`] || this.entries[target] || []
      container.append(...kept.map(([name, value]) => Object.assign(
        document.createElement('input'),
        { type: 'hidden', name: name.replace(/^\w+/, 'vacancy_submission[$&]'), value },
      )))
      this.updateSubmitButtons()
      return
    }

    let url = `/vacancy_submissions/sub_program_section?sub_program_id=${subProgramId}&section=${section}`
    if (this.vacancySubmissionIdValue) url += `&vacancy_submission_id=${this.vacancySubmissionIdValue}`

    // Entries go in the POST body, not the URL.
    const isVoucher = this.subProgramSelectTarget.selectedOptions[0].dataset.isVoucher
    const body = new URLSearchParams(this.entries[`${target}-${isVoucher}`] || this.entries[target])
    // Emptying the section removes its posted marker, which disables the save buttons until it loads.
    container.innerHTML = '<p class="text-muted">Loading…</p>'
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

    let html
    try {
      const response = await fetch(url, {
        method: 'POST',
        body,
        headers: { 'X-CSRF-Token': csrfToken, 'X-Requested-With': 'XMLHttpRequest' },
      })
      if (!response.ok || response.redirected) throw new Error(`${section} section request failed with status ${response.status}`)
      html = await response.text()
    } catch (error) {
      if (this.sectionRequestIds[target] !== requestId) return
      console.error(error)
      container.innerHTML = '<p class="text-danger" role="alert">This section could not be loaded. <button type="button" class="btn btn-sm btn-outline-secondary">Try again</button></p>'
      container.querySelector('button').addEventListener('click', () => this.refreshSection({ target, section, emptyHtml }))
      this.updateSubmitButtons()
      return
    }
    if (this.sectionRequestIds[target] !== requestId) return

    this[containerProp].innerHTML = html
    this.applyErrors(this[containerProp])
    this.updateSubmitButtons()
  }

  // Unit and voucher forms have different fields, so each type keeps its own copy;
  // otherwise visiting the voucher form would lose what was typed for units.
  rememberEntries(target, container) {
    const names = new Set(Array.from(container.querySelectorAll('[name]'), el => el.name))
    const entries = [...new FormData(this.element)]
      .filter(([name]) => names.has(name))
      .map(([name, value]) => [name.replace(/^vacancy_submission\[(\w+)\]/, '$1'), value])
    const isVoucher = !container.querySelector('[name$="[building_id]"]')
    this.entries[target] = this.entries[`${target}-${isVoucher}`] = entries
  }

  applyErrors(container) {
    const raw = container.dataset.fieldErrors
    if (!raw) return
    let errors
    try { errors = JSON.parse(raw) } catch { return }
    delete container.dataset.fieldErrors
    if (!errors.length) return

    const unitEntries = container.querySelectorAll('[data-unit-entry]')
    errors.forEach((error) => {
      // field is a path such as "media_links[0][url]"; the input name brackets its first key too.
      const path = error.field?.replace(/^[^[]+/, (key) => `[${key}]`)
      const named = path && container.querySelector(
        `[name="vacancy_submission[units][${error.unit_index}]${path}"]`
      )
      const field = named?.type === 'hidden'
        ? named.closest('[data-req-entry]')?.querySelector('[data-req-multi-display]')
        : named
      if (field) {
        this.markInvalid(field, error.field_message)
      } else {
        this.showMessage(unitEntries[error.unit_index] || container, error.message)
      }
    })

    container.querySelectorAll('input[required], select[required]').forEach((el) => {
      if (el.value.trim() !== '' || el.classList.contains('is-invalid')) return
      this.markInvalid(el, 'This field is required.')
    })
  }

  markInvalid(el, message) {
    el.classList.add('is-invalid')
    const feedback = document.createElement('div')
    feedback.className = 'invalid-feedback'
    feedback.textContent = message

    const select2Container = this.select2ContainerFor(el)
    if (select2Container) {
      select2Container.classList.add('is-invalid')
      select2Container.after(feedback)
      return
    }
    el.after(feedback)

    // select2 wraps selects after this runs, so move the feedback behind its container once it exists.
    if (el.tagName === 'SELECT') {
      setTimeout(() => {
        const container = this.select2ContainerFor(el)
        if (!container) return
        container.classList.add('is-invalid')
        container.after(feedback)
      }, 0)
    }
  }

  select2ContainerFor(el) {
    const sibling = el.nextElementSibling
    return sibling?.classList.contains('select2-container') ? sibling : null
  }

  showMessage(target, message) {
    const alert = document.createElement('div')
    alert.className = 'alert alert-danger py-2 mb-2'
    alert.textContent = message
    target.prepend(alert)
  }
}
