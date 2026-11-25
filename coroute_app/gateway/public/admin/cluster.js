/* CoRoute web admin: "Cluster" (v3.57.9, src/cluster/, docs/CLUSTER_PLACEMENT.md).
   Every VM and Raspberry Pi that reports in: what it has (CPU, RAM, disk, temperature, address), whether it is online,
   what it runs. The admin decides which node handles which feature (intercom, trips, chats, explore, jobs...), with the
   planner's suggestion and a fits / tight / no matrix; saves, applies the suggestion, rolls back, or lets auto mode
   balance it. Live rides and SOS stay on the live node. MASTER_ADMIN only. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var BASE = '/admin/cluster';
  var timer = null;
  var draft = null; // the placement being edited: { serviceId: [nodeId...] }
  var dirty = false;

  function teardown() { if (timer) { clearInterval(timer); timer = null; } }
  function ago(ms) {
    if (!ms) return 'never';
    var s = Math.round((Date.now() - ms) / 1000);
    if (s < 60) return s + ' s ago';
    var m = Math.round(s / 60);
    return m < 90 ? m + ' min ago' : Math.round(m / 60) + ' h ago';
  }
  function uptime(s) { return !s ? '-' : s < 3600 ? Math.round(s / 60) + ' min' : s < 172800 ? Math.round(s / 3600) + ' h' : Math.round(s / 86400) + ' days'; }
  function level(p) { return p >= 92 ? 'bad' : p >= 75 ? 'warn' : 'ok'; }
  function bar(label, pct, text) {
    var p = Math.max(0, Math.min(100, Math.round(pct || 0)));
    return h('div.cl-bar', { title: label + ': ' + text },
      h('div.cl-bar__head', h('span', { text: label }), h('span.mono', { text: text })),
      h('div.cl-bar__track', h('div.cl-bar__fill.is-' + level(p), { style: 'width:' + p + '%' })));
  }
  function nodeStatus(n) {
    if (n.retired) return ui.chip('Retired', 'info');
    if (!n.approved) return ui.chip('Waiting for approval', 'warn');
    return n.online ? ui.chip('Online', 'ok') : ui.chip('Offline · ' + ago(n.lastSeenAt), 'bad');
  }
  function kindLabel(n) {
    var s = n.snap || {};
    var what = s.isPi ? (s.board || 'Raspberry Pi') : (n.cloud ? 'Cloud VM' : 'Home machine');
    return what + ' · ' + (s.arch || '?') + (n.kind === 'gateway' ? ' · gateway ' + (n.role || '') : ' · agent');
  }

  function nodeCard(n, o, reload) {
    var s = n.snap || { cpu: {}, mem: {}, disk: {} };
    var load = (o.suggestion.load[n.nodeId] || {});
    var cur = (o.currentLoad.load[n.nodeId] || {});
    var memUsed = s.mem.totalMb ? Math.round(((s.mem.totalMb - s.mem.availableMb) / s.mem.totalMb) * 100) : 0;
    var diskUsed = s.disk.totalGb ? Math.round(((s.disk.totalGb - s.disk.freeGb) / s.disk.totalGb) * 100) : 0;
    var card = h('div.card.cl-node' + (n.online ? '' : '.is-off'),
      h('div.card__head.row.row--between', h('div', h('h3', { text: n.label || n.nodeId }), h('p.small.muted', { text: kindLabel(n) })), nodeStatus(n)));
    card.appendChild(h('div.cl-specs',
      bar('CPU', (s.cpu.busy || 0) * 100, (s.cpu.cores || '?') + ' cores · ' + Math.round((s.cpu.busy || 0) * 100) + '% busy · load ' + (s.cpu.load1 != null ? s.cpu.load1.toFixed(2) : '-')),
      bar('Memory', memUsed, (s.mem.totalMb ? (s.mem.totalMb / 1024).toFixed(1) + ' GB' : '-') + ' · ' + (s.mem.availableMb || 0) + ' MB free'),
      bar('Disk', diskUsed, (s.disk.totalGb != null ? s.disk.totalGb + ' GB' : '-') + ' · ' + (s.disk.freeGb != null ? s.disk.freeGb + ' GB free' : '-')),
      s.mem.swapTotalMb ? bar('Swap', s.mem.swapTotalMb ? ((s.mem.swapTotalMb - s.mem.swapFreeMb) / s.mem.swapTotalMb) * 100 : 0, s.mem.swapTotalMb + ' MB') : null));
    card.appendChild(h('dl.cl-facts',
      h('dt', { text: 'Capacity' }), h('dd', { text: (n.capacity ? n.capacity.cpu.toFixed(2) : '?') + ' CPU units · ' + (n.capacity ? n.capacity.memMb : '?') + ' MB for CoRoute' }),
      h('dt', { text: 'Temperature' }), h('dd', { text: s.tempC != null ? s.tempC + ' °C' : '-' }),
      h('dt', { text: 'Up for' }), h('dd', { text: uptime(s.uptimeS) + (n.cloud ? '' : Date.now() - (n.firstSeenAt || 0) < 3600000 ? ' · new (availability measured from now)' : ' · available ' + Math.round((n.reliability || 0) * 100) + '% of the time since first seen') }),
      h('dt', { text: 'Route address' }), h('dd.mono', { text: n.addr || 'not set (needed to route traffic here)' }),
      h('dt', { text: 'Runs now' }), h('dd', { text: (cur.services || []).join(', ') || 'nothing placed' }),
      h('dt', { text: 'Load now' }), h('dd', { text: cur.cpuPct != null ? 'CPU ' + cur.cpuPct + '% · memory ' + cur.memPct + '% (estimate)' : '-' }),
      h('dt', { text: 'Suggested' }), h('dd', { text: (load.services || []).join(', ') || '-' }),
      n.process ? h('dt', { text: 'Gateway process' }) : null, n.process ? h('dd', { text: n.process.rssMb + ' MB' }) : null));
    var actions = h('div.row.cl-actions');
    function act(label, body, confirmText) {
      var b = h('button.btn.btn--sm' + (confirmText ? '.btn--ghost' : ''), { type: 'button', text: label });
      b.addEventListener('click', function () {
        var go = function () { api('PUT', BASE + '/nodes/' + encodeURIComponent(n.nodeId), body).then(function () { ui.toast('Saved.'); reload(); }).catch(function (e) { ui.toast(e.message, true); }); };
        if (confirmText) CR.ui.confirm ? CR.ui.confirm(confirmText).then(function (ok) { if (ok) go(); }) : (window.confirm(confirmText) && go()); else go();
      });
      return b;
    }
    if (!n.approved) actions.appendChild(act('Approve', { approved: true }));
    var addrBtn = h('button.btn.btn--sm.btn--ghost', { type: 'button', text: n.addr ? 'Change address' : 'Set address' });
    addrBtn.addEventListener('click', function () {
      var guess = n.addr || (s.addresses && (s.addresses.wg0 || Object.keys(s.addresses).map(function (k) { return s.addresses[k]; })[0])) || '';
      var v = window.prompt('Private or WireGuard address Caddy on vm1 uses to reach ' + n.nodeId + ' (10.x / 172.x / 192.168.x / 100.x):', guess);
      if (v === null) return;
      api('PUT', BASE + '/nodes/' + encodeURIComponent(n.nodeId), { addr: v.trim() }).then(function () { ui.toast('Address saved.'); reload(); }).catch(function (e) { ui.toast(e.message, true); });
    });
    actions.appendChild(addrBtn);
    actions.appendChild(act(n.cloud ? 'Mark as home machine' : 'Mark as cloud', { cloud: !n.cloud }));
    var cpuBtn = h('button.btn.btn--sm.btn--ghost', { type: 'button', text: 'CPU units' });
    cpuBtn.addEventListener('click', function () {
      var v = window.prompt('CPU units this node can give (blank = automatic; a 1 GB OCI micro VM is 0.5, a Pi 5 is 2.4):', n.cpuUnits || '');
      if (v === null) return;
      api('PUT', BASE + '/nodes/' + encodeURIComponent(n.nodeId), { cpuUnits: v.trim() === '' ? null : Number(v) }).then(function () { reload(); }).catch(function (e) { ui.toast(e.message, true); });
    });
    actions.appendChild(cpuBtn);
    if (n.approved && !n.retired) actions.appendChild(act('Retire', { retired: true }, 'Retire ' + n.nodeId + '? Nothing is placed on it any more; its traffic goes to the backup nodes.'));
    if (n.retired) actions.appendChild(act('Bring back', { retired: false }));
    if (!n.online && n.kind !== 'gateway') {
      var rm = h('button.btn.btn--sm.btn--ghost', { type: 'button', text: 'Remove' });
      rm.addEventListener('click', function () {
        if (!window.confirm('Remove ' + n.nodeId + ' from the list? It comes back if it reports again.')) return;
        api('DELETE', BASE + '/nodes/' + encodeURIComponent(n.nodeId)).then(function () { reload(); }).catch(function (e) { ui.toast(e.message, true); });
      });
      actions.appendChild(rm);
    }
    card.appendChild(actions);
    return card;
  }

  function fitChip(f) {
    if (!f) return h('span.cl-fit.is-no', { text: '-' });
    var t = f.fit === 'fits' ? 'fits' : f.fit === 'tight' ? 'tight' : 'no';
    return h('span.cl-fit.is-' + t, { text: t === 'no' ? (f.why || 'no') : t + (f.cpuPct != null ? ' · ' + Math.max(f.cpuPct, f.memPct) + '%' : ''), title: f.why || (f.cpuPct != null ? 'CPU ' + f.cpuPct + '%, memory ' + f.memPct + '% with this service' : '') });
  }

  function placementTable(o, reload) {
    var nodes = o.nodes.filter(function (n) { return !n.retired; });
    var usable = nodes.filter(function (n) { return n.approved; });
    var tb = h('tbody');
    o.services.forEach(function (s) {
      var m = o.measured[s.id] || {};
      var load = [m.rps ? m.rps.toFixed(1) + ' req/s' : null, m.sockets ? m.sockets + ' riders' : null, m.streams ? m.streams + ' talking' : null].filter(Boolean).join(' · ') || 'quiet';
      var cell = h('td');
      if (s.kind === 'live') {
        cell.appendChild(h('span', { text: (o.liveNode || 'no live node') + ' (fixed)' }));
      } else {
        var list = (draft[s.id] || []).slice();
        var slots = list.concat(['']).slice(0, Math.min(4, Math.max(2, list.length + 1)));
        slots.forEach(function (val, i) {
          var opts = [['', i === 0 ? 'Default (vm2, then vm1)' : '-']].concat(usable.map(function (n) {
            var f = (o.fit[s.id] || {})[n.nodeId];
            return [n.nodeId, (n.label || n.nodeId) + (f && f.fit === 'no' ? ' (' + f.why + ')' : f && f.fit === 'tight' ? ' (tight)' : '') + (n.online ? '' : ' · offline')];
          }));
          var sel = ui.select(opts, val, { 'aria-label': s.name + (i === 0 ? ' main node' : ' backup ' + i) });
          sel.addEventListener('change', function () {
            var next = (draft[s.id] || []).slice();
            if (sel.value) next[i] = sel.value; else next.splice(i);
            draft[s.id] = next.filter(function (x, k, a) { return x && a.indexOf(x) === k; });
            dirty = true;
            render(o, reload);
          });
          cell.appendChild(h('div.cl-slot', h('span.small.muted', { text: i === 0 ? 'Main' : 'Backup' }), sel));
        });
      }
      var sug = (o.suggestion.placement[s.id] || []).join(' → ') || '-';
      tb.appendChild(h('tr',
        h('td', h('strong', { text: s.name }), s.cloudOnly ? h('span.chip.chip--info.cl-tag', { text: 'cloud only' }) : null, h('div.small.muted', { text: s.about })),
        h('td.small', { text: s.kind }), h('td.small', { text: load }), cell, h('td.small.mono', { text: sug })));
    });
    return h('div.table-wrap', h('table.table.cl-table',
      h('thead', h('tr', h('th', { text: 'Feature' }), h('th', { text: 'Kind' }), h('th', { text: 'Load now' }), h('th', { text: 'Runs on (in order)' }), h('th', { text: 'Suggested' }))), tb));
  }

  function matrix(o) {
    var nodes = o.nodes.filter(function (n) { return !n.retired; });
    var head = h('tr', h('th', { text: 'Feature' }));
    nodes.forEach(function (n) { head.appendChild(h('th', { text: n.label || n.nodeId })); });
    var tb = h('tbody');
    o.services.forEach(function (s) {
      var tr = h('tr', h('td', { text: s.name }));
      nodes.forEach(function (n) { tr.appendChild(h('td', fitChip((o.fit[s.id] || {})[n.nodeId]))); });
      tb.appendChild(tr);
    });
    return h('div.table-wrap', h('table.table.cl-matrix', h('thead', head), tb));
  }

  function render(o, reload) {
    var body = document.getElementById('cl-body');
    if (!body) return;
    clear(body);
    var online = o.nodes.filter(function (n) { return n.online && n.approved; }).length;
    var waiting = o.nodes.filter(function (n) { return !n.approved && !n.retired; }).length;
    body.appendChild(h('div.chart-grid.cl-tiles',
      ui.tile('Nodes online', String(online), o.nodes.length + ' known' + (waiting ? ' · ' + waiting + ' waiting for approval' : '')),
      ui.tile('Live node', o.liveNode || 'none', 'rides, sockets, SOS'),
      ui.tile('Busiest node now', o.currentLoad.worstPct + '%', 'estimate: saved placement + default routing'),
      ui.tile('With the suggestion', o.suggestion.worstPct + '%', o.suggestion.warnings.length ? o.suggestion.warnings.length + ' note(s)' : 'balanced')));
    if (o.suggestion.warnings.length) {
      var ul = h('ul.srv-notes');
      o.suggestion.warnings.forEach(function (w) { ul.appendChild(h('li', { text: w })); });
      body.appendChild(h('div.card', h('h3', { text: 'Notes from the planner' }), ul));
    }
    var grid = h('div.chart-grid.cl-nodes');
    o.nodes.forEach(function (n) { grid.appendChild(nodeCard(n, o, reload)); });
    body.appendChild(h('section', h('h2.section-gap', { text: 'Machines' }), grid,
      h('p.small.muted', { text: 'A new Raspberry Pi or VM appears here by itself once its node agent runs (deploy/agent). Approve it, set its address, then place features on it.' })));

    var save = h('button.btn', { type: 'button', text: dirty ? 'Save placement' : 'Saved', disabled: !dirty });
    save.addEventListener('click', function () {
      save.disabled = true;
      api('PUT', BASE + '/placement', { services: draft }).then(function (r) { dirty = false; ui.toast('Placement version ' + r.placement.version + ' saved. Caddy applies it within 30 s.'); reload(); })
        .catch(function (e) { save.disabled = false; ui.toast(e.message, true); });
    });
    var apply = h('button.btn.btn--ghost', { type: 'button', text: 'Use the suggestion' });
    apply.addEventListener('click', function () {
      if (!window.confirm('Replace the placement with the suggestion (busiest node ' + o.suggestion.worstPct + '%)?')) return;
      api('POST', BASE + '/apply-suggestion', {}).then(function (r) { dirty = false; draft = null; ui.toast('Suggestion saved as version ' + r.placement.version + '.'); reload(); }).catch(function (e) { ui.toast(e.message, true); });
    });
    var reset = h('button.btn.btn--ghost', { type: 'button', text: 'Undo changes', disabled: !dirty });
    reset.addEventListener('click', function () { draft = null; dirty = false; reload(); });
    body.appendChild(h('section.card.section-gap',
      h('div.card__head.row.row--between', h('div', h('h2', { text: 'Which node handles which feature' }),
        h('p', { text: 'Version ' + o.placement.version + (o.placement.updatedBy ? ' · by ' + o.placement.updatedBy + ' ' + ago(o.placement.updatedAt) : '') + '. The main node gets the traffic; a backup takes over within 30 s; the default nodes always come last.' })),
        h('div.row', reset, apply, save)),
      placementTable(o, reload)));

    body.appendChild(h('section.card.section-gap', h('div.card__head', h('h2', { text: 'What each node can take' }),
      h('p', { text: 'With its current use plus the feature: fits (under 75%), tight (75-92%), or why not.' })), matrix(o)));

    var s = o.settings;
    var auto = h('input', { type: 'checkbox', checked: s.auto, 'aria-label': 'Auto balance' });
    auto.addEventListener('change', function () { api('PUT', BASE + '/settings', { auto: auto.checked }).then(function () { ui.toast(auto.checked ? 'Auto balance is on.' : 'Auto balance is off.'); }).catch(function (e) { auto.checked = !auto.checked; ui.toast(e.message, true); }); });
    var voice = h('input', { type: 'checkbox', checked: s.allowHomeVoice, 'aria-label': 'Allow intercom on home machines' });
    voice.addEventListener('change', function () { api('PUT', BASE + '/settings', { allowHomeVoice: voice.checked }).then(function () { reload(); }).catch(function (e) { voice.checked = !voice.checked; ui.toast(e.message, true); }); });
    var hist = h('div');
    (o.placement.history || []).slice(0, 8).forEach(function (x) {
      var b = h('button.btn.btn--sm.btn--ghost', { type: 'button', text: 'Go back to v' + x.version });
      b.addEventListener('click', function () {
        if (!window.confirm('Go back to placement version ' + x.version + '?')) return;
        api('POST', BASE + '/rollback', { version: x.version }).then(function (r) { draft = null; dirty = false; ui.toast('Back to v' + x.version + ' (saved as v' + r.placement.version + ').'); reload(); }).catch(function (e) { ui.toast(e.message, true); });
      });
      hist.appendChild(h('div.row.cl-hist', h('span.small', { text: 'v' + x.version + ' · ' + (x.updatedBy || '-') + ' · ' + ago(x.updatedAt) }), b));
    });
    body.appendChild(h('section.card.section-gap', h('div.card__head', h('h2', { text: 'Settings and history' })),
      h('label.row.biz-switch', auto, h('span', { text: 'Auto balance: every 5 minutes, use the suggestion when a placed node is gone or the busiest node drops by ' + s.minGain + ' points or more' })),
      h('label.row.biz-switch', voice, h('span', { text: 'Allow intercom on home machines (a Raspberry Pi). Off: intercom stays on cloud VMs.' })),
      hist.childNodes.length ? h('div.section-gap', h('h3', { text: 'Earlier placements' }), hist) : null));
  }

  CR.sections.cluster = {
    title: 'Cluster',
    teardown: function () { teardown(); draft = null; dirty = false; },
    render: function (view) {
      teardown();
      var state = h('span');
      view.appendChild(ui.pageHead('Cluster', 'Every VM and Raspberry Pi: what it has, what it runs, and which features it handles. Refreshes every 15 seconds.', state));
      view.appendChild(h('div#cl-body', ui.loading()));
      function load() {
        api('GET', BASE).then(function (o) {
          if (!draft || !dirty) draft = JSON.parse(JSON.stringify(o.placement.services || {}));
          clear(state).appendChild(ui.chip(o.nodes.filter(function (n) { return n.online && n.approved; }).length + ' online', 'ok'));
          render(o, load);
        }).catch(function (e) { var b = document.getElementById('cl-body'); if (b) clear(b).appendChild(ui.error(e)); });
      }
      load();
      timer = setInterval(function () { if (!dirty) load(); }, 15000);
    },
  };
})();
