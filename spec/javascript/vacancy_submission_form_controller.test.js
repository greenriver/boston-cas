import { beforeEach, describe, expect, it, vi } from 'vitest'
import VacancySubmissionForm from '../../app/javascript/controllers/vacancy_submission_form_controller'
import { mountController } from './support/stimulus'

const programs = [
  {
    id: 1,
    sub_programs: [
      { id: 11, name: 'Project-Based', is_voucher: false, program_type: 'Project-Based' },
      { id: 12, name: 'Tenant-Based', is_voucher: true, program_type: 'Tenant-Based' },
    ],
  },
]

const attribute = (value) => JSON.stringify(value).replace(/&/g, '&amp;').replace(/'/g, '&#39;')

const mountForm = (containers = '') => mountController('vacancy-submission-form', VacancySubmissionForm, `
  <form data-controller="vacancy-submission-form" data-vacancy-submission-form-programs-value='${attribute(programs)}'>
    <select data-vacancy-submission-form-target="programSelect">
      <option value="">Select a program</option>
      <option value="1">Program</option>
      <option value="2">Program missing from the data</option>
    </select>
    <select disabled data-vacancy-submission-form-target="subProgramSelect"></select>
    ${containers}
  </form>
`)

const target = (name) => document.querySelector(`[data-vacancy-submission-form-target="${name}"]`)

const choose = (targetName, value) => {
  const select = target(targetName)
  select.value = value
  select.dispatchEvent(new Event('change', { bubbles: true }))
}

// The test resolves every response itself, so one turn of the event loop is
// enough for the controller to finish handling it.
const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

let requests

beforeEach(() => {
  requests = []
  vi.stubGlobal('fetch', vi.fn((url, options) => new Promise((resolve, reject) => {
    requests.push({
      url,
      options,
      respond: (html, status = 200) => resolve({ ok: status < 300, status, text: async () => html }),
      fail: reject,
    })
  })))
})

describe('program selection', () => {
  it('fills the sub-program select, and disables it for an unknown program', async () => {
    await mountForm()

    choose('programSelect', '1')

    const sub = target('subProgramSelect')
    expect(sub.disabled).toBe(false)
    expect([...sub.options].map((o) => [o.value, o.text])).toEqual([
      ['11', 'Project-Based'],
      ['12', 'Tenant-Based'],
    ])

    choose('programSelect', '2')

    expect(sub.disabled).toBe(true)
    expect(sub.options).toHaveLength(0)
  })
})

describe('section loading', () => {
  const mountRequirements = async () => {
    await mountForm('<div data-vacancy-submission-form-target="requirementsContainer"></div>')
    choose('programSelect', '1')
  }

  const requestTwice = async () => {
    await mountRequirements()
    choose('subProgramSelect', '12')
    expect(requests.map((r) => new URL(r.url, 'http://test').searchParams.get('sub_program_id'))).toEqual(['11', '12'])
    return requests
  }

  it('keeps the newer response when an older one arrives after it', async () => {
    const [older, newer] = await requestTwice()

    newer.respond('<p>newer</p>')
    await settle()
    older.respond('<p>older</p>')
    await settle()

    expect(target('requirementsContainer').innerHTML).toBe('<p>newer</p>')
  })

  it('keeps the newer response when an older request fails after it', async () => {
    const [older, newer] = await requestTwice()

    newer.respond('<p>newer</p>')
    await settle()
    older.fail(new TypeError('Failed to fetch'))
    await settle()

    expect(target('requirementsContainer').innerHTML).toBe('<p>newer</p>')
  })

  it('shows a reload message for a 500 response', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    await mountRequirements()

    requests[0].respond('<p>Internal Server Error</p>', 500)
    await settle()

    expect(target('requirementsContainer').textContent).toBe('This section could not be loaded. Reload the page to try again.')
  })
})

describe('forwarded unit data', () => {
  it('posts nested values, dropping blank scalars and empty arrays but keeping blank array entries', async () => {
    const forward = {
      units: [
        {
          name: 'A & B = C',
          notes: '',
          floor: null,
          tags: ['x', ''],
          features: [],
          address: { city: 'Boston', zip: '' },
          media_links: [{ url: 'https://example.com/?a=1&b=2', label: '' }],
        },
        { name: 'Second' },
      ],
    }
    await mountForm(`<div data-vacancy-submission-form-target="vacancyContainer" data-forward-params='${attribute(forward)}'></div>`)

    choose('programSelect', '1')

    expect([...requests[0].options.body]).toEqual([
      ['units[0][name]', 'A & B = C'],
      ['units[0][tags][]', 'x'],
      ['units[0][tags][]', ''],
      ['units[0][address][city]', 'Boston'],
      ['units[0][media_links][0][url]', 'https://example.com/?a=1&b=2'],
      ['units[1][name]', 'Second'],
    ])
  })
})

describe('unit errors', () => {
  const container = () => target('vacancyContainer')
  const field = (name) => container().querySelector(`[name="${name}"]`)

  const loadUnits = async (errors, html) => {
    await mountForm(`<div data-vacancy-submission-form-target="vacancyContainer" data-field-errors='${attribute(errors)}'></div>`)
    choose('programSelect', '1')
    requests[0].respond(html)
    await vi.waitFor(() => expect(container().children.length).toBeGreaterThan(0))
  }

  it('marks the input named by a nested field path', async () => {
    const url = 'vacancy_submission[units][0][media_links][0][url]'
    const label = 'vacancy_submission[units][0][media_links][0][label]'

    await loadUnits(
      [{ message: 'Unit 1 link is not valid', unit_index: 0, field: 'media_links[0][url]', field_message: 'is not a web address' }],
      `<div data-unit-entry><div><input name="${url}" value="nope"></div><div><input name="${label}"></div></div>`,
    )

    expect(field(url).classList).toContain('is-invalid')
    expect(field(url).nextElementSibling.textContent).toBe('is not a web address')
    expect(field(label).classList).not.toContain('is-invalid')
    expect(container().querySelector('.alert')).toBeNull()
  })

  it('shows an error with no matching field as text in its unit entry', async () => {
    const message = 'Unit 2 <em>Main St</em> is taken'

    await loadUnits(
      [{ message, unit_index: 1, field: 'missing', field_message: 'is taken' }],
      '<div data-unit-entry></div><div data-unit-entry></div>',
    )

    const [first, second] = container().querySelectorAll('[data-unit-entry]')
    expect(first.textContent).toBe('')
    expect(second.querySelector('.alert').textContent).toBe(message)
    expect(second.querySelector('em')).toBeNull()
  })

  const requiredFields = `
    <div data-unit-entry>
      <div><input name="blank" required value="  "></div>
      <div><select name="choice" required><option value=""></option></select></div>
      <div><input name="filled" required value="1"></div>
      <div><input name="optional"></div>
    </div>
  `

  it('marks blank required fields when there are errors', async () => {
    await loadUnits([{ message: 'Something else is wrong', unit_index: 0 }], requiredFields)

    for (const name of ['blank', 'choice']) {
      expect(field(name).classList).toContain('is-invalid')
      expect(field(name).nextElementSibling.textContent).toBe('This field is required.')
    }
    expect(field('filled').classList).not.toContain('is-invalid')
    expect(field('optional').classList).not.toContain('is-invalid')
  })

  it('leaves blank required fields unmarked when there are no errors', async () => {
    await loadUnits([], requiredFields)

    expect(container().querySelector('.is-invalid, .invalid-feedback')).toBeNull()
  })
})
