/* CoRoute web admin: Feed reports (v3.62, src/feed_routes.js admin routes).
   Posts hidden after riders reported them (three reports, or one "about a minor" report) wait here. Restore puts the
   post back and clears its reports; Remove deletes the post and its photos. Communities that riders reported are
   listed with the count per reason (no action on this page).
   Shown: the post text, kind, where it was posted, report count, why it was hidden and when. Never the author, the
   riders who reported, their notes or any place. Photos load only when the admin presses "Show photos".
   Comments hidden after three reports are listed too (text, report count, reasons, dates): Restore puts the comment
   back and clears its reports; Remove deletes it. Never the writer or the riders who reported.
   Text is always set as text. GET /admin/feed/reports, POST /admin/feed/posts/:postId/review {action},
   POST /admin/feed/comments/:commentId/review {action}. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var KIND = { UPDATE: 'Update', PHOTOS: 'Photos', TRIP: 'Trip', RIDE: 'Ride and route', QUESTION: 'Question' };
  var SCOPE = { crew: 'Community post', rider: 'Rider post' };
  var WHY = { MINOR: ['Reported as about a minor', 'bad'], REPORTS: ['Hidden after reports', 'warn'] };
  var REASON = { SPAM: 'Spam', MINOR: 'About a minor', UNSAFE: 'Unsafe riding', MONEY: 'Asks for money', HATE: 'Hate or abuse',
    NOT_MINE: 'Not their photo', PAID_TOUR: 'Paid tour', IMPERSONATION: 'Pretends to be someone', OTHER: 'Other' };

  function render(view) {
    view.appendChild(ui.pageHead('Feed reports',
      'Posts and comments hidden after riders reported them. Restore puts one back; Remove deletes it (a post with its photos). Reported communities are listed below.'));
    var body = h('div', ui.loading());
    view.appendChild(body);

    function review(x, action) {
      var restore = action === 'restore';
      ui.confirm(restore ? 'Restore this post?' : 'Remove this post?',
        restore ? 'It shows in the feed again and its reports are cleared.' : 'The post and its photos are deleted. This cannot be undone.',
        restore ? 'Restore' : 'Remove', !restore)
        .then(function (ok) {
          if (!ok) return;
          api('POST', '/admin/feed/posts/' + encodeURIComponent(x.postId) + '/review', { action: action })
            .then(function () { ui.toast(restore ? 'Post restored.' : 'Post removed.'); load(); })
            .catch(function (e) { ui.toast(e.message, true); });
        });
    }

    function reviewComment(x, action) {
      var restore = action === 'restore';
      ui.confirm(restore ? 'Restore this comment?' : 'Remove this comment?',
        restore ? 'It shows under the post again and its reports are cleared.' : 'The comment is deleted. This cannot be undone.',
        restore ? 'Restore' : 'Remove', !restore)
        .then(function (ok) {
          if (!ok) return;
          api('POST', '/admin/feed/comments/' + encodeURIComponent(x.commentId) + '/review', { action: action })
            .then(function () { ui.toast(restore ? 'Comment restored.' : 'Comment removed.'); load(); })
            .catch(function (e) { ui.toast(e.message, true); });
        });
    }

    function commentCard(x) {
      var ok = h('button.btn.btn--primary', { type: 'button', text: 'Restore' });
      var no = h('button.btn.btn--danger', { type: 'button', text: 'Remove' });
      ok.addEventListener('click', function () { reviewComment(x, 'restore'); });
      no.addEventListener('click', function () { reviewComment(x, 'remove'); });
      var reasons = Object.keys(x.reasons || {}).map(function (k) { return (REASON[k] || k) + ' x' + x.reasons[k]; }).join(', ');
      var when = x.hiddenAt ? 'Hidden ' + new Date(x.hiddenAt).toLocaleString() : (x.at ? new Date(x.at).toLocaleString() : '');
      return h('article.card.section-gap',
        h('div.cc-card__head', h('h2', { text: 'Comment' }), h('span.muted.small', { text: when })),
        h('p', { text: x.text || '(no text)' }),
        h('div.row', ui.chip('Hidden after reports', 'warn'), ui.chip(String(x.reportCount || 0) + ' report' + (x.reportCount === 1 ? '' : 's'))),
        reasons ? h('p.muted.small', { text: 'Reasons: ' + reasons }) : null,
        h('div.row.section-gap', ok, no));
    }

    // Photos need the admin's sign-in, so they are fetched and shown as data: images (the admin CSP allows data:).
    function showPhotos(x, box, btn) {
      btn.disabled = true;
      (x.photos || []).forEach(function (url) {
        var path = String(url).replace(/^\/api/, '');
        if (!/^\/feed\/photos\/[A-Za-z0-9_-]+$/.test(path)) return;
        api('GET', path, null, { raw: true }).then(function (res) { return res.blob(); }).then(function (b) {
          var fr = new FileReader();
          fr.onload = function () {
            if (!/^data:image\//.test(String(fr.result))) return;
            box.appendChild(h('img', { src: fr.result, alt: 'Reported photo', style: 'max-width:220px;max-height:220px;margin:4px;border-radius:6px' }));
          };
          fr.readAsDataURL(b);
        }).catch(function (e) { ui.toast(e.message || 'Could not load a photo.', true); });
      });
    }

    function postCard(x) {
      var why = WHY[x.hiddenFor] || ['Hidden', 'muted'];
      var ok = h('button.btn.btn--primary', { type: 'button', text: 'Restore' });
      var no = h('button.btn.btn--danger', { type: 'button', text: 'Remove' });
      ok.addEventListener('click', function () { review(x, 'restore'); });
      no.addEventListener('click', function () { review(x, 'remove'); });
      var photos = h('div.row');
      var n = (x.photos || []).length;
      var show = n ? h('button.btn', { type: 'button', text: 'Show photos (' + n + ')' }) : null;
      if (show) show.addEventListener('click', function () { showPhotos(x, photos, show); });
      var when = x.at ? new Date(x.at).toLocaleString() : '';
      return h('article.card.section-gap',
        h('div.cc-card__head', h('h2', { text: KIND[x.kind] || 'Post' }), h('span.muted.small', { text: [SCOPE[x.scope] || '', when].filter(Boolean).join(' · ') })),
        h('p', { text: x.text || '(no text)' }),
        h('div.row', ui.chip(why[0], why[1]), ui.chip(String(x.reportCount || 0) + ' report' + (x.reportCount === 1 ? '' : 's'))),
        show ? h('div.row.section-gap', show) : null, photos,
        h('div.row.section-gap', ok, no));
    }

    function crewRow(c) {
      var reasons = Object.keys(c.reasons || {}).map(function (k) { return (REASON[k] || k) + ' x' + c.reasons[k]; }).join(', ');
      return h('tr', h('td', { text: c.name || '' }), h('td', { text: String(c.count || 0) }), h('td', { text: reasons }));
    }

    function load() {
      clear(body).appendChild(ui.loading());
      api('GET', '/admin/feed/reports').then(function (r) {
        clear(body);
        var posts = r.posts || [];
        var comments = r.comments || [];
        var crews = r.communities || [];
        body.appendChild(h('div.row', ui.tile('Hidden posts', String(posts.length)), ui.tile('Hidden comments', String(comments.length)),
          ui.tile('About a minor', String(posts.filter(function (x) { return x.hiddenFor === 'MINOR'; }).length)),
          ui.tile('Reported communities', String(crews.length))));
        if (!posts.length) body.appendChild(h('section.card.section-gap', h('p.muted', { text: 'No hidden posts. Posts that riders report show up here.' })));
        posts.forEach(function (x) { body.appendChild(postCard(x)); });
        body.appendChild(h('h2.section-gap', { text: 'Hidden comments' }));
        if (!comments.length) body.appendChild(h('section.card.section-gap', h('p.muted', { text: 'No hidden comments. Comments hidden after three reports show up here.' })));
        comments.forEach(function (x) { body.appendChild(commentCard(x)); });
        var sec = h('section.card.section-gap', h('h2', { text: 'Reported communities' }));
        if (!crews.length) sec.appendChild(h('p.muted', { text: 'No community reports.' }));
        else {
          var tb = h('tbody');
          crews.forEach(function (c) { tb.appendChild(crewRow(c)); });
          sec.appendChild(h('table.table', h('thead', h('tr', h('th', { text: 'Community' }), h('th', { text: 'Reports' }), h('th', { text: 'Reasons' }))), tb));
        }
        body.appendChild(sec);
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    load();
  }

  CR.sections.feedreports = { title: 'Feed reports', render: render };
})();
