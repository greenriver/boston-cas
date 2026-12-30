import { beforeAll, describe, expect, it } from 'vitest'
import { loadLegacyScript } from '../support/legacy'

beforeAll(() => {
  loadLegacyScript('vendor/assets/javascripts/select2.js')
  loadLegacyScript('app/assets/javascripts/select_two.es6')
})

const mountSelect = (attributes = '') => {
  document.body.innerHTML = `
    <div class="form-group">
      <div class="form--label-hint-wrapper">
        <div class="form--label-hint">
          <label class="control-label" for="program_types">Program types</label>
          <p class="help-block" id="program_types_hint">Choose any</p>
        </div>
      </div>
      <select class="select2 form-control" id="program_types" aria-describedby="program_types_hint" ${attributes}>
        <option value="1">Project-Based</option>
        <option value="2">Tenant-Based</option>
      </select>
    </div>
  `
  new window.App.Form.Select2Input('program_types')
}

describe('Select2Input', () => {
  it('selects every option from the select all link and then offers select none', () => {
    mountSelect('multiple')
    const link = document.querySelector('.j-select2-select-all')
    expect(link.textContent.trim()).toBe('Select all')

    link.querySelector('span').click()

    const select = document.getElementById('program_types')
    expect([...select.selectedOptions].map((option) => option.value)).toEqual(['1', '2'])
    expect(link.textContent.trim()).toBe('Select none')
  })

  it.each([
    ['a single select', '', '.select2-selection'],
    ['a multiple select', 'multiple', '.select2-search__field'],
  ])('describes the focusable element of %s', (_, attributes, focusable) => {
    mountSelect(attributes)

    expect(document.querySelector(focusable).getAttribute('aria-describedby')).toBe('program_types_hint')
  })
})
