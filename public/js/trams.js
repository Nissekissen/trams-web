(function () {
  var list = document.getElementById('tram-list');
  if (!list) return;

  var search = document.getElementById('tram-search');
  var clearButton = document.getElementById('tram-search-clear');
  var empty = document.getElementById('tram-empty');
  var emptyText = document.getElementById('tram-empty-text');
  var statusRadios = Array.from(document.querySelectorAll('input[name="status"]'));
  var rows = Array.from(list.querySelectorAll('.tram-row'));
  var groups = Array.from(list.querySelectorAll('.tram-group'));

  function status() {
    var checked = statusRadios.find(function (radio) { return radio.checked; });
    return checked ? checked.value : 'all';
  }

  function update() {
    var query = search.value.trim().toLowerCase();
    var wanted = status();
    var visible = 0;

    rows.forEach(function (row) {
      var matchesQuery = !query || row.dataset.number.includes(query) || row.dataset.name.includes(query);
      var matchesStatus = wanted === 'all' || (wanted === 'ridden') === (row.dataset.ridden === 'true');
      row.hidden = !(matchesQuery && matchesStatus);
      if (!row.hidden) visible++;
    });
    groups.forEach(function (group) {
      group.hidden = !group.querySelector('.tram-row:not([hidden])');
    });

    empty.hidden = visible > 0;
    emptyText.textContent = wanted === 'ridden' && !query ? 'Du har inte åkt några än.' : 'Inga resultat.';
  }

  search.addEventListener('input', update);
  statusRadios.forEach(function (radio) { radio.addEventListener('change', update); });
  clearButton.addEventListener('click', function () {
    search.value = '';
    update();
    search.focus();
  });

  // Browsers may restore the search text and filter when navigating back
  window.addEventListener('pageshow', update);
  update();
})();
