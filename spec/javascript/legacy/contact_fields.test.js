import { beforeAll, describe, expect, it, vi } from 'vitest'
import { loadLegacyScript } from '../support/legacy'

beforeAll(() => {
  loadLegacyScript('vendor/assets/javascripts/select2.js')
  loadLegacyScript('app/assets/javascripts/contact_fields.es6')
})

const shelterInput = 'match_contacts[shelter_agency_contact_ids][]'
const staffInput = 'match_contacts[dnd_staff_contact_ids][]'

const selectedContact = (inputName, id) => `
  <div class="selected-contact">
    <input type="hidden" name="${inputName}" value="${id}" class="jContactHidden">
    <a href="#" data-contact-id="${id}" data-input-name="${inputName}" class="jContactDelete"><i class="icon-cross"></i></a>
  </div>
`

const contactField = (type, inputName, ids) => `
  <select class="select2 jContactField" data-contact-type="${type}" data-input-name="${inputName}">
    <option value=""></option>
    <option value="7">Seven</option>
    <option value="8">Eight</option>
  </select>
  <div data-selected-contacts="true">${ids.map((id) => selectedContact(inputName, id)).join('')}</div>
`

const contactForm = (formClass) => `
  <form class="current-step-form ${formClass}">
    ${contactField('shelter_agency_contacts', shelterInput, [1, 2])}
    ${contactField('dnd_staff_contacts', staffInput, [1])}
  </form>
`

const mountContactForm = (formClass = 'jContactForm') => {
  document.body.innerHTML = contactForm(formClass)
  window.App.initContactSelect2()
  const form = document.querySelector('form')
  // The script submits with jQuery's trigger, which native listeners don't hear.
  const submit = vi.fn((e) => e.preventDefault())
  $(form).on('submit', submit)
  return { form, submit }
}

const picker = (type = 'shelter_agency_contacts') => document.querySelector(`[data-contact-type="${type}"]`)
const pick = (value, type) => {
  picker(type).value = value
  picker(type).dispatchEvent(new Event('change', { bubbles: true }))
}
const shownInPicker = () => document.querySelector('[data-contact-type="shelter_agency_contacts"] ~ .select2-container .select2-selection__rendered').textContent
const saved = (inputName, id) => document.querySelector(`.jContactHidden[name="${inputName}"][value="${id}"]`)
const clickDelete = (inputName, id) => saved(inputName, id).parentElement.querySelector('.jContactDelete i').click()
const posted = (form) => [...new FormData(form)].filter(([, value]) => value !== '')

describe('picking a contact', () => {
  it.each([
    ['shelter_agency_contacts', [[shelterInput, '7'], [shelterInput, '1'], [shelterInput, '2'], [staffInput, '1']]],
    ['dnd_staff_contacts', [[shelterInput, '1'], [shelterInput, '2'], [staffInput, '7'], [staffInput, '1']]],
  ])('adds the contact picked in %s to the form and submits it', (type, expected) => {
    const { form, submit } = mountContactForm()

    pick('7', type)

    expect(posted(form)).toEqual(expected)
    expect(submit).toHaveBeenCalledTimes(1)
  })

  it('adds nothing and submits nothing for a blank pick', () => {
    const { form, submit } = mountContactForm()
    pick('7')
    expect(submit).toHaveBeenCalledTimes(1)
    const before = [...new FormData(form)]

    pick('')

    expect([...new FormData(form)]).toEqual(before)
    expect(submit).toHaveBeenCalledTimes(1)
  })
})

describe('deleting a contact', () => {
  it('leaves that contact out of the form and submits it', () => {
    const { form, submit } = mountContactForm()

    clickDelete(shelterInput, 1)

    expect(posted(form)).toEqual([
      [shelterInput, '2'],
      [staffInput, '1'],
    ])
    expect(submit).toHaveBeenCalledTimes(1)
  })

  it('does nothing while a save is in flight', () => {
    const { form, submit } = mountContactForm()
    clickDelete(shelterInput, 1)
    expect(submit).toHaveBeenCalledTimes(1)
    $(form).trigger('ajax:send')

    clickDelete(shelterInput, 2)

    expect(saved(shelterInput, 2).disabled).toBe(false)
    expect(submit).toHaveBeenCalledTimes(1)
  })
})

describe('a save that leaves the form in place', () => {
  it('restores the last saved contacts when it completes', () => {
    const { form } = mountContactForm()
    pick('7')
    expect(shownInPicker()).toBe('Seven')
    clickDelete(shelterInput, 1)
    $(form).trigger('ajax:send')
    expect(picker().disabled).toBe(true)

    $(form).trigger('ajax:complete')

    expect(picker().disabled).toBe(false)
    expect(shownInPicker()).toBe('')
    expect(posted(form)).toEqual([
      [shelterInput, '1'],
      [shelterInput, '2'],
      [staffInput, '1'],
    ])

    clickDelete(shelterInput, 2)
    expect(saved(shelterInput, 2).disabled).toBe(true)
  })

  it.each(['jContactForm', 'jDnDStaffContactForm'])('shows one alert after repeated errors on a %s', (formClass) => {
    const { form } = mountContactForm(formClass)
    const failSave = () => ['ajax:send', 'ajax:error', 'ajax:complete'].forEach((name) => $(form).trigger(name))

    failSave()
    failSave()

    const alerts = form.querySelectorAll('.alert')
    expect(alerts).toHaveLength(1)
    expect(alerts[0].textContent).toBe('Contacts could not be saved. Reload the page to see the current contacts.')
  })
})

describe('a page with two contact forms', () => {
  it('locks and unlocks the pickers in both while one saves', () => {
    document.body.innerHTML = contactForm('jContactForm') + contactForm('jDnDStaffContactForm')
    const savingForm = document.querySelector('.jDnDStaffContactForm')
    const pickersDisabled = () => [...document.querySelectorAll('.jContactField')].map((field) => field.disabled)

    $(savingForm).trigger('ajax:send')
    expect(pickersDisabled()).toEqual([true, true, true, true])

    $(savingForm).trigger('ajax:complete')
    expect(pickersDisabled()).toEqual([false, false, false, false])
  })
})
