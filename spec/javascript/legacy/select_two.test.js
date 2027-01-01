import { beforeAll, describe, expect, it } from 'vitest'
import { loadLegacyScript } from '../support/legacy'

beforeAll(() => {
  loadLegacyScript('vendor/assets/javascripts/select2.js')
  loadLegacyScript('app/assets/javascripts/select_two.es6')
})

const mountSelect = (attributes = '', preselected = []) => {
  document.body.innerHTML = `
    <div class="form-group">
      <div class="form--label-hint-wrapper">
        <div class="form--label-hint">
          <label class="control-label" for="program_types">Program types</label>
          <p class="help-block" id="program_types_hint">Choose any</p>
        </div>
      </div>
      <select class="select2 form-control" id="program_types" aria-describedby="program_types_hint" ${attributes}>
        <option value="1" ${preselected.includes('1') ? 'selected' : ''}>Project-Based</option>
        <option value="2" ${preselected.includes('2') ? 'selected' : ''}>Tenant-Based</option>
      </select>
    </div>
  `
  new window.App.Form.Select2Input('program_types')
}

const selectAllLink = () => document.querySelector('.j-select2-select-all')
const linkText = () => selectAllLink().textContent.trim()
const clickLink = () => selectAllLink().querySelector('span').click()
const selectedValues = () => [...document.getElementById('program_types').selectedOptions].map((option) => option.value)
// Each choice starts with its remove button, a multiplication sign.
const shownChoices = () => [...document.querySelectorAll('.select2-selection__choice')].map((choice) => choice.textContent.replace('\u00d7', ''))

const chooseFromDropdown = (label) => {
  $('#program_types').select2('open')
  const option = [...document.querySelectorAll('.select2-results__option')].find((item) => item.textContent === label)
  $(option).trigger('mouseup')
}

describe('Select2Input', () => {
  it('selects every option from the link, then clears them on the next click', () => {
    mountSelect('multiple')
    expect(linkText()).toBe('Select all')

    clickLink()

    expect(selectedValues()).toEqual(['1', '2'])
    expect(shownChoices()).toEqual(['Project-Based', 'Tenant-Based'])
    expect(linkText()).toBe('Select none')

    clickLink()

    expect(selectedValues()).toEqual([])
    expect(shownChoices()).toEqual([])
    expect(linkText()).toBe('Select all')
  })

  it('offers select none for a preselected field and clears it in one click', () => {
    mountSelect('multiple', ['2'])
    expect(linkText()).toBe('Select none')

    clickLink()

    expect(selectedValues()).toEqual([])
    expect(shownChoices()).toEqual([])
    expect(linkText()).toBe('Select all')
  })

  it('updates the link as choices are added and removed by hand', () => {
    mountSelect('multiple')

    chooseFromDropdown('Tenant-Based')
    expect(linkText()).toBe('Select none')

    document.querySelector('.select2-selection__choice__remove').click()
    expect(linkText()).toBe('Select all')

    chooseFromDropdown('Tenant-Based')
    clickLink()
    expect(selectedValues()).toEqual([])
    expect(shownChoices()).toEqual([])
  })

  it('labels the search field of a multiple select', () => {
    mountSelect('multiple')

    expect(document.querySelector('.select2-search__field').getAttribute('aria-label')).toBe('Search')
  })

  it.each([
    ['a single select', '', '.select2-selection'],
    ['a multiple select', 'multiple', '.select2-search__field'],
  ])('describes the focusable element of %s', (_, attributes, focusable) => {
    mountSelect(attributes)

    expect(document.querySelector(focusable).getAttribute('aria-describedby')).toBe('program_types_hint')
  })
})
