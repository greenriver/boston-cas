import { describe, expect, it } from 'vitest'
import VacancyUnitAgeLimit from '../../app/javascript/controllers/vacancy_unit_age_limit_controller'
import { mountController } from './support/stimulus'

const unit = (id, selected = '') => `
  <div id="${id}" data-controller="vacancy-unit-age-limit">
    <select data-vacancy-unit-age-limit-target="select">
      ${['', 'N/A', '18-24 (youth)', '62+'].map((age) => `<option value="${age}" ${age === selected ? 'selected' : ''}>${age}</option>`).join('')}
    </select>
    <div data-vacancy-unit-age-limit-target="requirements" data-age-limit="18-24 (youth)" hidden></div>
    <div data-vacancy-unit-age-limit-target="requirements" data-age-limit="62+" hidden></div>
  </div>
`

const mount = (html = unit('one')) => mountController('vacancy-unit-age-limit', VacancyUnitAgeLimit, html)

const select = (id) => document.querySelector(`#${id} select`)

const shown = (id) => [...document.querySelectorAll(`#${id} [data-age-limit]`)]
  .filter((block) => !block.hidden)
  .map((block) => block.dataset.ageLimit)

const choose = (id, value) => {
  select(id).value = value
  select(id).dispatchEvent(new Event('change', { bubbles: true }))
}

describe('requirements for the chosen age', () => {
  it('shows the block for the age already selected when it connects', async () => {
    await mount(unit('one', '62+'))

    expect(shown('one')).toEqual(['62+'])
  })

  it('shows only the block for the chosen age', async () => {
    await mount()
    expect(shown('one')).toEqual([])

    choose('one', '18-24 (youth)')
    expect(shown('one')).toEqual(['18-24 (youth)'])

    choose('one', '62+')
    expect(shown('one')).toEqual(['62+'])
  })

  it.each(['N/A', ''])('hides every block when "%s" is chosen', async (value) => {
    await mount(unit('one', '18-24 (youth)'))
    expect(shown('one')).toEqual(['18-24 (youth)'])

    choose('one', value)

    expect(shown('one')).toEqual([])
  })

  it('follows a change triggered through jQuery, as select2 does', async () => {
    await mount()

    window.$(select('one')).val('62+').trigger('change')

    expect(shown('one')).toEqual(['62+'])
  })

  it('leaves other units alone', async () => {
    await mount(unit('one', '18-24 (youth)') + unit('two'))

    choose('two', '62+')

    expect(shown('one')).toEqual(['18-24 (youth)'])
    expect(shown('two')).toEqual(['62+'])
  })

  it('follows the select of a unit added after it connects', async () => {
    await mount(unit('one', '18-24 (youth)'))
    document.body.insertAdjacentHTML('beforeend', unit('two'))
    // Stimulus connects added elements from a MutationObserver.
    await new Promise((resolve) => setTimeout(resolve))

    choose('two', '62+')

    expect(shown('two')).toEqual(['62+'])
    expect(shown('one')).toEqual(['18-24 (youth)'])
  })

  it('ignores changes after it disconnects', async () => {
    const { application } = await mount(unit('one', '18-24 (youth)'))
    application.unload('vacancy-unit-age-limit')

    choose('one', '62+')
    window.$(select('one')).trigger('change')

    expect(shown('one')).toEqual(['18-24 (youth)'])
  })
})
