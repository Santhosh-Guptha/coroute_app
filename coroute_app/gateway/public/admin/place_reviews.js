/* CoRoute web admin: Place reviews to check (v3.64, src/road_and_places.js admin routes).
   Reviews whose text was held back by the word check, or that riders reported, with Publish (show again, clears the
   flag and reports) and Hide (takes the review points back). Only the writer's first name is shown. Text is always
   set as text. Every action is audited (MODERATION, review id only). */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var CAT = { food: 'Food', stay: 'Stay', fuel: 'Fuel', break: 'Break', repair: 'Repair', sight: 'Sightseeing' };

  function stars(n) { var r = Math.max(0, Math.min(5, Math.round(Number(n) || 0))); return '\u2605\u2605\u2605\u2605\u2605'.slice(0, r) + '\u2606\u2606\u2606\u2606\u2606'.slice(0, 5 - r); }

  function render(view) {
    view.appendChild(ui.pageHead('Place reviews to check',
      'Reviews held back by the word check or reported by riders. Publish shows a review again; Hide removes it and takes its review points back. Stars count while it waits.'));
    var filter = ui.select([['flagged', 'Flagged or reported'], ['HIDDEN', 'Hidden'], ['all', 'All recent']], 'flagged', { 'aria-label': 'Show' });
    view.appendChild(h('div.row', ui.field('Show', filter)));
    view.lastChild.style.marginBottom = '12px';
    var body = h('div', ui.loading());
    view.appendChild(body);

    function act(x, action) {
      var hide = action === 'hide';
      ui.confirm(hide ? 'Hide this review?' : 'Publish this review?',
        hide ? 'Riders will no longer see it and its review points are taken back.' : 'Riders will see it again, and its reports and flag are cleared.',
        hide ? 'Hide' : 'Publish', hide).then(function (ok) {
        if (!ok) return;
        api('PUT', '/admin/place-reviews/' + encodeURIComponent(x.reviewId), { action: action })
          .then(function () { ui.toast(hide ? 'Review hidden.' : 'Review published.'); load(); })
          .catch(function (e) { ui.toast(e.message, true); });
      });
    }

    function card(x) {
      var chips = h('div.row');
      if (x.flagged) chips.appendChild(ui.chip('Held by word check', 'warn'));
      if (x.reports) chips.appendChild(ui.chip(x.reports + ' report' + (x.reports === 1 ? '' : 's'), 'bad'));
      if (x.status === 'HIDDEN') chips.appendChild(ui.chip('Hidden', 'muted'));
      (x.chips || []).forEach(function (c) { chips.appendChild(ui.chip(String(c))); });
      var pub = h('button.btn', { type: 'button', text: 'Publish' });
      var hide = h('button.btn.btn--danger', { type: 'button', text: 'Hide' });
      pub.addEventListener('click', function () { act(x, 'publish'); });
      hide.addEventListener('click', function () { act(x, 'hide'); });
      if (x.status === 'HIDDEN') hide.disabled = true;
      return h('article.card.section-gap',
        h('div.cc-card__head', h('h2', { text: x.placeName || 'Unnamed place' }),
          h('span.muted.small', { text: (CAT[x.category] || x.category || '') + ' · ' + (x.createdAt ? new Date(x.createdAt).toLocaleString() : '') })),
        h('p', { 'aria-label': (Number(x.rating) || 0) + ' of 5 stars', text: stars(x.rating) + '  by ' + (x.firstName || 'Rider') }),
        x.text ? h('p', { text: x.text }) : h('p.muted.small', { text: 'No text.' }),
        chips, h('div.row.section-gap', pub, hide));
    }

    function load() {
      clear(body).appendChild(ui.loading());
      var v = filter.value;
      var q = v === 'flagged' ? '?flagged=1' : v === 'HIDDEN' ? '?status=HIDDEN' : '';
      api('GET', '/admin/place-reviews' + q).then(function (r) {
        clear(body);
        var list = r.reviews || [];
        body.appendChild(h('div.row', ui.tile('Shown', String(list.length)),
          ui.tile('Reported', String(list.filter(function (x) { return x.reports > 0; }).length)),
          ui.tile('Held by word check', String(list.filter(function (x) { return x.flagged; }).length))));
        if (!list.length) {
          body.appendChild(h('section.card.section-gap', h('p.muted', { text: v === 'flagged' ? 'Nothing to check. Reviews that riders report, or whose words need a look, show up here.' : 'No reviews here.' })));
          return;
        }
        list.forEach(function (x) { body.appendChild(card(x)); });
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    filter.addEventListener('change', load);
    load();
  }

  CR.sections.placereviews = { title: 'Place reviews', render: render };
})();
