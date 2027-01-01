import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import VacancySubmissionForm from '../../app/javascript/controllers/vacancy_submission_form_controller'
import VacancyUnits from '../../app/javascript/controllers/vacancy_units_controller'
import { loadLegacyScript } from './support/legacy'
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

// The form view always renders all four section containers.
const sectionContainer = (name, { html = '', fieldErrors = [] } = {}) =>
  `<div data-vacancy-submission-form-target="${name}" data-field-errors='${attribute(fieldErrors)}'>${html}</div>`

// The ids are 0 for a new submission with nothing chosen.
const mountForm = ({ vacancy, documents, programId = 0, subProgramId = 0, submissionId = 0 } = {}) => mountController('vacancy-submission-form', VacancySubmissionForm, `
  <form data-controller="vacancy-submission-form" data-vacancy-submission-form-programs-value='${attribute(programs)}' data-vacancy-submission-form-initial-program-value="${programId}" data-vacancy-submission-form-initial-sub-program-value="${subProgramId}" data-vacancy-submission-form-vacancy-submission-id-value="${submissionId}">
    <select data-vacancy-submission-form-target="programSelect">
      <option value="">Select a program</option>
      <option value="1">Program</option>
      <option value="2">Program missing from the data</option>
    </select>
    <select disabled data-vacancy-submission-form-target="subProgramSelect"></select>
    ${sectionContainer('routeContainer')}
    ${sectionContainer('requirementsContainer')}
    ${sectionContainer('documentsContainer', documents)}
    ${sectionContainer('vacancyContainer', vacancy)}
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

const queryOf = (request) => Object.fromEntries(new URL(request.url, 'http://test').searchParams)
const requestsFor = (section) => requests.filter((request) => queryOf(request).section === section)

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
    await mountForm()
    choose('programSelect', '1')
  }

  const requestTwice = async () => {
    await mountRequirements()
    choose('subProgramSelect', '12')
    const requirements = requestsFor('requirements')
    expect(requirements.map((request) => queryOf(request).sub_program_id)).toEqual(['11', '12'])
    return requirements
  }

  it('posts the CSRF token as an XHR and loads the matching section into each container', async () => {
    const sections = { route: 'route', requirements: 'requirements', documents: 'required_documents', vacancy: 'vacancy' }
    await mountForm()
    document.body.insertAdjacentHTML('beforeend', '<meta name="csrf-token" content="token">')

    choose('programSelect', '1')
    requests.forEach((request) => request.respond(queryOf(request).section))
    await settle()

    for (const [name, section] of Object.entries(sections)) {
      expect(target(`${name}Container`).textContent).toBe(section)
    }
    expect(requests).toHaveLength(4)
    for (const { options } of requests) {
      expect(options.method).toBe('POST')
      expect(options.headers['X-CSRF-Token']).toBe('token')
      expect(options.headers['X-Requested-With']).toBe('XMLHttpRequest')
    }
  })

  it('shows the placeholder and ignores the pending response when the program is cleared', async () => {
    await mountRequirements()

    choose('programSelect', '')
    requestsFor('requirements')[0].respond('<p>late</p>')
    await settle()

    expect(target('requirementsContainer').textContent).toBe('Select a sub-program to see inherited requirements.')
    expect(requestsFor('requirements')).toHaveLength(1)
  })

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

  it('offers a retry after a 500 response, which loads the section', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    await mountRequirements()

    requestsFor('requirements')[0].respond('<p>Internal Server Error</p>', 500)
    await settle()

    const container = target('requirementsContainer')
    expect(container.querySelector('[role="alert"]').textContent).toBe('This section could not be loaded. Try again')

    container.querySelector('button').click()
    expect(requestsFor('requirements')).toHaveLength(2)
    expect(queryOf(requestsFor('requirements')[1]).sub_program_id).toBe('11')
    requestsFor('requirements')[1].respond('<p>loaded</p>')
    await settle()

    expect(container.innerHTML).toBe('<p>loaded</p>')
  })
})

describe('sections rendered by the page', () => {
  const unitNumber = 'vacancy_submission[units][0][unit_number]'
  const vacancyHtml = `
    <input type="hidden" name="vacancy_submission[units_posted]" value="1">
    <div data-unit-entry><input name="${unitNumber}" value="2B"></div>
  `
  const documents = { html: '<input type="hidden" name="vacancy_submission[required_documents_posted]" value="1">' }
  const saved = { programId: 1, subProgramId: 12, submissionId: 5 }

  it('keeps their entries on page load and requests only the other sections, until the sub-program changes', async () => {
    await mountForm({ vacancy: { html: vacancyHtml }, documents, ...saved })

    expect(target('subProgramSelect').value).toBe('12')
    expect(requests.map(queryOf)).toEqual([
      { sub_program_id: '12', section: 'route', vacancy_submission_id: '5' },
      { sub_program_id: '12', section: 'requirements', vacancy_submission_id: '5' },
    ])
    expect(document.querySelector(`[name="${unitNumber}"]`).value).toBe('2B')

    requests = []
    choose('subProgramSelect', '11')

    expect(requests.map((request) => [queryOf(request).section, queryOf(request).sub_program_id])).toEqual([
      ['route', '11'], ['requirements', '11'], ['required_documents', '11'], ['vacancy', '11'],
    ])
    expect(document.querySelector(`[name="${unitNumber}"]`)).toBeNull()
  })

  it('marks their errors on page load', async () => {
    const fieldErrors = [{ message: 'Unit 1 number is taken', unit_index: 0, field: 'unit_number', field_message: 'is taken' }]

    await mountForm({ vacancy: { html: vacancyHtml, fieldErrors }, documents, ...saved })

    const input = document.querySelector(`[name="${unitNumber}"]`)
    expect(input.classList).toContain('is-invalid')
    expect(input.nextElementSibling.textContent).toBe('is taken')
  })
})

describe('unit errors', () => {
  beforeAll(() => {
    loadLegacyScript('vendor/assets/javascripts/select2.js')
    loadLegacyScript('app/assets/javascripts/select_two.es6')
  })

  const container = () => target('vacancyContainer')
  const field = (name) => container().querySelector(`[name="${name}"]`)

  const loadUnits = async (fieldErrors, html) => {
    const { application } = await mountForm({ vacancy: { fieldErrors } })
    // Starts select2 on the loaded selects, after the form controller has marked the errors.
    application.register('vacancy-units', VacancyUnits)
    choose('programSelect', '1')
    requestsFor('vacancy')[0].respond(html)
    await vi.waitFor(() => expect(container().textContent).not.toContain('Loading…'))
    await settle()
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

  it('shows one message per field, on the visible control of a multi-select requirement', async () => {
    const name = 'vacancy_submission[units][0][name]'
    const variable = 'vacancy_submission[units][0][requirements_attributes][0][variable]'

    await loadUnits(
      [
        { message: 'Unit 1 name is blank', unit_index: 0, field: 'name', field_message: 'is blank' },
        { message: 'Unit 1 rule needs a value', unit_index: 0, field: 'requirements_attributes[0][variable]', field_message: 'needs a value' },
      ],
      `<div data-controller="vacancy-units">
        <div data-vacancy-units-target="list">
          <div data-unit-entry>
            <div><input name="${name}" required value=""></div>
            <div data-req-entry>
              <select class="select2" multiple required data-req-multi-display></select>
              <input type="hidden" name="${variable}" value="">
            </div>
          </div>
        </div>
      </div>`,
    )

    const widget = container().querySelector('.select2-container')
    expect(widget.classList).toContain('is-invalid')
    expect(widget.nextElementSibling.textContent).toBe('needs a value')
    expect([...container().querySelectorAll('.invalid-feedback')].map((el) => el.textContent)).toEqual(['is blank', 'needs a value'])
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

  it('does not apply the errors again after the sub-program changes', async () => {
    await loadUnits([{ message: 'Something else is wrong', unit_index: 0 }], requiredFields)
    expect(field('blank').classList).toContain('is-invalid')
    expect(container().querySelector('.alert')).not.toBeNull()

    choose('subProgramSelect', '12')
    requestsFor('vacancy')[1].respond(`<p>Reloaded</p>${requiredFields}`)
    await vi.waitFor(() => expect(container().textContent).toContain('Reloaded'))

    expect(container().querySelector('.is-invalid, .invalid-feedback, .alert')).toBeNull()
  })

  it('leaves blank required fields unmarked when there are no errors', async () => {
    await loadUnits([], requiredFields)

    expect(container().querySelector('.is-invalid, .invalid-feedback')).toBeNull()
  })
})
