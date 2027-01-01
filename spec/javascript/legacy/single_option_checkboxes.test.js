import { beforeAll, describe, expect, it } from 'vitest'
import { loadLegacyScript } from '../support/legacy'

beforeAll(() => loadLegacyScript('app/assets/javascripts/single_option_checkboxes.es6'))

const name = 'decision[decline_reason_id][]'

const mountCheckboxes = () => {
  document.body.innerHTML = `
    <form class="edit_decision">
      <input type="checkbox" id="first" name="${name}" value="1">
      <input type="checkbox" id="second" name="${name}" value="2">
      <input type="checkbox" id="third" name="${name}" value="3">
      <input type="checkbox" id="other" name="decision[not_working_with_client_reason_id][]" value="4">
    </form>
  `
  new window.App.SingleOptionCheckboxes(document.querySelector('form'), name)
}

const box = (id) => document.getElementById(id)
const checked = () => [...document.querySelectorAll('input:checked')].map((input) => input.id)

describe('SingleOptionCheckboxes', () => {
  it('unchecks the others when one is checked', () => {
    mountCheckboxes()
    box('first').checked = true
    box('third').checked = true

    box('second').click()

    expect(checked()).toEqual(['second'])
  })

  it('lets the checked one be cleared', () => {
    mountCheckboxes()
    box('first').click()

    box('first').click()

    expect(checked()).toEqual([])
  })

  it('leaves checkboxes with another name alone', () => {
    mountCheckboxes()
    box('other').click()

    box('first').click()
    expect(checked()).toEqual(['first', 'other'])

    box('other').click()
    box('other').click()
    expect(checked()).toEqual(['first', 'other'])
  })

  it('keeps the choice in another form that uses the same name', () => {
    const responseName = 'status_update[response][]'
    const statusForm = (id) => `
      <form class="new_status_update">
        <input type="checkbox" id="${id}" name="${responseName}" value="1">
      </form>
    `
    document.body.innerHTML = statusForm('engaging') + statusForm('notEngaging')
    for (const form of document.querySelectorAll('form')) {
      new window.App.SingleOptionCheckboxes(form, responseName)
    }

    box('engaging').click()
    box('notEngaging').click()
    expect(checked()).toEqual(['engaging', 'notEngaging'])

    box('engaging').click()
    box('engaging').click()
    expect(checked()).toEqual(['engaging', 'notEngaging'])
  })
})
