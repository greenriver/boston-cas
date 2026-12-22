/*
 * Copyright 2016 - 2025 Green River Data Analysis, LLC
 *
 * License detail: https://github.com/greenriver/boston-cas/blob/production/LICENSE.md
 */

import { Controller } from '@hotwired/stimulus'

// select2 announces changes with a jQuery-triggered `change`, which native listeners never receive.
export default class extends Controller {
  static targets = ['bedrooms', 'notes', 'marker']
  static values = { requiredFor: String }

  connect() {
    this.refresh = () => this.update()
    if (typeof $ !== 'undefined') {
      $(this.bedroomsTarget).on('change.vacancy-unit-notes', this.refresh)
    } else {
      this.bedroomsTarget.addEventListener('change', this.refresh)
    }
    this.update()
  }

  disconnect() {
    if (typeof $ !== 'undefined') {
      $(this.bedroomsTarget).off('.vacancy-unit-notes')
    } else {
      this.bedroomsTarget.removeEventListener('change', this.refresh)
    }
  }

  update() {
    const required = this.bedroomsTarget.value === this.requiredForValue
    this.notesTarget.required = required
    this.markerTarget.hidden = !required
  }
}
