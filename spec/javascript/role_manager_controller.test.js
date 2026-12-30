import { describe, expect, it } from 'vitest'
import RoleManager from '../../app/javascript/controllers/role_manager_controller'
import { mountController } from './support/stimulus'

const path = '/admin/roles/batch_update'
const storageKey = `roleManagerState${path}`
const roleIds = [1, 2, 3, 4]
const permissions = ['can_view_all_clients', 'can_edit_all_clients']

const fieldName = (roleId, permission) => `role[${roleId}][${permission}]`

const roleToggle = (roleId) => `
  <input type="checkbox" id="role-toggle-${roleId}" data-role-manager-target="roleToggle" data-role-manager-role-value="${roleId}" data-action="change->role-manager#toggleColumn">
`

const permissionField = (roleId, permission) => `
  <div class="form-check mb-3">
    <input name="${fieldName(roleId, permission)}" type="hidden" value="0">
    <div class="c-checkbox d-flex">
      <input id="${permission}_${roleId}" name="${fieldName(roleId, permission)}" type="checkbox" value="1" data-role-manager-target="individualPermission" data-role-manager-role-value="${roleId}" data-role-manager-permission-value="${permission}" data-action="role-manager#updateState">
    </div>
    <div class="input-status"></div>
  </div>
`

const roleColumn = (roleId) => `
  <div class="role-column hide" data-role-manager-target="roleColumn" data-role-manager-role-value="${roleId}">
    <div class="role-name-header role-column d-flex hide" data-role-manager-target="roleColumn" data-role-manager-role-value="${roleId}"></div>
    <div class="sub-category-wrapper" data-role-manager-target="subCategoryWrapper">
      ${permissions.map((permission) => permissionField(roleId, permission)).join('')}
    </div>
  </div>
`

const mountRoles = () => mountController('role-manager', RoleManager, `
  <div class="card roles" data-controller="role-manager">
    <form action="${path}" data-action="submit->role-manager#disableUnchangedFields">
      <div data-role-manager-target="changeCount"></div>
      <div class="hide" data-role-manager-target="changeButton"><input type="submit" value="Save Changes"></div>
      <input data-role-manager-target="searchInput" data-action="keyup->role-manager#searchPermissions keydown.enter->role-manager#preventSubmit">
      ${roleIds.map(roleToggle).join('')}
      <div data-role-manager-target="inputWrapper" data-role-manager-form-value="${path}">
        ${roleIds.map(roleColumn).join('')}
      </div>
    </form>
  </div>
`)

const checkbox = (roleId, permission) => document.getElementById(`${permission}_${roleId}`)
const toggle = (roleId) => document.getElementById(`role-toggle-${roleId}`)
const count = () => document.querySelector('[data-role-manager-target="changeCount"]').textContent
const saveButton = () => document.querySelector('[data-role-manager-target="changeButton"]')
const columns = (roleId) => [...document.querySelectorAll(`[data-role-manager-target="roleColumn"][data-role-manager-role-value="${roleId}"]`)]
const shownRoles = () => roleIds.filter((roleId) => columns(roleId).every((column) => !column.classList.contains('hide')))
const checkedToggles = () => roleIds.filter((roleId) => toggle(roleId).checked)

describe('pending changes', () => {
  it('counts changed permissions and shows the save button', async () => {
    await mountRoles()

    checkbox(1, 'can_view_all_clients').click()

    expect(count()).toBe('1 change pending')
    expect(saveButton().classList).not.toContain('hide')

    checkbox(2, 'can_edit_all_clients').click()

    expect(count()).toBe('2 changes pending')
  })

  it('clears the count, marker and save button when a permission is changed back', async () => {
    await mountRoles()
    const permission = checkbox(1, 'can_view_all_clients')
    const row = permission.closest('.form-check')

    permission.click()

    expect(row.querySelector('.input-status').textContent).toBe('change pending')
    expect(permission.classList).toContain('dirty')

    permission.click()

    expect(count()).toBe('')
    expect(row.querySelector('.input-status').textContent).toBe('')
    expect(permission.classList).not.toContain('dirty')
    expect(saveButton().classList).toContain('hide')
  })
})

describe('submitting', () => {
  it('leaves only the inputs of a changed permission enabled, even in a hidden role', async () => {
    await mountRoles()
    checkbox(1, 'can_view_all_clients').click()
    toggle(1).click()
    expect(shownRoles()).not.toContain(1)

    document.querySelector('form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }))

    const enabled = [...document.querySelectorAll('[data-role-manager-target="roleColumn"] input')]
      .filter((input) => !input.disabled)
      .map((input) => [input.name, input.type])
    expect(enabled).toEqual([
      [fieldName(1, 'can_view_all_clients'), 'hidden'],
      [fieldName(1, 'can_view_all_clients'), 'checkbox'],
    ])
  })
})

describe('role columns', () => {
  it('shows the first three roles by default', async () => {
    await mountRoles()

    expect(shownRoles()).toEqual([1, 2, 3])
    expect(checkedToggles()).toEqual([1, 2, 3])
  })

  it('restores the saved column choices', async () => {
    localStorage.setItem(storageKey, JSON.stringify([2, 4]))

    await mountRoles()

    expect(shownRoles()).toEqual([2, 4])
    expect(checkedToggles()).toEqual([2, 4])
  })
})
