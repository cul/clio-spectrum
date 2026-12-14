// Keep search URLs short: staff copy, paste and email them.
//
// When a GET form (basic search, advanced search, the publication-date
// range, the Databases browse form) is submitted, leave out parameters
// that mean nothing:
//   utf8=✓                    added by Rails' form_tag
//   commit=...                the name of the button that was clicked
//   search_field=all_fields   the default search field
//   advanced_operator=AND     the default advanced-search operator
//   empty advanced-search rows (adv[N][field] whose adv[N][value] is empty)
//
// This uses the browser's "formdata" event, which edits only the data being
// sent: the form on the page is untouched, so the Back button finds it as
// the user left it.  Browsers without the event send everything, and
// CatalogController#drop_noise_search_params keeps the extras out of every
// link on the results page.
(function () {
  'use strict';

  function cleanSearchEntries(formData) {
    formData.delete('utf8');
    formData.delete('commit');

    if (formData.get('search_field') === 'all_fields') {
      formData.delete('search_field');
    }
    if (formData.get('advanced_operator') === 'AND') {
      formData.delete('advanced_operator');
    }

    // adv[3][value] empty -> drop adv[3][value] and adv[3][field]
    var emptyRows = [];
    formData.forEach(function (value, key) {
      var match = /^adv\[(\d+)\]\[value\]$/.exec(key);
      if (match && String(value).replace(/\s+/g, '') === '') {
        emptyRows.push(match[1]);
      }
    });
    emptyRows.forEach(function (row) {
      formData.delete('adv[' + row + '][value]');
      formData.delete('adv[' + row + '][field]');
    });
  }

  // exposed for the browser console and for tests
  window.CLIO = window.CLIO || {};
  window.CLIO.cleanSearchEntries = cleanSearchEntries;

  // capture phase: seen for every form, whether or not the event bubbles
  document.addEventListener('formdata', function (event) {
    var form = event.target;
    if (!form || !event.formData) return;
    if (String(form.method).toLowerCase() !== 'get') return;
    // never let this get in the way of a search: on any error the form is
    // simply sent as it is, and the server drops the extras
    try {
      cleanSearchEntries(event.formData);
    } catch (e) {
      if (window.console) window.console.log('clean_search_urls: ' + e);
    }
  }, true);
})();
