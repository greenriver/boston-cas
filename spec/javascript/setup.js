import jquery from 'jquery'
import { afterEach, vi } from 'vitest'
import { stopStimulus, takeErrors } from './support/stimulus'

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

  // Thrown after the cleanup, so a failing test leaves nothing behind for the next one.
  const [error] = takeErrors()
  if (error) throw error
})
