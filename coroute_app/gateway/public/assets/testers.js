/* v3.64 /testers: the tester checklist. GET /api/public/tester-checks, POST /api/public/tester-report.
 * Text is set with textContent only. A draft is kept in this browser (localStorage) until the report is sent. */
(function () {
  'use strict';
  var form = document.getElementById('ts-form');
  if (!form) return;
  var box = document.getElementById('ts-checks');
  var KEY = 'coroute.testers.draft.v1';
  var checks = [];
  var state = { results: {}, notes: {} };

  function $(id) { return document.getElementById(id); }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
  function save() {
    try {
      var d = { results: state.results, notes: state.notes, fields: {} };
      ['ts-name', 'ts-contact', 'ts-brand', 'ts-model', 'ts-android', 'ts-build', 'ts-general'].forEach(function (id) { d.fields[id] = $(id).value; });
      d.fields['ts-bigtext'] = $('ts-bigtext').checked;
      localStorage.setItem(KEY, JSON.stringify(d));
    } catch (e) { /* storage blocked: no draft */ }
  }
  function load() {
    try {
      var d = JSON.parse(localStorage.getItem(KEY) || 'null');
      if (!d) return;
      state.results = d.results || {};
      state.notes = d.notes || {};
      Object.keys(d.fields || {}).forEach(function (id) {
        var f = $(id);
        if (!f) return;
        if (f.type === 'checkbox') f.checked = !!d.fields[id]; else f.value = d.fields[id] || '';
      });
    } catch (e) { /* ignore */ }
  }
  function guessDevice() {
    var ua = navigator.userAgent || '';
    var m = /Android ([0-9.]+)/.exec(ua);
    if (m && !$('ts-android').value) $('ts-android').value = m[1];
    var i = /iPhone OS ([0-9_]+)/.exec(ua);
    if (i && !$('ts-android').value) { $('ts-android').value = 'iOS ' + i[1].replace(/_/g, '.'); if (!$('ts-brand').value) $('ts-brand').value = 'iPhone'; }
    var md = /Android [0-9.]+; ([^;)]+)[;)]/.exec(ua);
    if (md && md[1] !== 'K' && !$('ts-model').value) $('ts-model').value = md[1].trim();
  }
  function progress() {
    var done = 0, fails = 0;
    checks.forEach(function (c) { var v = state.results[c.id]; if (v) done++; if (v === 'fail') fails++; });
    $('ts-progress').textContent = done + ' of ' + checks.length + ' checks marked' + (fails ? ', ' + fails + ' with a problem' : '') + '.';
  }

  var LABELS = { pass: 'Works', fail: 'Problem', skip: 'Skip' };
  function renderItem(c) {
    var item = el('div', 'ts-item' + (c.safety ? ' ts-item--safety' : ''));
    var head = el('div', 'ts-item__head');
    var title = el('h3', 'ts-item__title', c.title);
    title.id = 'ts-t-' + c.id;
    head.appendChild(title);
    if (c.safety) head.appendChild(el('span', 'ts-tag', 'Safety'));
    item.appendChild(head);
    item.appendChild(el('p', 'ts-item__how', c.how));
    var choice = el('fieldset', 'ts-choice');
    choice.setAttribute('aria-labelledby', title.id);
    var note = el('textarea', 'form-input form-textarea ts-note');
    note.rows = 2;
    note.maxLength = 500;
    note.placeholder = 'What happened? (steps, what you saw)';
    note.setAttribute('aria-label', 'Note for ' + c.title);
    note.value = state.notes[c.id] || '';
    note.addEventListener('input', function () { state.notes[c.id] = note.value; save(); });
    var labels = {};
    ['pass', 'fail', 'skip'].forEach(function (v) {
      var lab = el('label');
      var input = document.createElement('input');
      input.type = 'radio';
      input.name = 'r-' + c.id;
      input.value = v;
      input.checked = state.results[c.id] === v;
      lab.appendChild(input);
      lab.appendChild(el('span', '', LABELS[v]));
      labels[v] = lab;
      input.addEventListener('change', function () {
        state.results[c.id] = v;
        paint();
        save();
        progress();
      });
      choice.appendChild(lab);
    });
    function paint() {
      ['pass', 'fail', 'skip'].forEach(function (v) { labels[v].className = state.results[c.id] === v ? 'is-' + v : ''; });
      // A note is asked for problems; it stays visible once written.
      note.hidden = !(state.results[c.id] === 'fail' || note.value);
    }
    paint();
    item.appendChild(choice);
    item.appendChild(note);
    return item;
  }

  function render() {
    box.textContent = '';
    box.removeAttribute('aria-busy');
    var groups = [];
    checks.forEach(function (c) { if (groups.indexOf(c.group) < 0) groups.push(c.group); });
    groups.forEach(function (g) {
      var card = el('fieldset', 'ts-card ts-group');
      card.appendChild(el('legend', 'ts-card__title', g));
      checks.filter(function (c) { return c.group === g; }).forEach(function (c) { card.appendChild(renderItem(c)); });
      box.appendChild(card);
    });
    progress();
  }

  function status(t) { $('ts-status').textContent = t || ''; }

  form.addEventListener('input', save);
  form.addEventListener('submit', function (ev) {
    ev.preventDefault();
    status('');
    var body = {
      name: $('ts-name').value, contact: $('ts-contact').value,
      device: { brand: $('ts-brand').value, model: $('ts-model').value, android: $('ts-android').value, appBuild: $('ts-build').value },
      bigText: $('ts-bigtext').checked, results: state.results, notes: state.notes, general: $('ts-general').value,
      website: $('ts-website').value
    };
    if (body.name.trim().length < 2) { status('Enter your first name or a nickname.'); $('ts-name').focus(); return; }
    if (!body.device.brand.trim() && !body.device.model.trim()) { status('Enter your phone brand or model.'); $('ts-brand').focus(); return; }
    var btn = $('ts-submit');
    btn.disabled = true;
    btn.textContent = 'Sending...';
    fetch('/api/public/tester-report', { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json' }, body: JSON.stringify(body), credentials: 'omit', cache: 'no-store' })
      .then(function (r) { return r.json().catch(function () { return {}; }).then(function (j) { return { ok: r.ok, j: j }; }); })
      .then(function (x) {
        if (!x.ok) throw new Error(x.j.error || 'The report could not be sent. Try again.');
        try { localStorage.removeItem(KEY); } catch (e) { /* ignore */ }
        form.hidden = true;
        $('ts-done').hidden = false;
        $('ts-done').scrollIntoView({ block: 'start' });
      })
      .catch(function (e) { status(e.message || 'No connection. Your answers are kept; try again.'); })
      .then(function () { btn.disabled = false; btn.textContent = 'Send my report'; });
  });
  $('ts-again').addEventListener('click', function () {
    state = { results: {}, notes: {} };
    form.reset();
    form.hidden = false;
    $('ts-done').hidden = true;
    render();
    window.scrollTo(0, 0);
  });

  load();
  guessDevice();
  fetch('/api/public/tester-checks', { headers: { Accept: 'application/json' }, cache: 'no-store' })
    .then(function (r) { return r.json(); })
    .then(function (j) { checks = (j && j.checks) || []; render(); })
    .catch(function () {
      box.textContent = '';
      box.appendChild(el('p', 'ts-status', 'The checklist could not load. Check your connection and reload the page.'));
    });
})();
