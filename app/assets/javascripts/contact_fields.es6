// Contact pickers rendered by contact_manager/_contact_field save on every pick or removal,
// and a successful response replaces every contact form on the page. All contact fields stay
// disabled while a save is in flight: a dropdown opened mid-save is orphaned by the
// replacement, and overlapping saves each re-create the full contact list, duplicating rows.
const contactFormSelector = '.jContactForm, .jDnDStaffContactForm'

// Re-initializes select2 after a save response replaces the contact forms. In a modal the
// dropdown must attach to .modal-content, matching AjaxModal: the form sits inside the
// scrolling .modal-body, and select2 4.0 offsets a dropdown attached there by the body's
// scrollTop.
window.App = window.App || {}
App.initContactSelect2 = function () {
  $(contactFormSelector).find('select.select2').each(function () {
    const $select = $(this)
    const $modalContent = $select.closest('.modal-content')
    $select.select2({ dropdownParent: $modalContent.length ? $modalContent : $select.closest('form') })
  })
}

$(document).on('change', '.jContactField', function () {
  const $input = $(this)
  const val = $input.val()
  if (!val) return

  $('<input type="hidden" class="jContactPending">')
    .attr({ name: $input.data('input-name'), value: val })
    .insertAfter($input)
  $input.closest('form').trigger('submit')
})

$(document).on('click', '.jContactDelete', function (e) {
  e.preventDefault()
  const $form = $(this).closest('form')
  if ($form.hasClass('jContactSaving')) return

  $form.find(`.jContactHidden[value="${$(this).data('contact-id')}"][name="${$(this).data('input-name')}"]`)
    .prop('disabled', true)
    .addClass('jContactRemoving')
  $form.trigger('submit')
})

$(document).on('ajax:send', contactFormSelector, function () {
  $(contactFormSelector).addClass('jContactSaving').find('.jContactField').prop('disabled', true)
})

// Fires only when the form survived the response (validation or server error); on success
// the form has already been replaced. Restores the form to its last saved contacts.
$(document).on('ajax:complete', contactFormSelector, function () {
  $(contactFormSelector).removeClass('jContactSaving').find('.jContactField').prop('disabled', false).val('').trigger('change.select2')
  const $form = $(this)
  $form.find('.jContactPending').remove()
  $form.find('.jContactRemoving').prop('disabled', false).removeClass('jContactRemoving')
})

$(document).on('ajax:error', contactFormSelector, function () {
  const $form = $(this)
  $form.find('.jContactFormErrors').remove()
  $form.prepend('<div class="alert alert-danger jContactFormErrors">Contacts could not be saved. Reload the page to see the current contacts.</div>')
})
