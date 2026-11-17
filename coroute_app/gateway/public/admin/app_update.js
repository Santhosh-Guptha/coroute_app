/* CoRoute web admin: App update (v3.63, src/app_update.js).
   Minimum build: phones below it must update (the app shows the update screen; never during a ride, an SOS or a crash
   alarm: it waits until the ride is over). Latest build: phones below it get a "new version" banner they can close.
   Optional message for riders. The server's MIN_APP_BUILD is a floor this page cannot go below. MASTER_ADMIN; audited.
   Shows how many riders (active in the last 30 days) a minimum would force to update. Text is always set as text. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;

  function belowCount(r, build) {
    var b = r.builds || {};
    // Phones too old to report their build are counted only when the minimum goes above the server floor.
    var n = build > (r.vmFloor || 0) ? (b.older || 0) : 0;
    (b.builds || []).forEach(function (x) { if (x.build < build) n += x.users; });
    return n;
  }

  function render(view) {
    view.appendChild(h('div.cc-hero', h('div', h('p.cc-eyebrow', { text: 'Configuration' }), h('h1', { text: 'App update' }),
      h('p.muted', { text: 'Ask riders to update the app, or make them update. A forced update never interrupts a ride, an SOS or a crash alarm: the phone shows it when the ride is over.' }))));
    var body = h('div', ui.loading());
    view.appendChild(body);
    function load() {
      api('GET', '/admin/app-update').then(function (r) {
        clear(body);
        var min = h('input', { type: 'number', min: String(r.vmFloor || 0), max: '999999', step: '1', value: String(r.minBuild), 'aria-label': 'Minimum build' });
        var latest = h('input', { type: 'number', min: '0', max: '999999', step: '1', value: String(r.latestBuild), 'aria-label': 'Latest build' });
        var msg = h('input', { type: 'text', maxlength: '200', value: r.message || '', placeholder: 'Optional, for example: Important safety fix, please update.', 'aria-label': 'Message for riders' });
        var impact = h('p.small.muted.section-gap');
        function showImpact() {
          var m = parseInt(min.value, 10);
          if (!isFinite(m)) { impact.textContent = ''; return; }
          var n = belowCount(r, m), tot = (r.builds && r.builds.total) || 0;
          impact.textContent = n ? (n + ' of ' + tot + ' riders active in the last 30 days must update before they can use the app again (riders on an unknown old build count here).') : 'No active rider is below this build.';
        }
        min.addEventListener('input', showImpact); showImpact();
        var save = h('button.btn.btn--primary', { type: 'button', text: 'Save' });
        save.addEventListener('click', function () {
          var mb = parseInt(min.value, 10), lb = parseInt(latest.value, 10);
          if (!isFinite(mb) || !isFinite(lb)) { ui.toast('Enter whole build numbers.', true); return; }
          var raising = mb > r.minBuild, n = belowCount(r, mb);
          var go = raising ? ui.confirm('Force update below build ' + mb + '?', n + ' active riders will have to update before they can use the app again. A ride in progress is never interrupted.', 'Force update', true) : Promise.resolve(true);
          go.then(function (ok) {
            if (!ok) return;
            save.disabled = true;
            api('PUT', '/admin/app-update', { minBuild: mb, latestBuild: lb, message: msg.value }).then(function () { ui.toast('Saved. Phones pick this up when the app is next opened or resumed.'); load(); })
              .catch(function (e) { save.disabled = false; ui.toast(e.message, true); });
          });
        });
        var form = h('section.card',
          h('div.cc-card__head', h('h2', { text: 'Update rule' }), r.saved ? ui.chip('Set here', 'info') : ui.chip('Server default', 'muted')),
          ui.field('Minimum build (must update)', min, 'Server floor: ' + r.vmFloor),
          impact,
          ui.field('Latest build (asked to update)', latest, 'Phones below this see a banner they can close (once a day).'),
          ui.field('Message for riders', msg, 'Shown on the update screen and the banner. Up to 200 characters.'),
          h('div.row', save));
        body.appendChild(form);
        var b = r.builds;
        if (b && b.builds) {
          var tbl = h('table.table', h('thead', h('tr', h('th', { text: 'Build' }), h('th', { text: 'Riders (30 days)' }), h('th', { text: 'Status' }))));
          var tb = h('tbody');
          b.builds.forEach(function (x) {
            var st = x.build < r.minBuild ? 'Must update' : (x.build < r.latestBuild ? 'Asked to update' : 'Up to date');
            tb.appendChild(h('tr', h('td', { text: String(x.build) }), h('td', { text: String(x.users) }), h('td', { text: st })));
          });
          if (b.older) tb.appendChild(h('tr', h('td', { text: 'Older (unknown)' }), h('td', { text: String(b.older) }), h('td', { text: 'Must update when the minimum is raised' })));
          tbl.appendChild(tb);
          body.appendChild(h('section.card.section-gap', h('div.cc-card__head', h('h2', { text: 'Builds in use' })), tbl));
        }
        if (r.updatedAt) body.appendChild(h('p.muted.small', { text: 'Last changed ' + new Date(r.updatedAt).toLocaleString() + ' by ' + (r.updatedBy || 'admin') + '.' }));
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    load();
  }

  CR.sections.appupdate = { title: 'App update', render: render };
})();
