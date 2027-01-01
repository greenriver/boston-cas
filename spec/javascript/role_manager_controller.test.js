import { beforeEach, describe, expect, it, vi } from 'vitest'
import RoleManager from '../../app/javascript/controllers/role_manager_controller'
import { mountController, stopStimulus } from './support/stimulus'

const path = '/admin/roles/batch_update'
const roleIds = [1, 2, 3, 4]
const permissions = ['can_view_all_clients', 'can_edit_all_clients']

const fieldName = (roleId, permission) => `role[${roleId}][${permission}]`

const roleToggle = (roleId) => `
  <input type="checkbox" id="role-toggle-${roleId}" data-role-manager-target="roleToggle" data-role-manager-role-value="${roleId}" data-action="change->role-manager#toggleColumn">
`

const permissionField = (roleId, permission, granted) => `
  <div class="form-check mb-3">
    <input name="${fieldName(roleId, permission)}" type="hidden" value="0">
    <div class="c-checkbox d-flex">
      <input id="${permission}_${roleId}" name="${fieldName(roleId, permission)}" type="checkbox" value="1" ${granted.includes(fieldName(roleId, permission)) ? 'checked' : ''} data-role-manager-target="individualPermission" data-role-manager-role-value="${roleId}" data-role-manager-permission-value="${permission}" data-action="role-manager#updateState">
      <label class="w-100" for="${permission}_${roleId}">${permission.replaceAll('_', ' ')}</label>
    </div>
    <div class="input-status"></div>
  </div>
`

const roleColumn = (roleId, granted) => `
  <div class="role-column hide" data-role-manager-target="roleColumn" data-role-manager-role-value="${roleId}">
    <div class="role-name-header role-column d-flex hide" data-role-manager-target="roleColumn" data-role-manager-role-value="${roleId}"></div>
    <div class="sub-category-wrapper" data-role-manager-target="subCategoryWrapper">
      ${permissions.map((permission) => permissionField(roleId, permission, granted)).join('')}
    </div>
  </div>
`

// The view shows the change count and save button both above and below the columns.
const changeSummary = `
  <div data-role-manager-target="changeCount"></div>
  <div class="hide" data-role-manager-target="changeButton"><input type="submit" value="Save Changes"></div>
`

const mountRoles = ({ granted = [] } = {}) => mountController('role-manager', RoleManager, `
  <div class="card roles" data-controller="role-manager">
    <form action="${path}" data-action="submit->role-manager#disableUnchangedFields">
      <input type="hidden" name="_method" value="patch">
      <input type="hidden" name="authenticity_token" value="token">
      ${changeSummary}
      <input data-role-manager-target="searchInput" data-action="keyup->role-manager#searchPermissions keydown.enter->role-manager#preventSubmit">
      ${roleIds.map(roleToggle).join('')}
      <div data-role-manager-target="inputWrapper" data-role-manager-form-value="${path}">
        ${roleIds.map((roleId) => roleColumn(roleId, granted)).join('')}
      </div>
      ${changeSummary}
    </form>
  </div>
`)

const checkbox = (roleId, permission) => document.getElementById(`${permission}_${roleId}`)
const toggle = (roleId) => document.getElementById(`role-toggle-${roleId}`)
const counts = () => [...document.querySelectorAll('[data-role-manager-target="changeCount"]')].map((el) => el.textContent)
const saveButtonsHidden = () => [...document.querySelectorAll('[data-role-manager-target="changeButton"]')].map((el) => el.classList.contains('hide'))
const columns = (roleId) => [...document.querySelectorAll(`[data-role-manager-target="roleColumn"][data-role-manager-role-value="${roleId}"]`)]
const shownRoles = () => roleIds.filter((roleId) => columns(roleId).every((column) => !column.classList.contains('hide')))
const checkedToggles = () => roleIds.filter((roleId) => toggle(roleId).checked)

describe('pending changes', () => {
  it('counts changed permissions and shows both save buttons', async () => {
    await mountRoles()

    checkbox(1, 'can_view_all_clients').click()

    expect(counts()).toEqual(['1 change pending', '1 change pending'])
    expect(saveButtonsHidden()).toEqual([false, false])

    checkbox(2, 'can_edit_all_clients').click()

    expect(counts()).toEqual(['2 changes pending', '2 changes pending'])
  })

  it('clears the count, marker and save button when a permission is changed back', async () => {
    await mountRoles()
    const permission = checkbox(1, 'can_view_all_clients')
    const row = permission.closest('.form-check')

    permission.click()

    expect(row.querySelector('.input-status').textContent).toBe('change pending')
    expect(permission.classList).toContain('dirty')

    permission.click()

    expect(counts()).toEqual(['', ''])
    expect(row.querySelector('.input-status').textContent).toBe('')
    expect(permission.classList).not.toContain('dirty')
    expect(saveButtonsHidden()).toEqual([true, true])
  })
})

describe('submitting', () => {
  const changed = fieldName(1, 'can_view_all_clients')
  const untouched = fieldName(2, 'can_edit_all_clients')

  it.each([
    { change: 'granted', granted: [untouched], values: ['0', '1'] },
    { change: 'revoked', granted: [untouched, changed], values: ['0'] },
  ])('submits only the $change permission and the form fields, even from a hidden role', async ({ granted, values }) => {
    await mountRoles({ granted })
    checkbox(1, 'can_view_all_clients').click()
    toggle(1).click()
    expect(shownRoles()).not.toContain(1)
    const form = document.querySelector('form')

    form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }))

    expect([...new FormData(form)]).toEqual([
      ['_method', 'patch'],
      ['authenticity_token', 'token'],
      ...values.map((value) => [changed, value]),
    ])
  })
})

describe('role columns', () => {
  it('shows the first three roles by default', async () => {
    await mountRoles()

    expect(shownRoles()).toEqual([1, 2, 3])
    expect(checkedToggles()).toEqual([1, 2, 3])
  })

  it('keeps the column choices for the next visit', async () => {
    await mountRoles()
    toggle(1).click()
    toggle(4).click()
    expect(shownRoles()).toEqual([2, 3, 4])

    stopStimulus()
    await mountRoles()

    expect(shownRoles()).toEqual([2, 3, 4])
    expect(checkedToggles()).toEqual([2, 3, 4])
  })
})

describe('searching permissions', () => {
  const searchInput = () => document.querySelector('[data-role-manager-target="searchInput"]')
  const shownPermissions = (roleId) => permissions.filter((permission) => !checkbox(roleId, permission).closest('.hide'))

  // jsdom has no layout, so without this jQuery's :visible matches nothing.
  beforeEach(() => {
    vi.spyOn(Element.prototype, 'getClientRects').mockImplementation(function () {
      return this.closest('.hide') ? [] : [{}]
    })
  })

  const search = (text) => {
    searchInput().value = text
    searchInput().dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }))
  }

  it('hides the rows that do not match', async () => {
    await mountRoles()
    expect(shownPermissions(1)).toEqual(permissions)

    search('Edi')

    expect(shownPermissions(1)).toEqual(['can_edit_all_clients'])
  })

  it('shows every row and sub-category again when the search drops below three characters', async () => {
    await mountRoles()
    search('Edi')
    expect(shownPermissions(1)).toEqual(['can_edit_all_clients'])

    search('Ed')

    expect(shownPermissions(1)).toEqual(permissions)
    expect(document.querySelectorAll('.sub-category-wrapper.hide')).toHaveLength(0)
  })

  it('does not submit the form on Enter', async () => {
    await mountRoles()
    const enter = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })

    searchInput().dispatchEvent(enter)

    expect(enter.defaultPrevented).toBe(true)
  })
})
