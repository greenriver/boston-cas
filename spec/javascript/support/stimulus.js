import { Application } from '@hotwired/stimulus'

const mounted = []

export function mountController(identifier, ControllerClass, html) {
  document.body.innerHTML = html
  const element = document.querySelector(`[data-controller~="${identifier}"]`)
  const application = new Application()
  mounted.push({ application, identifier })

  return new Promise((resolve, reject) => {
    // Stimulus catches errors thrown by a controller and passes them here.
    application.handleError = (error) => {
      console.error(error)
      reject(error)
    }
    application.start().then(() => {
      application.register(identifier, ControllerClass)
      const controller = application.getControllerForElementAndIdentifier(element, identifier)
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
