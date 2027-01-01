import { Application } from '@hotwired/stimulus'

const mounted = []
const laterErrors = []

export function mountController(identifier, ControllerClass, html) {
  document.body.innerHTML = html
  const element = document.querySelector(`[data-controller~="${identifier}"]`)
  const application = new Application()
  mounted.push({ application, identifier })

  return new Promise((resolve, reject) => {
    let connected = false
    // Stimulus catches errors thrown by a controller and passes them here.
    application.handleError = (error) => {
      console.error(error)
      if (connected) laterErrors.push(error)
      else reject(error)
    }
    application.start().then(() => {
      application.register(identifier, ControllerClass)
      const controller = application.getControllerForElementAndIdentifier(element, identifier)
      if (!controller) throw new Error(`No ${identifier} controller connected`)
      connected = true
      resolve({ application, element, controller })
    }).catch(reject)
  })
}

export function stopStimulus() {
  mounted.splice(0).forEach(({ application, identifier }) => {
    // stop() alone does not call the controllers' disconnect().
    application.unload(identifier)
    application.stop()
  })
}

// Returns and forgets the errors controllers raised after mounting.
export const takeErrors = () => laterErrors.splice(0)
