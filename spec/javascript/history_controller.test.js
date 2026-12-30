import { afterEach, beforeAll, beforeEach, expect, it, vi } from 'vitest'
import History from '../../app/javascript/controllers/history_controller'
import { loadLegacyScript } from './support/legacy'
import { mountController } from './support/stimulus'

const historyCard = (eventCount, text) => `
  <div class="jHistoryCount" data-controller="history" data-history-events="${eventCount}">
    <select data-history-target="collapseSelect"><option value="all" selected>All</option></select>
    <select multiple data-history-target="contactSelect"></select>
    <select data-history-target="eventSelect"></select>
    <p class="note">${text}</p>
  </div>
`

const shownText = () => document.querySelector('.jDynamicHistory').textContent
const shownNote = () => document.querySelector('.jDynamicHistory .note')?.textContent

const poll = async () => {
  await vi.advanceTimersByTimeAsync(10000)
  await new Promise((resolve) => setTimeout(resolve, 0))
}

const mountHistory = () => mountController('history', History, `
  <div class="jDynamicHistory" data-history-poll="true" data-history-path="/matches/1/history">${historyCard(2, 'first note')}</div>
`)

let responses

beforeAll(() => loadLegacyScript('vendor/assets/javascripts/select2.js'))

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] })
  responses = []
  vi.stubGlobal('fetch', vi.fn(async () => responses.shift()))
})

afterEach(() => {
  vi.useRealTimers()
})

it('replaces the history when the event count changes', async () => {
  await mountHistory()
  responses.push(new Response(historyCard(3, 'second note')))

  await poll()

  expect(fetch).toHaveBeenCalledWith('/matches/1/history')
  expect(shownNote()).toBe('second note')
})

it('keeps the history when a response has no history card, then shows the next update', async () => {
  await mountHistory()
  responses.push(new Response('<h1>Internal Server Error</h1>', { status: 500 }))
  responses.push(new Response(historyCard(3, 'second note')))

  await poll()

  expect(shownNote()).toBe('first note')
  expect(shownText()).not.toContain('Internal Server Error')

  await poll()

  expect(shownNote()).toBe('second note')
})
