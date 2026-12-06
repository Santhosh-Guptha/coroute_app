/* CoRoute operator console v3.62 (switch operatorsV2; canvas docs/design/v3.62_redesign/Operator_Console_Web.dc.html).
   Overview dashboard, Trips & departures (recurring dates up to 60 days ahead, seats per departure, publish checklist),
   Requests (overbooking guard on the server), Live ops (several live trips, SOS on one; NO speed), Team & roles
   (max 10 staff, removal guard), Assign leads (lead per trip or per day, backup lead, clash check), Business details.
   No money anywhere: nothing is collected in CoRoute and there are no links out. Every call goes to /api/operator/:id/* (role checked on
   the server). Server text is always set as text, never as HTML. */
(function () {
  'use strict';
  var C = window.CoRouteOperator;
  if (!C) return;
  var h = C.h, clear = C.clear, api = C.api, toast = C.toast;
  var IST = 330 * 60000;
  var DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var NEUTRAL = 'The operator will share any trip arrangements with you directly.';
  function day(ms) { var d = new Date(Number(ms) + IST); return DAYS[d.getUTCDay()] + ' ' + d.getUTCDate() + ' ' + MONTHS[d.getUTCMonth()]; }
  function hm(ms) { var d = new Date(Number(ms) + IST); return String(d.getUTCHours()).padStart(2, '0') + ':' + String(d.getUTCMinutes()).padStart(2, '0'); }
  function base() { return C.base(); }
  function role() { var S = C.state(); return S.op && S.op.role; }
  function nameOf(p) { return p && p.name ? p.name : null; }
  function table(heads, rows) {
    return h('div.table-wrap', h('table.table', h('thead', h('tr', heads.map(function (x) { return h('th', { scope: 'col', text: x }); }))), h('tbody', rows)));
  }
  function btn(label, kind, onclick, disabled) { return h('button.btn.btn--sm' + (kind ? '.btn--' + kind : ''), { type: 'button', text: label, onclick: onclick, disabled: disabled }); }
  function lines(v) { return String(v || '').split('\n').map(function (s) { return s.trim(); }).filter(Boolean); }

  // ---- which sections exist: probe the v2 dashboard once per operator; off = the 3.56 console only ----
  var legacyOverview = C.sections.overview;
  var v2 = false;
  var probedFor = null;
  function probe() {
    var S = C.state();
    if (!S.opId || probedFor === S.opId) return Promise.resolve(v2);
    probedFor = S.opId;
    return api('GET', base() + '/dashboard').then(function () { v2 = true; }, function () { v2 = false; }).then(function () {
      document.querySelectorAll('#nav a[data-v2]').forEach(function (a) { a.hidden = !v2; });
      var rides = document.querySelector('#nav a[data-section="rides"]');
      if (rides) rides.textContent = v2 ? 'One-off rides' : 'Rides';
      return v2;
    });
  }
  function guard(render) {
    return function (view, arg) {
      probe().then(function (on) {
        if (!on) { clear(view).appendChild(h('div.banner', { text: 'This page needs the new operator tools, which are turned off for now.' })); return; }
        render(view, arg);
      });
    };
  }

  // ==================================================================== OVERVIEW (dashboard)
  C.sections.account = { title: 'Business details', render: function (view, arg) { legacyOverview.render(view, arg); } };
  C.sections.overview = {
    title: 'Overview',
    render: function (view, arg) {
      probe().then(function (on) {
        if (!on) return legacyOverview.render(view, arg);
        view.appendChild(C.loading());
        api('GET', base() + '/dashboard').then(function (d) {
          clear(view);
          view.appendChild(C.pageHead('Overview · ' + day(d.now), d.operator.name + ' · ' + (d.operator.verified ? 'Verified' : 'Not verified yet') + ' · ' + d.operator.typeLabel + ' · you are ' + d.roleLabel,
            h('div.actions', h('a.btn.btn--primary', { href: '#/trips', text: 'New trip' }), h('a.btn', { href: '#/broadcasts', text: 'Broadcast' }))));
          if (!d.operator.verified) view.appendChild(h('div.banner', { text: 'Verification in progress. Your trips stay private drafts until CoRoute checks your business.' }));
          if (d.operator.paused) view.appendChild(h('div.banner.banner--bad', { text: 'Public trips are paused until CoRoute reviews reports. Live rides keep running.' }));
          var attn = d.attention.length;
          view.appendChild(h('div.tiles',
            C.tile('Live now', String(d.live.length), d.live.map(function (x) { return x.title; }).join(', ') || 'no live trips'),
            C.tile('Departures today', String(d.today.length), d.today.filter(function (x) { return x.status === 'SCHEDULED'; }).length + ' later today'),
            C.tile('Next 14 days', String(d.upcoming.length), 'departures'),
            C.tile('Drafts', String(d.drafts.length), d.drafts.map(function (x) { return x.title; }).join(', ') || 'none'),
            C.tile('Seat requests', String(d.requests.asking), d.requests.moves + ' move' + (d.requests.moves === 1 ? '' : 's') + ' asked'),
            C.tile('Needs attention', String(attn), attn ? d.attention[0].text : 'all good')));
          // Today timeline: 5:00 to 21:00, one line per departure, the red line is now.
          var tl = h('div.card', h('div.card__head', h('h2', { text: 'Today' }), h('p', { text: 'Every departure today on one line each; the red line is now (' + hm(d.now) + ').' })));
          var start = 5 * 60, end = 21 * 60;
          var mins = function (ms) { var x = new Date(Number(ms) + IST); return x.getUTCHours() * 60 + x.getUTCMinutes(); };
          var rows = d.today.concat(d.live.filter(function (l) { return !d.today.some(function (t) { return t.rideId === l.rideId; }); }).map(function (l) { return { rideId: l.rideId, title: l.title, startsAt: d.now, status: 'LIVE', lead: l.lead }; }));
          if (!rows.length) tl.appendChild(h('p.muted', { text: 'No departures today.' }));
          rows.forEach(function (x) {
            var live = d.live.find(function (l) { return l.rideId === x.rideId; });
            var left = Math.max(0, Math.min(100, ((mins(x.startsAt) - start) / (end - start)) * 100));
            var bar = h('div', { style: { position: 'relative', height: '10px', background: 'var(--c-surface-2)', 'border-radius': '99px', margin: '6px 0 2px' } },
              h('i', { style: { position: 'absolute', left: left + '%', width: '18%', top: '0', bottom: '0', 'border-radius': '99px', background: live && live.sos ? 'var(--c-sos)' : 'var(--c-brand-fill)' } }),
              h('i', { style: { position: 'absolute', left: Math.max(0, Math.min(100, ((mins(d.now) - start) / (end - start)) * 100)) + '%', width: '2px', top: '-4px', bottom: '-4px', background: 'var(--c-sos)' } }));
            var sub = x.needsLead ? 'Needs a lead' : (nameOf(x.lead) || 'Lead') + (live ? ' · LIVE · ' + live.riders + ' riders' + (live.sos ? ' · SOS open' : live.alerts ? ' · ' + live.alerts + ' alert' : ' · all fine') : ' · ' + hm(x.startsAt));
            tl.appendChild(h('div', { style: { padding: '8px 0', 'border-bottom': '1px solid var(--c-border)' } }, h('b', { text: x.title }), ' ', live && live.sos ? C.chip('SOS', 'bad') : x.needsLead ? C.chip('Needs a lead', 'warn') : null, h('div.small.muted', { text: sub }), bar));
          });
          var next = table(['Date', 'Trip', 'Seats', 'Asking', 'Waiting', 'Lead', 'Backup'], d.upcoming.map(function (x) {
            return h('tr', h('td', { text: day(x.startsAt) + ' ' + hm(x.startsAt) }), h('td', { text: x.title }), h('td', { text: x.taken + ' / ' + x.seats }),
              h('td', { text: String(x.asking) }), h('td', { text: String(x.waiting) }), h('td', { text: nameOf(x.lead) || 'Needs a lead' }), h('td', { text: nameOf(x.backupLead) || 'No backup' }));
          }));
          var at = h('div.card', h('div.card__head', h('h2', { text: 'Needs attention' })));
          if (!d.attention.length) at.appendChild(h('p.muted', { text: 'Nothing needs you right now.' }));
          d.attention.forEach(function (x) {
            var href = { SOS: '#/liveops', NO_LEAD: '#/leads', OVER_ASKED: '#/requests', CLASH: '#/leads' }[x.kind] || '#/overview';
            at.appendChild(h('div', { style: { padding: '8px 0', 'border-bottom': '1px solid var(--c-border)' } }, x.kind === 'SOS' ? C.chip('SOS', 'bad') : null, ' ', h('span', { text: x.text }), ' ', h('a', { href: href, text: x.action })));
          });
          view.appendChild(h('div.grid2', tl, at));
          view.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'Next departures' }), h('a.btn.btn--sm', { href: '#/trips', text: 'All departures' })), next));
        }).catch(function (e) { clear(view).appendChild(C.errorNode(e)); });
      });
    }
  };

  // ==================================================================== TRIPS & DEPARTURES
  var COST_KINDS = [['fuel', 'Fuel'], ['food', 'Food'], ['entry', 'Entry'], ['tolls', 'Tolls'], ['stay', 'Stay'], ['other', 'Other']];
  function tripForm(t) {
    t = t || { title: '', days: 1, seats: 16, conditions: {}, safety: {}, supportVan: {}, itinerary: [], roadCosts: [], faq: [], recurrence: null, earlyJoin: true, opensDaysBefore: 14, pillionSeats: 0 };
    var f = {};
    var inp = function (k, v, type) { f[k] = h('input', { type: type || 'text', value: v === undefined || v === null ? '' : v }); return f[k]; };
    var area = function (k, v, rows) { f[k] = h('textarea', { rows: String(rows || 3) }); f[k].value = v || ''; return f[k]; };
    var chk = function (k, v) { f[k] = h('input', { type: 'checkbox', checked: !!v }); return f[k]; };
    var rec = t.recurrence || {};
    f.weekday = h('select', h('option', { value: '', text: 'No repeat' }), DAYS.map(function (d, i) { return h('option', { value: String(i), text: 'Every ' + d, selected: rec.weekday === i && !!t.recurrence }); }));
    var kinds = h('div.row', COST_KINDS.map(function (k) { var c = h('input', { type: 'checkbox', checked: (t.arrangedKinds || []).indexOf(k[0]) >= 0, 'data-kind': k[0] }); return h('label', c, ' ', k[1]); }));
    f.kinds = kinds;
    var itin = (t.itinerary || []).map(function (d) { return '# ' + (d.title || ('Day ' + d.day)) + '\n' + d.items.map(function (i) { return (i.time ? i.time + ' ' : '') + i.text; }).join('\n'); }).join('\n');
    var body = h('div.stack',
      h('h3', { text: 'Details' }),
      C.field('Trip name', inp('title', t.title)), C.field('Short summary', area('summary', t.summary, 2)),
      h('div.grid2', C.field('Days', inp('days', t.days, 'number')), C.field('Seats per departure (with the lead)', inp('seats', t.seats, 'number'))),
      h('div.grid2', C.field('Starts from', inp('startArea', t.startArea)), C.field('Destination', inp('destinationName', t.destinationName))),
      h('div.grid2', C.field('Meet area (everyone sees this)', inp('meetArea', t.meetArea)), C.field('Exact meet point', inp('meetPoint', t.meetPoint), 'shown only after a seat is confirmed')),
      h('div.grid2', C.field('Meet time', inp('meetTime', t.meetTime || '06:00', 'time')), C.field('Briefing time', inp('briefingTime', t.briefingTime || '', 'time'))),
      C.field('Distance (km, round trip)', inp('distanceKm', t.distanceKm || 0, 'number')),
      h('h3', { text: 'Plan (shared trip planner)' }),
      C.field('Itinerary', area('itinerary', itin, 6), 'one "# Day title" line per day, then "05:30 Meet and briefing" lines'),
      h('h3', { text: 'What is arranged' }),
      C.field('The operator arranges (one per line, no amounts)', area('arranged', (t.arranged || []).join('\n'), 4)),
      C.field('Not arranged (one per line)', area('notArranged', (t.notArranged || []).join('\n'), 3)),
      C.field('Kinds you arrange (no road-cost estimate for these)', kinds),
      C.field('Riders\' own road costs, estimate', area('roadCosts', (t.roadCosts || []).map(function (x) { return x.kind + ' | ' + x.label + ' | ' + x.amount; }).join('\n'), 3), '"fuel | Fuel for your bike | 2100" (plain numbers, nothing is collected in CoRoute)'),
      h('p.privacy-note', { text: 'Riders see: "' + NEUTRAL + '" No amounts, terms or links to other sites on trips.' }),
      h('h3', { text: 'Seats & rules' }),
      h('div.grid2', C.field('Lowest Road cred level', inp('minLevel', (t.conditions || {}).minLevel || 1, 'number')), C.field('Engine (cc) and up', inp('minCc', (t.conditions || {}).minCc || 0, 'number'))),
      h('div.row', h('label', chk('gear', (t.conditions || {}).gear !== false), ' Full riding gear tick'), h('label', chk('papers', (t.conditions || {}).papers !== false), ' Licence and papers tick'), h('label', chk('operatorBikes', (t.conditions || {}).operatorBikes), ' Riders may ask for one of your bikes')),
      C.field('Pace', inp('pace', (t.conditions || {}).pace)),
      h('div.grid2', C.field('Pillion seats per departure (0 = off)', inp('pillionSeats', t.pillionSeats || 0, 'number')), C.field('Opens to everyone (days before)', inp('opensDaysBefore', t.opensDaysBefore || 14, 'number'))),
      h('label', chk('earlyJoin', t.earlyJoin !== false), ' Early join: followers and past riders can ask 48 h earlier (at most 60 % of seats)'),
      h('h3', { text: 'Recurring departures' }),
      h('div.grid3', C.field('Repeats', f.weekday), C.field('From', inp('from', rec.from || '', 'date')), C.field('Until', inp('until', rec.until || '', 'date'))),
      C.field('Skip dates', inp('skip', (rec.skip || []).join(', ')), 'YYYY-MM-DD, comma separated. Departures are created up to 60 days ahead.'),
      h('h3', { text: 'Crew & safety' }),
      h('label', chk('van', (t.supportVan || {}).on), ' Support van'), h('label', chk('bags', (t.supportVan || {}).carriesBags), ' The van carries riders\' bags'),
      C.field('Van note', inp('vanNote', (t.supportVan || {}).note)),
      C.field('Regroup points', area('regroups', ((t.safety || {}).regroups || []).map(function (r) { return r.name + ' | ' + r.km; }).join('\n'), 3), '"Kurnool | 215"'),
      C.field('Weather rule', inp('weatherNote', (t.safety || {}).weatherNote)),
      C.field('Staff kit list (never shown to riders)', area('staffKit', (t.staffKit || []).join('\n'), 3)),
      C.field('Questions (up to 5)', area('faq', (t.faq || []).map(function (x) { return x.q + ' | ' + x.a; }).join('\n'), 3), '"Question | Answer"'));
    function value() {
      var itinerary = [];
      lines(f.itinerary.value).forEach(function (l) {
        if (l.charAt(0) === '#' || !itinerary.length) itinerary.push({ title: l.charAt(0) === '#' ? l.replace(/^#\s*/, '') : '', items: [] });
        if (l.charAt(0) !== '#') { var m = /^(\d{2}:\d{2})\s+(.*)$/.exec(l); itinerary[itinerary.length - 1].items.push(m ? { time: m[1], text: m[2] } : { time: '', text: l }); }
      });
      var wd = f.weekday.value;
      return {
        title: f.title.value, summary: f.summary.value, days: Number(f.days.value) || 1, seats: Number(f.seats.value) || 2, startArea: f.startArea.value,
        destinationName: f.destinationName.value, meetArea: f.meetArea.value, meetPoint: f.meetPoint.value, meetTime: f.meetTime.value, briefingTime: f.briefingTime.value,
        distanceKm: Number(f.distanceKm.value) || 0, itinerary: itinerary, arranged: lines(f.arranged.value), notArranged: lines(f.notArranged.value),
        arrangedKinds: Array.prototype.slice.call(kinds.querySelectorAll('input:checked')).map(function (c) { return c.getAttribute('data-kind'); }),
        roadCosts: lines(f.roadCosts.value).map(function (l) { var p = l.split('|').map(function (s) { return s.trim(); }); return { kind: p[0], label: p[1] || '', amount: Number(p[2]) || 0 }; }),
        conditions: { minLevel: Number(f.minLevel.value) || 1, minCc: Number(f.minCc.value) || 0, gear: f.gear.checked, papers: f.papers.checked, operatorBikes: f.operatorBikes.checked, pace: f.pace.value },
        pillionSeats: Number(f.pillionSeats.value) || 0, opensDaysBefore: Number(f.opensDaysBefore.value) || 14, earlyJoin: f.earlyJoin.checked,
        recurrence: wd === '' ? null : { weekday: Number(wd), from: f.from.value, until: f.until.value, skip: f.skip.value.split(',').map(function (s) { return s.trim(); }).filter(Boolean) },
        supportVan: { on: f.van.checked, carriesBags: f.bags.checked, note: f.vanNote.value },
        safety: { regroups: lines(f.regroups.value).map(function (l) { var p = l.split('|'); return { name: (p[0] || '').trim(), km: Number(p[1]) || 0 }; }), weatherNote: f.weatherNote.value },
        staffKit: lines(f.staffKit.value), faq: lines(f.faq.value).map(function (l) { var p = l.split('|'); return { q: (p[0] || '').trim(), a: (p.slice(1).join('|') || '').trim() }; }),
      };
    }
    return { body: body, value: value };
  }
  function showErr(box, e) { box.hidden = false; box.textContent = e.message + (e.body && e.body.fields ? ' (' + Object.keys(e.body.fields).join(', ') + ')' : ''); }

  C.sections.trips = {
    title: 'Trips & departures',
    render: guard(function (view, arg) {
      view.appendChild(C.loading());
      api('GET', base() + '/trips').then(function (r) {
        clear(view);
        var ops = role() === 'OWNER' || role() === 'CO_ORGANISER';
        view.appendChild(C.pageHead('Trips & departures', 'One trip plan, many dates. Each departure has its own seats, lead and backup lead.',
          ops && C.writable() ? h('div.actions', btn('New trip', 'primary', function () { openTrip(null); })) : null));
        if (!r.verified) view.appendChild(h('div.banner', { text: 'Your business must be verified by CoRoute before trips go public. You can prepare drafts now.' }));
        if (!r.publicType) view.appendChild(h('div.banner', { text: 'Riding clubs host rides as a community, and corporate fleets stay private: this account cannot post public trips.' }));
        var list = h('div.card', h('div.card__head', h('h2', { text: 'Trips' })));
        if (!r.trips.length) list.appendChild(h('p.muted', { text: 'No trips yet.' }));
        r.trips.forEach(function (t) {
          list.appendChild(h('div', { style: { padding: '8px 0', 'border-bottom': '1px solid var(--c-border)' } },
            h('a', { href: '#/trips/' + t.tripId, text: t.title }), ' ', C.chip(t.status === 'PUBLISHED' ? 'Published' : 'Draft', t.status === 'PUBLISHED' ? 'ok' : ''),
            h('div.small.muted', { text: t.days + (t.days === 1 ? ' day' : ' days') + (t.recurring ? ' · repeats' : '') + ' · ' + t.departures + ' departures' })));
        });
        var detail = h('div');
        view.appendChild(h('div.grid2', list, detail));
        if (arg) loadTrip(arg, detail);
      }).catch(function (e) { clear(view).appendChild(C.errorNode(e)); });

      function openTrip(t) {
        var form = tripForm(t);
        var err = h('div.banner.banner--bad', { hidden: true });
        C.dialog({ title: t ? 'Edit trip' : 'New trip', wide: true, body: h('div', err, form.body), actions: [{ label: 'Cancel', value: null }, { label: t ? 'Save' : 'Save draft', kind: 'primary', onClick: function () {
          return api(t ? 'PATCH' : 'POST', base() + '/trips' + (t ? '/' + t.tripId : ''), form.value()).then(function (res) {
            toast(t ? 'Saved.' : 'Draft saved.'); location.hash = '#/trips/' + res.trip.tripId; C.route(); return true;
          }, function (e) { showErr(err, e); return false; });
        } }] });
      }
      function loadTrip(id, box) {
        box.appendChild(C.loading());
        api('GET', base() + '/trips/' + encodeURIComponent(id)).then(function (r) {
          var t = r.trip;
          clear(box);
          var ops = role() === 'OWNER' || role() === 'CO_ORGANISER';
          var chk = h('ul.feat', t.checklist.items.map(function (x) { return h('li' + (x.ok ? '' : '.is-off'), h('span.' + (x.ok ? 'yes' : 'no'), { text: x.ok ? 'Done' : (x.warnOnly ? 'Check' : 'To do') }), h('span', { text: x.label })); }));
          box.appendChild(h('div.card', h('div.card__head', h('h2', { text: t.title }), C.chip(t.status === 'PUBLISHED' ? 'Published' : 'Draft', t.status === 'PUBLISHED' ? 'ok' : '')),
            h('p.muted', { text: (t.days || 1) + ' days · ' + (t.startArea || '') + (t.destinationName ? ' → ' + t.destinationName : '') }),
            h('h3', { text: 'Before it goes public' }), chk,
            h('p.privacy-note', { text: 'No money in CoRoute. Riders see: "' + NEUTRAL + '"' }),
            ops ? h('div.actions',
              btn('Edit', '', function () { openTrip(t); }),
              btn('Duplicate trip', '', function () { api('POST', base() + '/trips/' + t.tripId + '/duplicate', {}).then(function (x) { toast('Copy saved as a draft.'); location.hash = '#/trips/' + x.trip.tripId; C.route(); }).catch(function (e) { toast(e.message, true); }); }),
              t.status === 'PUBLISHED'
                ? btn('Back to draft', '', function () { api('POST', base() + '/trips/' + t.tripId + '/unpublish', {}).then(function () { C.route(); }).catch(function (e) { toast(e.message, true); }); })
                : btn('Publish ' + t.departures.filter(function (d) { return d.status === 'SCHEDULED'; }).length + ' departures', 'primary', function () { api('POST', base() + '/trips/' + t.tripId + '/publish', {}).then(function () { toast('Published.'); C.route(); }).catch(function (e) { toast(e.message, true); }); }, !t.checklist.canPublish)) : null));
          var date = h('input', { type: 'date' });
          var rows = t.departures.map(function (d) {
            var seats = h('input', { type: 'number', value: d.maxRiders, min: '2', style: { width: '70px' }, 'aria-label': 'Seats on ' + day(d.startsAt) });
            var pil = h('input', { type: 'number', value: d.pillionSeats, min: '0', style: { width: '60px' }, 'aria-label': 'Pillion seats on ' + day(d.startsAt) });
            var save = btn('Save', '', function () {
              api('PATCH', base() + '/departures/' + d.rideId, { maxRiders: Number(seats.value), pillionSeats: Number(pil.value) }).then(function () { toast('Seats saved.'); }).catch(function (e) { toast(e.message, true); });
            }, !ops || d.status !== 'SCHEDULED');
            var cancel = btn('Cancel…', 'danger', function () { cancelDeparture(d); }, !ops || d.status !== 'SCHEDULED');
            var status = d.status === 'CANCELLED' ? 'Cancelled' + (d.cancelReason === 'weather' ? ' (weather)' : '') : d.taken >= d.seats ? 'Full' : d.status === 'SCHEDULED' && Date.now() < d.opensAt ? 'Opens ' + day(d.opensAt) : d.status.charAt(0) + d.status.slice(1).toLowerCase();
            return h('tr', h('td', { text: day(d.startsAt) }), h('td', seats, ' ', pil), h('td', { text: d.confirmed + ' confirmed · ' + d.asking + ' asking' + (d.waiting ? ' · ' + d.waiting + ' waiting' : '') }),
              h('td', { text: (nameOf(d.lead) || 'Pick a lead') + (d.leadByDay.length ? ' (per day)' : '') }), h('td', { text: nameOf(d.backupLead) || 'Add a backup' }), h('td', { text: status }), h('td', save, ' ', cancel));
          });
          box.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'Departures' }), h('p', { text: 'Seats: riders with the lead, then pillion seats. Seats can never go below what is already confirmed.' })),
            table(['Departure', 'Seats / pillion', 'Riders', 'Lead', 'Backup lead', 'Status', ''], rows),
            ops ? h('div.row', date, btn('Add a date', '', function () {
              api('POST', base() + '/trips/' + t.tripId + '/departures', { date: date.value }).then(function () { toast('Date added.'); C.route(); }).catch(function (e) { toast(e.message, true); });
            })) : null));
        }).catch(function (e) { clear(box).appendChild(C.errorNode(e)); });
      }
      function cancelDeparture(d) {
        var reason = h('select', [['weather', 'Weather'], ['road_closed', 'Road closed'], ['few_riders', 'Too few riders'], ['other', 'Other']].map(function (o) { return h('option', { value: o[0], text: o[1] }); }));
        var note = h('input', { type: 'text', placeholder: 'Heavy rain warning on the Kurnool stretch.' });
        C.dialog({ title: 'Cancel ' + day(d.startsAt) + '?', body: h('div.stack', C.field('Why', reason), C.field('A line for riders (optional)', note),
          h('p.muted', { text: 'Everyone confirmed, asking, waiting or interested gets a notice. After a weather cancel each confirmed rider gets a seat held for 24 hours on the next date with room, and can move to another date in one tap.' })),
          actions: [{ label: 'Keep it', value: null }, { label: 'Cancel departure', kind: 'danger', onClick: function () {
            return api('POST', base() + '/departures/' + d.rideId + '/cancel', { reason: reason.value, note: note.value }).then(function (r) { toast('Cancelled. ' + r.told + ' riders told' + (r.held ? ', ' + r.held + ' seats held on the next date.' : '.')); C.route(); });
          } }] });
      }
    })
  };

  // ==================================================================== REQUESTS
  C.sections.requests = {
    title: 'Requests',
    render: guard(function (view, arg) {
      view.appendChild(C.loading());
      api('GET', base() + '/requests' + (arg ? '?rideId=' + encodeURIComponent(arg) : '')).then(function (r) {
        clear(view);
        view.appendChild(C.pageHead('Seat requests', r.privacyLine));
        if (!r.departures.length) view.appendChild(h('div.card', h('p.muted', { text: 'No requests waiting.' })));
        r.departures.forEach(function (d) {
          var card = h('div.card', h('div.card__head', h('h2', { text: day(d.startsAt) + ' · ' + d.title }), h('p', { text: d.seatsLeft + ' of ' + d.seats + ' seats left' + (d.pillionSeats ? ' · ' + d.pillionLeft + ' pillion seats left' : '') })));
          if (d.asking.length > d.seatsLeft) card.appendChild(h('div.banner', { text: d.asking.length + ' asking for ' + d.seatsLeft + ' seats. Confirm in any order; once the seats are taken the rest can join the waitlist. CoRoute never lets a departure go past its seats.' }));
          var rows = d.asking.map(function (x) {
            var line = h('select', { 'aria-label': 'Line for ' + x.name }, [['next_time', 'Hope to see you on another date'], ['full', 'The departure is full'], ['conditions', 'Needs a bit more riding first']].map(function (o) { return h('option', { value: o[0], text: o[1] }); }));
            return h('tr', h('td', h('b', { text: x.name }), h('div.small.muted', { text: (x.levelName || 'Rider') + ' · ' + x.km.toLocaleString('en-IN') + ' km' + (x.noShows ? ' · ' + x.noShows + ' no-show (private)' : '') })),
              h('td', { text: { early: 'Early join', past: 'Past rider', follower: 'Follower', new: 'New' }[x.why] }),
              h('td', { text: x.bike === 'operator' ? 'Asks for one of your bikes' : 'Own' + (x.bikeName ? ' · ' + x.bikeName : '') }),
              h('td', { text: x.pillion || (x.pillionPending ? 'Waiting for the pillion to say yes' : '-') }), h('td', { text: [x.gear ? 'Gear ticked' : '', x.papers ? 'Papers ticked' : ''].filter(Boolean).join(', ') || '-' }), h('td', { text: x.note ? '"' + x.note + '"' : '-' }),
              h('td', btn('Confirm', 'primary', function () { decide(d, x, 'confirm'); }, !d.canConfirm || !!x.pillionPending), ' ', line, ' ', btn('Not this time', '', function () { decide(d, x, 'decline', line.value); }, !d.canConfirm)));
          });
          card.appendChild(h('h3', { text: 'Asking' }));
          card.appendChild(rows.length ? table(['Rider', 'Why', 'Bike', 'Pillion', 'Conditions', 'Note', ''], rows) : h('p.muted', { text: 'Nobody asking.' }));
          if (d.moves.length) {
            card.appendChild(h('h3', { text: 'Moves asked' }));
            d.moves.forEach(function (x) {
              card.appendChild(h('div.row', h('b', { text: x.name }), h('span', { text: day(d.startsAt) + ' → ' + x.toDate }),
                btn('Confirm move', 'primary', function () { api('POST', base() + '/departures/' + d.rideId + '/moves/' + x.userId + '/confirm', {}).then(function () { toast('Moved. The freed seat is offered to the first rider waiting (2 h hold).'); C.route(); }).catch(function (e) { toast(e.message, true); }); }, !d.canConfirm),
                btn('Keep ' + day(d.startsAt), '', function () { api('POST', base() + '/departures/' + d.rideId + '/moves/' + x.userId + '/keep', {}).then(function () { C.route(); }).catch(function (e) { toast(e.message, true); }); }, !d.canConfirm)));
            });
          }
          if (d.waitlist.length || d.held.length) {
            card.appendChild(h('h3', { text: 'Waitlist' }));
            card.appendChild(table(['#', 'Rider', 'Since'], d.waitlist.map(function (x, i) { return h('tr', h('td', { text: String(i + 1) }), h('td', { text: x.name }), h('td', { text: day(x.at) })); })
              .concat(d.held.map(function (x) { return h('tr', h('td', { text: 'held' }), h('td', { text: x.name }), h('td', { text: 'until ' + hm(x.holdUntil) })); }))));
            card.appendChild(btn('Offer a seat (2 h)', '', function () { api('POST', base() + '/departures/' + d.rideId + '/waitlist/offer', {}).then(function () { toast('Seat held for 2 hours.'); C.route(); }).catch(function (e) { toast(e.message, true); }); }, !d.canConfirm || !d.waitlist.length));
          }
          view.appendChild(card);
        });
      }).catch(function (e) { clear(view).appendChild(C.errorNode(e)); });
      function decide(d, x, what, line) {
        api('POST', base() + '/departures/' + d.rideId + '/requests/' + x.userId + '/' + what, line ? { line: line } : {})
          .then(function (res) { toast(what === 'confirm' ? 'Seat confirmed. ' + res.seatsLeft + ' left.' : 'Sent "Not this time".'); C.route(); })
          .catch(function (e) { toast(e.message, true); });
      }
    })
  };

  // ==================================================================== LIVE OPS (no speed)
  C.sections.liveops = {
    title: 'Live ops',
    render: guard(function (view) {
      var list = h('div');
      view.appendChild(C.pageHead('Live ops', 'Groups, roles, check-ins and alerts of every live trip. SOS turns only that trip red; other trips keep their own leads.'));
      view.appendChild(list);
      function tick() {
        api('GET', base() + '/ops').then(function (r) {
          clear(list);
          var badge = document.getElementById('ops-badge'); if (badge) badge.hidden = !r.sos;
          if (!r.rides.length) list.appendChild(h('div.card', h('p.muted', { text: 'No live trips right now.' })));
          r.rides.forEach(function (x) {
            var sos = x.alerts.filter(function (a) { return a.sos; });
            var card = h('div.card', { style: x.sos ? { 'border-color': 'var(--c-sos)', 'border-width': '2px' } : {} });
            if (x.sos) card.appendChild(h('div.sos-banner', { role: 'alert' }, h('span.sos-banner__dot'), h('span', { text: 'SOS · ' + sos[0].rider + ' · ' + hm(sos[0].startedAt) + ' · lead and backup told' })));
            card.appendChild(h('div.card__head', h('h2', { text: x.title }), C.chip(x.sos ? 'SOS open' : x.alerts.length ? x.alerts.length + ' alert' : 'All fine', x.sos ? 'bad' : x.alerts.length ? 'warn' : 'ok')));
            card.appendChild(h('p', { text: (nameOf(x.lead) || 'No lead') + ' (lead) · ' + (nameOf(x.backupLead) || 'no backup') + ' (backup lead) · ' + x.riders + ' riders · ' + x.checkedIn + ' checked in' + (x.briefingDone ? ' · briefing done' : '') }));
            card.appendChild(h('p.small.muted', { text: 'Group marks: ' + (x.marks.map(function (m) { return m.role === 'LEAD' ? 'L' : 'S'; }).join(' ') || 'none yet') + '. Groups, roles and alerts only.' }));
            x.alerts.forEach(function (a) {
              card.appendChild(h('div.row', C.chip(a.sos ? 'SOS' : a.alertType, a.sos ? 'bad' : 'warn'), h('span', { text: a.rider + ' · ' + hm(a.startedAt) }),
                a.sos && x.contactsAvailable ? btn('Emergency contact (open SOS, logged)', 'danger', function () { showContact(x, a); }) : null));
            });
            card.appendChild(h('div.actions', btn('Message the trip', '', function () { message(x); })));
            list.appendChild(card);
          });
        }).catch(function (e) { clear(list).appendChild(C.errorNode(e)); });
      }
      tick();
      var timer = setInterval(tick, 10000);
      C.onLeave(function () { clearInterval(timer); });
      function showContact(x, a) {
        api('GET', base() + '/departures/' + x.rideId + '/sos/' + a.alertId).then(function (c) {
          var body = h('div.contact', h('p', { text: c.rider }),
            c.emergencyContact ? h('p', h('span', { text: (c.emergencyContact.name || 'Emergency contact') + ': ' }), h('a', { href: 'tel:' + c.emergencyContact.phone, text: c.emergencyContact.phone })) : h('p', { text: 'No emergency contact saved.' }),
            c.riderPhone ? h('p', h('span', { text: 'Rider: ' }), h('a', { href: 'tel:' + c.riderPhone, text: c.riderPhone })) : null,
            c.medical ? h('p', { text: 'Medical ID: ' + [c.medical.bloodGroup, c.medical.allergies, c.medical.notes].filter(Boolean).join(' · ') }) : null);
          C.dialog({ title: 'Emergency contact', body: h('div', body, h('p.privacy-note', { text: c.notice })) });
        }).catch(function (e) { toast(e.message, true); });
      }
      function message(x) {
        var text = h('textarea', { rows: '3' });
        var presets = h('div.row', [['stop', 'Stop at the next safe spot'], ['regroup', 'Regroup at the next stop'], ['van', 'Support van on the way'], ['clear', 'All clear, ride on']].map(function (p) {
          return btn(p[1], '', function () { text.value = p[1] + '.'; text.dataset.preset = p[0]; text.dataset.presetText = text.value; });
        }));
        C.dialog({ title: 'Message ' + x.title, body: h('div.stack', presets, C.field('Message', text), h('p.privacy-note', { text: 'Goes to the riders as a notice. Trip chat filter: no links, phone numbers or money asks.' })),
          actions: [{ label: 'Cancel', value: null }, { label: 'Send to ' + x.riders + ' riders', kind: 'primary', onClick: function () {
            return api('POST', base() + '/departures/' + x.rideId + '/message', text.dataset.preset && text.value === text.dataset.presetText ? { preset: text.dataset.preset } : { text: text.value }).then(function (r) { toast('Sent to ' + r.sent + '.'); });
          } }] });
      }
    })
  };

  // ==================================================================== TEAM & ROLES
  var MATRIX = [
    ['Create, edit, publish trips', 'yes', 'yes', '-', '-', '-'], ['Confirm seats and moves', 'yes', 'yes', 'opt', '-', '-'],
    ['Assign leads and crew', 'yes', 'yes', '-', '-', '-'], ['Lead or sweep a live trip', 'yes', 'yes', 'yes', 'sweep', '-'],
    ['See live ops and alerts of', 'all', 'all', 'own trips', 'own trips', 'own trips'], ['Emergency contact (open SOS only)', 'yes', 'yes', 'own trips (lead / backup)', '-', '-'],
    ['Team and roles', 'yes', '-', '-', '-', '-'], ['Reports and CSV', 'yes', 'yes', '-', '-', '-'],
  ];
  C.sections.team = {
    title: 'Team & roles',
    render: guard(function (view) {
      view.appendChild(C.loading());
      api('GET', base() + '/staff').then(function (r) {
        clear(view);
        var owner = role() === 'OWNER';
        var user = h('input', { type: 'text', placeholder: 'username', 'aria-label': 'Username' });
        var rsel = h('select', { 'aria-label': 'Role' }, ['MANAGER', 'TRIP_LEAD', 'SUPPORT', 'MECHANIC'].map(function (k) { return h('option', { value: k, text: r.roles[k] }); }));
        view.appendChild(C.pageHead('Team & roles', r.staff.length + ' of ' + r.max + ' staff seats · staff sign in with their own CoRoute account',
          owner ? h('div.row', user, rsel, btn('Invite', 'primary', function () {
            api('POST', base() + '/staff', { username: user.value, role: rsel.value }).then(function () { toast('Added to the team.'); C.route(); }).catch(function (e) { toast(e.message, true); });
          }, r.staff.length >= r.max)) : null));
        var rows = r.staff.map(function (s) {
          var sel = h('select', { 'aria-label': 'Role of ' + s.name, disabled: !owner || s.role === 'OWNER' }, Object.keys(r.roles).filter(function (k) { return k !== 'OWNER' || s.role === 'OWNER'; }).map(function (k) { return h('option', { value: k, text: r.roles[k], selected: k === s.role }); }));
          sel.addEventListener('change', function () { api('PATCH', base() + '/staff/' + encodeURIComponent(s.username), { role: sel.value }).then(function () { toast('Role changed.'); }).catch(function (e) { toast(e.message, true); }); });
          var conf = h('input', { type: 'checkbox', checked: s.canConfirm, disabled: !owner || s.role !== 'TRIP_LEAD', 'aria-label': s.name + ' confirms seats' });
          conf.addEventListener('change', function () { api('PATCH', base() + '/staff/' + encodeURIComponent(s.username), { canConfirm: conf.checked }).catch(function (e) { toast(e.message, true); }); });
          return h('tr', h('td', h('b', { text: s.name }), h('div.small.muted', { text: s.levelName })), h('td', sel), h('td', conf), h('td', { text: String(s.trips30d) }),
            h('td', { text: s.leadingLive ? 'Leading live now' : s.liveNow ? 'Live now' : s.removeAfterRide ? 'Access ends after the ride' : '-' }),
            h('td', owner && s.role !== 'OWNER' ? btn('Remove access', 'danger', function () { remove(s); }) : null));
        });
        view.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'Team' })), table(['Staff', 'Role', 'Confirms seats', 'Trips (30 d)', 'Now', ''], rows)));
        view.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'What each role can do' }), h('p', { text: '"opt" = the owner can grant it per person' })),
          table(['Can', 'Owner', 'Manager', 'Trip lead', 'Sweeper / support', 'Mechanic'], MATRIX.map(function (m) { return h('tr', m.map(function (c, i) { return h(i ? 'td' : 'th', { scope: i ? null : 'row', text: c }); })); }))));
        if (owner) {
          var lvl = h('select', { 'aria-label': 'Lead level for day rides' }, h('option', { value: '4', text: 'Road captain or higher (default)', selected: r.settings.dayRideLeadLevel !== 2 }), h('option', { value: '2', text: 'Road rider or higher, day rides only', selected: r.settings.dayRideLeadLevel === 2 }));
          lvl.addEventListener('change', function () { api('PUT', base() + '/settings', { dayRideLeadLevel: Number(lvl.value) }).then(function () { toast('Saved.'); }).catch(function (e) { toast(e.message, true); }); });
          view.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'Lead rule' })), C.field('Trip leads for day rides', lvl), h('p.muted', { text: 'Trips of 2 days or more always need a Road captain or higher.' })));
        }
      }).catch(function (e) { clear(view).appendChild(C.errorNode(e)); });
      function remove(s, mode) {
        api('DELETE', base() + '/staff/' + encodeURIComponent(s.username) + (mode ? '?mode=' + mode : ''), mode ? { mode: mode } : {}).then(function (r) {
          toast(r.afterRide ? 'Access ends when the ride ends.' : 'Removed.' + (r.needsLead ? ' ' + r.needsLead + ' departures need a new lead.' : '')); C.route();
        }).catch(function (e) {
          if (e.code !== 'LEADING_LIVE') return toast(e.message, true);
          C.dialog({ title: 'Remove ' + s.name + ' from the team?', body: h('div', h('p', { text: e.message }), h('p.muted', { text: 'Console and Operator mode access ends at once for everything else. Future departures they lead show "Needs a lead". Riders are told only when a new lead is set. Logged in the audit log.' })),
            actions: [{ label: 'Cancel', value: null }, { label: 'Remove after the ride ends', onClick: function () { remove(s, 'after_ride'); } }, { label: 'Hand over to the backup, then remove', kind: 'primary', onClick: function () { remove(s, 'handover'); } }] });
        });
      }
    })
  };

  // ==================================================================== ASSIGN LEADS
  C.sections.leads = {
    title: 'Assign leads',
    render: guard(function (view) {
      view.appendChild(C.loading());
      Promise.all([api('GET', base() + '/staff'), api('GET', base() + '/trips')]).then(function (res) {
        var staff = res[0].staff;
        return Promise.all(res[1].trips.map(function (t) { return api('GET', base() + '/trips/' + t.tripId); })).then(function (trips) {
          clear(view);
          view.appendChild(C.pageHead('Assign leads', 'Lead for the whole trip or per day. The lead gets the Lead role in the live ride automatically; the backup lead and ops are told.'));
          var rows = [];
          var horizon = Date.now() + 30 * 86400000;
          trips.forEach(function (tr) {
            var t = tr.trip;
            t.departures.filter(function (d) { return d.status === 'SCHEDULED' && d.startsAt < horizon; }).forEach(function (d) { rows.push({ t: t, d: d }); });
          });
          rows.sort(function (a, b) { return a.d.startsAt - b.d.startsAt; });
          var leaders = staff.filter(function (s) { return ['OWNER', 'MANAGER', 'TRIP_LEAD'].indexOf(s.role) >= 0; });
          function pick(list, cur, label) {
            return h('select', { 'aria-label': label }, h('option', { value: '', text: 'Pick' }), list.map(function (s) { return h('option', { value: s.userId, text: s.name + ' · ' + s.roleLabel + (s.levelName ? ' · ' + s.levelName : ''), selected: cur && cur.userId === s.userId }); }));
          }
          var trs = rows.map(function (x) {
            var d = x.d;
            var lead = pick(leaders, d.lead, 'Trip lead'), backup = pick(leaders, d.backupLead, 'Backup lead'), sweep = pick(staff, d.sweeper, 'Sweeper'), mech = pick(staff, d.mechanic || d.support, 'Support or mechanic');
            var perDay = h('input', { type: 'text', placeholder: x.t.days > 1 ? 'day:username, e.g. 3:imran_h' : '', disabled: x.t.days <= 1, 'aria-label': 'Lead per day' });
            perDay.value = d.leadByDay.map(function (l) { return l.day + ':' + l.name; }).join(', ');
            perDay.dataset.orig = perDay.value;
            function save(force) {
              var body = { leadUserId: lead.value || null, backupUserId: backup.value || null, sweeperUserId: sweep.value || null, mechanicUserId: mech.value || null, force: !!force };
              if (perDay.value !== perDay.dataset.orig) body.leadByDay = perDay.value.split(',').map(function (p) { var q = p.split(':'); return { day: Number(q[0]), username: (q[1] || '').trim() }; }).filter(function (q) { return q.day && q.username; });
              api('PUT', base() + '/departures/' + d.rideId + '/crew', body).then(function () { toast('Crew saved. Riders are told the lead by short name.'); }).catch(function (e) {
                if (e.code === 'CREW_CLASH') {
                  return C.confirmDialog('Clash', 'Someone on this crew is on another trip at the same time (' + e.body.clashes.map(function (c) { return c.title + ' ' + day(c.startsAt); }).join(', ') + '). Save anyway?', 'Save anyway').then(function (ok) { if (ok) save(true); });
                }
                toast(e.message, true);
              });
            }
            return h('tr', { style: !d.lead ? { background: 'var(--c-red-soft)' } : {} }, h('td', { text: day(d.startsAt) + ' · ' + hm(d.startsAt) }), h('td', { text: x.t.title + (d.lead ? '' : ' · Needs a lead') }),
              h('td', lead), h('td', perDay), h('td', backup), h('td', sweep), h('td', mech), h('td', btn('Save', 'primary', function () { save(false); })));
          });
          view.appendChild(h('div.card', h('div.card__head', h('h2', { text: 'Crew per departure, next 30 days' })),
            trs.length ? table(['When', 'Trip', 'Trip lead', 'Lead per day', 'Backup lead', 'Sweeper', 'Support / mechanic', ''], trs) : h('p.muted', { text: 'No departures in the next 30 days.' }),
            h('p.privacy-note', { text: 'Trip leads need Road captain or higher (the owner can lower it to Road rider for day rides). Riders are told: "Your trip lead is now …"' })));
        });
      }).catch(function (e) { clear(view).appendChild(C.errorNode(e)); });
    })
  };

  // Request badge in the nav (every 30 s).
  setInterval(function () {
    if (!v2 || !C.state().op) return;
    api('GET', base() + '/dashboard').then(function (d) {
      var b = document.getElementById('req-badge');
      if (b) { b.hidden = !d.requests.asking; b.textContent = String(d.requests.asking); }
      var o = document.getElementById('ops-badge'); if (o) o.hidden = !d.live.some(function (l) { return l.sos; });
    }).catch(function () { /* ignore */ });
  }, 30000);
  window.addEventListener('hashchange', function () { probedFor = probedFor === C.state().opId ? probedFor : null; });
  if (C.state().op) C.route();
})();
