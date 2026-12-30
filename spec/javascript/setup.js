import jquery from 'jquery'
import { afterEach, vi } from 'vitest'
import { stopStimulus } from './support/stimulus'

// Globals that the application's scripts expect the page to provide.
window.$ = jquery
window.jQuery = jquery
window.App = { Form: {} }

afterEach(() => {
  stopStimulus()
  document.body.innerHTML = ''
  localStorage.clear()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})
