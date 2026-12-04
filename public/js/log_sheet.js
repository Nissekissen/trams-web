(function () {
  var sheet = document.getElementById('log-sheet');
  if (!sheet) return;

  var MAX_RESULTS = 3;
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'Maj', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dec'];

  var form = document.getElementById('log-form');
  var dateInput = sheet.querySelector('input[name="ridden_on"]');
  var dateLabel = document.getElementById('log-date-label');
  var search = document.getElementById('log-search');
  var clearButton = document.getElementById('log-search-clear');
  var results = document.getElementById('log-results');
  var empty = document.getElementById('log-empty');
  var count = document.getElementById('log-count');
  var submit = document.getElementById('log-submit');
  var submitLabel = document.getElementById('log-submit-label');
  var modelRadios = Array.from(form.querySelectorAll('input[name="model_filter"]'));
  var rows = Array.from(results.querySelectorAll('.result'));

  function checkedValue(name) {
    var input = form.querySelector('input[name="' + name + '"]:checked');
    return input ? input.value : null;
  }

  // Lower is better, null is no match
  function rank(row, query) {
    var number = row.dataset.number.toLowerCase();
    if (number === query) return 0;
    if (number.startsWith(query)) return 1;
    if (number.includes(query)) return 2;
    if (row.dataset.name.includes(query)) return 3;
    return null;
  }

  function showResults() {
    var query = search.value.trim().toLowerCase();
    var modelId = checkedValue('model_filter');

    var matches = [];
    if (query) {
      rows.forEach(function (row) {
        if (modelId && row.dataset.modelId !== modelId) return;
        var score = rank(row, query);
        if (score !== null) matches.push({ row: row, score: score });
      });
      matches.sort(function (a, b) {
        return a.score - b.score || a.row.dataset.number.localeCompare(b.row.dataset.number, 'sv', { numeric: true });
      });
    }

    var shown = matches.slice(0, MAX_RESULTS).map(function (match) { return match.row; });
    rows.forEach(function (row) {
      row.hidden = shown.indexOf(row) === -1;
      // A tram that is no longer visible must not stay selected
      if (row.hidden) row.querySelector('input').checked = false;
    });
    // Visible rows go first, in rank order
    shown.slice().reverse().forEach(function (row) { results.prepend(row); });

    results.hidden = shown.length === 0;
    empty.hidden = !query || shown.length > 0;
    count.textContent = query ? matches.length + (matches.length === 1 ? ' träff' : ' träffar') : '';
    updateSubmit();
  }

  function updateSubmit() {
    var tram = results.querySelector('input[name="tram_id"]:checked');
    var line = checkedValue('line');
    submit.disabled = !(tram && line);
    submitLabel.textContent = submit.disabled
      ? 'Logga resa'
      : 'Logga resa · ' + tram.closest('.result').dataset.number + ' på linje ' + line;
  }

  // Fill the search field with the picked tram's number, which narrows the list to it
  function pickTram(input) {
    input.checked = true;
    search.value = input.closest('.result').dataset.number;
    showResults();
  }

  function updateDate() {
    if (!dateInput.value) dateInput.value = dateInput.max;
    if (dateInput.value === dateInput.max) {
      dateLabel.textContent = 'Idag';
      return;
    }
    var parts = dateInput.value.split('-').map(Number);
    var text = parts[2] + ' ' + MONTHS[parts[1] - 1];
    if (dateInput.value.slice(0, 4) !== dateInput.max.slice(0, 4)) text += ' ' + parts[0];
    dateLabel.textContent = text;
  }

  // Tapping the selected model again removes the filter
  var selectedModel = null;
  modelRadios.forEach(function (radio) {
    radio.addEventListener('click', function () {
      if (selectedModel === radio) radio.checked = false;
      selectedModel = radio.checked ? radio : null;
      showResults();
    });
  });

  search.addEventListener('input', showResults);
  // Enter picks the top result instead of submitting the form
  search.addEventListener('keydown', function (event) {
    if (event.key !== 'Enter') return;
    event.preventDefault();
    var first = results.querySelector('.result:not([hidden]) input');
    if (first) {
      pickTram(first);
      search.blur();
    }
  });
  clearButton.addEventListener('click', function () {
    search.value = '';
    showResults();
    search.focus();
  });

  form.addEventListener('change', function (event) {
    if (event.target.name === 'tram_id') pickTram(event.target);
    else updateSubmit();
  });

  dateInput.addEventListener('change', updateDate);
  // Desktop browsers only open the picker from the calendar icon, which is invisible here
  dateInput.addEventListener('click', function () {
    if (dateInput.showPicker) dateInput.showPicker();
  });

  document.querySelectorAll('[data-open-log-sheet]').forEach(function (button) {
    button.addEventListener('click', function () { sheet.showModal(); });
  });

  // A click on the backdrop lands on the dialog itself, outside its box
  sheet.addEventListener('click', function (event) {
    if (event.target !== sheet) return;
    var box = sheet.getBoundingClientRect();
    var outside = event.clientY < box.top || event.clientX < box.left || event.clientX > box.right;
    if (outside) sheet.close();
  });

  // Browsers may restore form values when navigating back
  window.addEventListener('pageshow', function () {
    selectedModel = modelRadios.find(function (radio) { return radio.checked; }) || null;
    updateDate();
    showResults();
  });
})();
