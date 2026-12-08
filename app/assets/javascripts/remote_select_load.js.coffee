#= require namespace

App.remoteSelectLoad ||= {}

App.remoteSelectLoad.init = (root) =>
  $(root || document).find('[data-collection-path]').each () ->
    $select = $(this)
    [url, data] = $select.data('collection-path').split('?')
    original_placeholder = $select.attr('placeholder') || 'Please choose'
    loading_placeholder = 'Loading...'
    $select.attr('placeholder', loading_placeholder)
    if $select.hasClass('select2') and $select.hasClass('select2-hidden-accessible')
      $select.select2('destroy')
      new App.Form.Select2Input this, { placeholder: loading_placeholder }
    $.post url, data, (data) =>
      $select.find('option[value!=""]').remove()
      $select.append(data)
      $select.attr('placeholder', original_placeholder)
      if $select.hasClass('select2')
        $modalContent = $select.closest('.modal-content')
        dropdownParent = if $modalContent.length then $modalContent else $select.parent()
        $select.select2('destroy') if $select.hasClass('select2-hidden-accessible')
        new App.Form.Select2Input this, { placeholder: original_placeholder, dropdownParent: dropdownParent }
