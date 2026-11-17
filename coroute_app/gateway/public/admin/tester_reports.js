/* CoRoute web admin: Tester reports (v3.64, src/tester_reports.js; testers fill the website page /testers).
   Per-check totals (Works / Problem / Skip) with SAFETY checks first when they have problems, then every report with
   the phone, results and notes. Delete removes a report (audited). Text is always set as text. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var LABEL = { pass: 'Works', fail: 'Problem', skip: 'Skipped' };
  var KIND = { pass: 'ok', fail: 'bad', skip: 'muted' };

  function phone(r) { var d = r.device || {}; return [d.brand, d.model].filter(Boolean).join(' ') + (d.android ? ' (' + d.android + ')' : ''); }

  function render(view) {
    view.appendChild(h('div.cc-hero', h('div', h('p.cc-eyebrow', { text: 'Website & community' }), h('h1', { text: 'Tester reports' }),
      h('p.muted', { text: 'Reports from closed testers. Share the page ' + location.origin + '/testers with them. No account is needed to send a report.' }))));
    var body = h('div', ui.loading());
    view.appendChild(body);
    function load() {
      api('GET', '/admin/tester-reports').then(function (r) {
        clear(body);
        var phones = {};
        r.reports.forEach(function (x) { phones[phone(x)] = true; });
        body.appendChild(h('div.row', ui.tile('Reports', String(r.total)), ui.tile('Different phones', String(Object.keys(phones).length)),
          ui.tile('Reports with a safety problem', String(r.reports.filter(function (x) { return (x.safetyFails || []).length; }).length))));
        // Per check: problems first (safety before others), then by name.
        var sum = r.summary.slice().sort(function (a, b) {
          var pa = (a.fail ? 2 : 0) + (a.safety && a.fail ? 1 : 0), pb = (b.fail ? 2 : 0) + (b.safety && b.fail ? 1 : 0);
          return pb - pa || a.group.localeCompare(b.group);
        });
        var tb = h('tbody');
        sum.forEach(function (s) {
          var tr = h('tr',
            h('td', h('strong', { text: s.title }), s.safety ? h('span', null, ' ', ui.chip('Safety', 'bad')) : null, h('div.muted.small', { text: s.group })),
            h('td', { text: String(s.pass) }), h('td', null, s.fail ? ui.chip(String(s.fail), 'bad') : '0'), h('td', { text: String(s.skip) }));
          tb.appendChild(tr);
          if (s.notes.length) {
            var ul = h('ul.small');
            s.notes.forEach(function (n) { ul.appendChild(h('li', { text: (LABEL[n.result] || '') + ' - ' + n.name + ', ' + n.device + ': ' + n.text })); });
            tb.appendChild(h('tr', h('td', { colspan: '4' }, ul)));
          }
        });
        body.appendChild(h('section.card.section-gap', h('div.cc-card__head', h('h2', { text: 'By check' })),
          h('div.table-wrap', h('table.table', h('thead', h('tr', h('th', { text: 'Check' }), h('th', { text: 'Works' }), h('th', { text: 'Problem' }), h('th', { text: 'Skipped' }))), tb))));

        var list = h('section.card.section-gap', h('div.cc-card__head', h('h2', { text: 'Reports' })));
        if (!r.reports.length) list.appendChild(h('p.muted', { text: 'No reports yet. Send testers to /testers.' }));
        r.reports.forEach(function (x) {
          var res = h('ul.small');
          r.checks.forEach(function (c) {
            var v = x.results[c.id];
            if (!v) return;
            res.appendChild(h('li', null, ui.chip(LABEL[v], KIND[v]), ' ', c.title, x.notes[c.id] ? h('div.muted', { text: x.notes[c.id] }) : null));
          });
          var del = h('button.btn', { type: 'button', text: 'Delete' });
          del.addEventListener('click', function () {
            ui.confirm('Delete this report?', 'The report from ' + x.name + ' is removed for good.', 'Delete', true).then(function (ok) {
              if (!ok) return;
              api('DELETE', '/admin/tester-reports/' + encodeURIComponent(x.reportId)).then(function () { ui.toast('Report deleted.'); load(); })
                .catch(function (e) { ui.toast(e.message, true); });
            });
          });
          var head = h('summary', null, h('strong', { text: x.name }), ' - ' + phone(x) + ' - ' + new Date(x.at).toLocaleString() + ' - ',
            x.fails ? ui.chip(x.fails + ' problem' + (x.fails === 1 ? '' : 's'), 'bad') : ui.chip('No problems', 'ok'));
          list.appendChild(h('details.section-gap', head,
            h('p.small', { text: 'App: ' + ((x.device && x.device.appBuild) || 'not given') + (x.bigText ? '. Uses a large font.' : '') + (x.contact ? ' Contact: ' + x.contact : '') }),
            res, x.general ? h('p', { text: 'Other: ' + x.general }) : null, h('div.row', del)));
        });
        body.appendChild(list);
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    load();
  }

  CR.sections.testers = { title: 'Tester reports', render: render };
})();
