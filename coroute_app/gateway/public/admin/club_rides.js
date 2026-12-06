/* CoRoute web admin: Club rides to check (v3.62, src/club_ride_routes.js admin routes).
   A club's first public ride waits here before it is listed in Explore, and so does a listed ride that riders
   reported three times (hidden). Approve lists it (and later public rides of that club are listed at once);
   Reject keeps it open to the club only, with a short reason for the audit log.
   Only the club name, ride title, meet area, date and who can see it are shown: never the host, riders or reports.
   Text is always set as text. Every action is audited (CLUB_RIDE_APPROVED / CLUB_RIDE_REJECTED, ride id only). */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var SEEN = { members: 'Club members', members_friends: 'Members and their friends', public: 'Public (Explore)' };
  var STATE = { PENDING: ['First public ride', 'warn'], HIDDEN: ['Hidden after reports', 'bad'] };

  function render(view) {
    view.appendChild(ui.pageHead('Club rides to check',
      'A club’s first public ride waits here before it shows in Explore, and so does a ride that riders reported. Approve lists it; Reject keeps it open to the club only.'));
    var body = h('div', ui.loading());
    view.appendChild(body);

    function approve(x) {
      ui.confirm('Approve this ride?', 'It shows in Explore now. Later public rides of ' + (x.clubName || 'this club') + ' are listed at once, after the word check.', 'Approve', false)
        .then(function (ok) {
          if (!ok) return;
          api('POST', '/admin/club-rides/' + encodeURIComponent(x.rideId) + '/review', { approve: true })
            .then(function () { ui.toast('Ride approved.'); load(); })
            .catch(function (e) { ui.toast(e.message, true); });
        });
    }

    function reject(x) {
      var reason = h('input', { type: 'text', maxlength: '200', placeholder: 'Why (kept in the audit log)', 'aria-label': 'Reason' });
      ui.dialog({ title: 'Reject this ride?', body: h('div', h('p', { text: 'The ride stays open to the club, but it is not listed in Explore. The host is told.' }), ui.field('Reason', reason)),
        actions: [{ label: 'Cancel', value: null }, { label: 'Reject', kind: 'danger', onClick: function () {
          var note = reason.value.trim();
          if (!note) { ui.toast('Add a short reason.', true); return false; }
          return api('POST', '/admin/club-rides/' + encodeURIComponent(x.rideId) + '/review', { approve: false, note: note })
            .then(function () { ui.toast('Ride rejected.'); load(); return true; });
        } }] });
    }

    function card(x) {
      var st = STATE[x.state] || [String(x.state || ''), 'muted'];
      var ok = h('button.btn.btn--primary', { type: 'button', text: 'Approve' });
      var no = h('button.btn.btn--danger', { type: 'button', text: 'Reject' });
      ok.addEventListener('click', function () { approve(x); });
      no.addEventListener('click', function () { reject(x); });
      var when = x.startAt ? new Date(x.startAt).toLocaleString() : '';
      return h('article.card.section-gap',
        h('div.cc-card__head', h('h2', { text: x.title || 'Untitled ride' }), h('span.muted.small', { text: x.clubName || '' })),
        h('p', { text: [x.meetArea || '', when].filter(Boolean).join(' · ') }),
        h('div.row', ui.chip(st[0], st[1]), ui.chip(SEEN[x.audience] || 'Club members'), x.status === 'CANCELLED' ? ui.chip('Cancelled', 'muted') : null),
        h('div.row.section-gap', ok, no));
    }

    function load() {
      clear(body).appendChild(ui.loading());
      api('GET', '/admin/club-rides/review').then(function (r) {
        clear(body);
        var list = r.rides || [];
        body.appendChild(h('div.row', ui.tile('To check', String(list.length)),
          ui.tile('First public rides', String(list.filter(function (x) { return x.state === 'PENDING'; }).length)),
          ui.tile('Hidden after reports', String(list.filter(function (x) { return x.state === 'HIDDEN'; }).length))));
        if (!list.length) {
          body.appendChild(h('section.card.section-gap', h('p.muted', { text: 'Nothing to check. A club’s first public ride, and rides that riders report, show up here.' })));
          return;
        }
        list.forEach(function (x) { body.appendChild(card(x)); });
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    load();
  }

  CR.sections.clubrides = { title: 'Club rides to check', render: render };
})();
