(function () {
  var sheet = document.getElementById('log-sheet');
  if (!sheet) return;

  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'Maj', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dec'];

  var form = document.getElementById('log-form');
  var dateInput = sheet.querySelector('input[name="ridden_on"]');
  var dateLabel = document.getElementById('log-date-label');
  var search = document.getElementById('log-search');
  var clearButton = document.getElementById('log-search-clear');
  var results = document.getElementById('log-results');
  var empty = document.getElementById('log-empty');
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

  // The number field is the source of truth: a tram is selected exactly when the field holds its
  // number. The model filter only narrows the suggestion while the number is incomplete.
  function showResults() {
    var query = search.value.trim().toLowerCase();
    var modelId = checkedValue('model_filter');

    var exact = null;
    var matches = [];
    if (query) {
      rows.forEach(function (row) {
        if (row.dataset.number.toLowerCase() === query) exact = row;
        if (modelId && row.dataset.modelId !== modelId) return;
        var score = rank(row, query);
        if (score !== null) matches.push({ row: row, score: score });
      });
      matches.sort(function (a, b) {
        return a.score - b.score || a.row.dataset.number.localeCompare(b.row.dataset.number, 'sv', { numeric: true });
      });
    }

    var suggestion = exact || (matches.length ? matches[0].row : null);
    rows.forEach(function (row) {
      row.hidden = row !== suggestion;
      row.querySelector('input').checked = row === exact;
    });

    empty.hidden = !!suggestion;
    empty.textContent = query ? 'Ingen spårvagn matchar.' : 'Skriv numret på vagnen du åkte.';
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

  // Tapping the suggestion fills in its number, which selects it
  function pickTram(input) {
    search.value = input.closest('.result').dataset.number;
    showResults();
  }

  function updateDate() {
    if (!dateInput.value) dateInput.value = dateInput.max;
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
  // Enter picks the suggestion instead of submitting the form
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
    search.focus({ preventScroll: true });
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
    button.addEventListener('click', function () {
      sheet.showModal();
      // Opens the number pad on phones; the click is the user gesture that allows it
      search.focus({ preventScroll: true });
      fitToViewport();
    });
  });

  // On phones the keyboard covers the bottom of the layout viewport instead of resizing it, so the
  // sheet is lifted above the keyboard and capped to the space that is left.
  function fitToViewport() {
    var viewport = window.visualViewport;
    if (!viewport || !sheet.open) return;
    var covered = Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop);
    sheet.style.marginBottom = covered + 'px';
    sheet.style.maxHeight = viewport.height * 0.96 + 'px';
  }
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', fitToViewport);
    window.visualViewport.addEventListener('scroll', fitToViewport);
  }
  sheet.addEventListener('close', function () {
    sheet.style.marginBottom = '';
    sheet.style.maxHeight = '';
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
