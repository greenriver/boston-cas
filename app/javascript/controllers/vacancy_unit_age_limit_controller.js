/*
 * Copyright Green River Data Group, Inc.
 *
 * License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
 */

import { Controller } from '@hotwired/stimulus'

// select2 announces changes with a jQuery-triggered `change`, which native listeners never receive.
export default class extends Controller {
  static targets = ['select', 'requirements']

  connect() {
    this.refresh = () => this.update()
    if (typeof $ !== 'undefined') {
      $(this.selectTarget).on('change.vacancy-unit-age-limit', this.refresh)
    } else {
      this.selectTarget.addEventListener('change', this.refresh)
    }
    this.update()
  }

  disconnect() {
    if (typeof $ !== 'undefined') {
      $(this.selectTarget).off('.vacancy-unit-age-limit')
    } else {
      this.selectTarget.removeEventListener('change', this.refresh)
    }
  }

  update() {
    this.requirementsTargets.forEach((block) => {
      block.hidden = block.dataset.ageLimit !== this.selectTarget.value
    })
  }
}
