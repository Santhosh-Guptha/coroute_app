/* CoRoute web admin: "Templates" (3.56, 3.57, 3.58.4 Share Kit).
   Edit message, share card, link preview, push, SMS and e-mail templates with {{variables}},
   multi-language tabs (English / Hindi / Telugu), live light & dark e-mail previews, WhatsApp bubble
   preview, and "Test send to me". Saved on the server with versions; API: /api/admin/templates (CR.api). */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;
  var CHANNEL = {
    email: 'E-mail',
    sms: 'SMS',
    push: 'Push',
    webpush: 'Guardian browser',
    message: 'WhatsApp / Share',
    image: 'Share Card',
    og: 'Link Preview',
  };
  var ITEM_LABELS = {
    ride_invite: 'Ride invite',
    planned_trip: 'Planned trip',
    friend_invite: 'Friend invite',
    club_invite: 'Club invite',
    guardian: 'Guardian link',
    ride_report: 'Ride report',
    badge: 'Badge',
  };
  var LANG_LABELS = { en: 'English', hi: 'हिन्दी (Hindi)', te: 'తెలుగు (Telugu)' };

  function smsParts(text) {
    var gsm = /^[\x20-\x7e\n£¥èéùìòÇØøÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ¤¡ÄÖÑÜ§¿äöñüà]*$/.test(text);
    var n = text.length;
    if (gsm) return n <= 160 ? 1 : Math.ceil(n / 153);
    return n <= 70 ? 1 : Math.ceil(n / 67);
  }

  function editor(view, t, onSaved) {
    var langs = (t.languages && t.languages.length) ? t.languages : ['en'];
    var activeLang = 'en';
    var drafts = {};
    langs.forEach(function (l) {
      drafts[l] = Object.assign({}, (t.langs && t.langs[l]) || t.current || {});
    });

    var inputs = {};
    var last = null;
    var problems = h('div.stack');
    var preview = h('div.tp-preview');
    var form = h('div.stack');
    var mailTheme = 'light';

    Object.keys(t.fields).forEach(function (k) {
      var spec = t.fields[k];
      var rows = (k === 'text' || k === 'intro') ? '4' : '3';
      var el = spec.multiline
        ? h('textarea', { rows: rows, maxlength: String(spec.max) })
        : h('input', { type: 'text', maxlength: String(spec.max) });
      el.value = (drafts[activeLang] && drafts[activeLang][k]) || '';
      el.addEventListener('focus', function () { last = el; });
      el.addEventListener('input', function () {
        drafts[activeLang][k] = el.value;
        schedule();
      });
      inputs[k] = el;
      form.appendChild(CR.ui.field(spec.label, el, 'up to ' + spec.max));
    });

    function loadLangIntoInputs(l) {
      activeLang = l;
      Object.keys(inputs).forEach(function (k) {
        inputs[k].value = (drafts[l] && drafts[l][k] != null) ? drafts[l][k] : ((t.langDefaults && t.langDefaults[l] && t.langDefaults[l][k]) || t.defaults[k] || '');
      });
    }

    var langBar = h('div.row.tp-langs');
    if (langs.length > 1) {
      langs.forEach(function (l) {
        var btn = h('button.btn.btn--ghost.btn--sm', {
          type: 'button',
          'aria-pressed': l === activeLang ? 'true' : 'false',
          text: LANG_LABELS[l] || l.toUpperCase(),
          onclick: function () {
            if (l === activeLang) return;
            drafts[activeLang] = fields();
            loadLangIntoInputs(l);
            Array.prototype.forEach.call(langBar.children, function (b, idx) {
              b.setAttribute('aria-pressed', langs[idx] === l ? 'true' : 'false');
            });
            refresh();
          },
        });
        langBar.appendChild(btn);
      });
    }

    var vars = h('div.row');
    t.variables.concat((t.constants || []).map(function (c) { return { name: c, description: 'fixed (site address)' }; })).forEach(function (v) {
      vars.appendChild(h('button.btn.btn--ghost.btn--sm', {
        type: 'button',
        title: v.description || '',
        text: '{{' + v.name + '}}',
        onclick: function () {
          var el = last || inputs[Object.keys(inputs)[0]];
          var s = el.selectionStart || el.value.length, e = el.selectionEnd || el.value.length;
          el.value = el.value.slice(0, s) + '{{' + v.name + '}}' + el.value.slice(e);
          drafts[activeLang] = fields();
          el.focus(); el.selectionStart = el.selectionEnd = s + v.name.length + 4;
          schedule();
        },
      }));
    });
    if (!t.variables.length && !(t.constants || []).length) vars.appendChild(h('span.small.muted', { text: 'This template has no variables.' }));

    function fields() {
      var o = {};
      Object.keys(inputs).forEach(function (k) { o[k] = inputs[k].value; });
      return o;
    }
    var timer = null;
    function schedule() { clearTimeout(timer); timer = setTimeout(refresh, 350); }
    function refresh() {
      api('POST', '/admin/templates/' + encodeURIComponent(t.id) + '/preview', { lang: activeLang, fields: fields() }).then(function (r) {
        clear(problems);
        r.errors.forEach(function (e) { problems.appendChild(h('div.banner.banner--bad', { role: 'alert', text: e })); });
        r.warnings.forEach(function (w) { problems.appendChild(h('div.banner.banner--info', { text: w })); });
        drawPreview(r);
        save.disabled = r.errors.length > 0;
      }).catch(function (e) { clear(problems).appendChild(ui.error(e)); });
    }

    var lastMail = null;
    function drawPreview(r) {
      var rendered = r.rendered || {};
      clear(preview);
      if (r.mail) {
        lastMail = r.mail;
        var hasDark = !!(r.mail.htmlDark || r.mail.html);
        var lightBtn = h('button.btn.btn--ghost.btn--sm', {
          type: 'button',
          'aria-pressed': mailTheme === 'light' ? 'true' : 'false',
          text: 'Light',
          onclick: function () { mailTheme = 'light'; drawPreview(r); },
        });
        var darkBtn = h('button.btn.btn--ghost.btn--sm', {
          type: 'button',
          'aria-pressed': mailTheme === 'dark' ? 'true' : 'false',
          text: 'Dark mode',
          onclick: function () { mailTheme = 'dark'; drawPreview(r); },
        });
        var testBtn = h('button.btn.btn--ghost.btn--sm', {
          type: 'button',
          text: 'Test send to me',
          onclick: function () {
            testBtn.disabled = true;
            api('POST', '/admin/templates/' + encodeURIComponent(t.id) + '/test-send', { lang: activeLang, fields: fields() })
              .then(function (res) {
                testBtn.disabled = false;
                ui.toast(res.sent ? 'Test e-mail sent to your admin e-mail.' : (res.error || 'Could not send test e-mail.'), !res.sent);
              })
              .catch(function (e) { testBtn.disabled = false; ui.toast(e.message, true); });
          },
        });
        var dlBtn = h('button.btn.btn--ghost.btn--sm', {
          type: 'button',
          text: 'Download HTML',
          onclick: function () {
            var htmlOut = (mailTheme === 'dark' && lastMail.htmlDark) ? lastMail.htmlDark : (lastMail.html || '');
            if (htmlOut) CR.download(new Blob([htmlOut], { type: 'text/html' }), t.id + '-' + activeLang + '-' + mailTheme + '.html');
          },
        });
        var bar = h('div.row.tp-mailbar', lightBtn);
        if (hasDark) bar.appendChild(darkBtn);
        bar.appendChild(testBtn);
        bar.appendChild(dlBtn);
        preview.appendChild(bar);

        var shownHtml = (mailTheme === 'dark' && r.mail.htmlDark) ? r.mail.htmlDark : (r.mail.html || '');
        if (shownHtml) {
          var frame = h('iframe.rd-frame.tp-frame', { sandbox: '', title: 'E-mail preview' });
          frame.srcdoc = shownHtml;
          preview.appendChild(h('div.rd-frame-wrap', frame));
        }
        preview.appendChild(h('details.es-more',
          h('summary', { text: 'Subject & plain-text version' }),
          h('div.tp-mail',
            h('div.tp-mail__subject', h('span.muted', { text: 'Subject: ' }), r.mail.subject || ''),
            r.mail.preheader ? h('div.small.muted', { text: 'Preheader: ' + r.mail.preheader }) : '',
            h('pre.tp-mail__text', { text: r.mail.text || '' }))));
        return;
      }

      if (t.channel === 'email') {
        preview.appendChild(h('div.tp-mail',
          h('div.tp-mail__subject', h('span.muted', { text: 'Subject: ' }), rendered.subject),
          h('div.tp-mail__brand', { text: 'CoRoute' }), h('div.tp-mail__heading', { text: rendered.heading }), h('p', { text: rendered.intro }),
          h('div.tp-mail__lines', { text: '(Details and CTA rendered on the server.)' }),
          h('p.small.muted', { text: rendered.footer })));
      } else if (t.channel === 'message') {
        var b = r.messageBubble || { headline: '', bodyLines: [], linkLine: '', lineCount: 0, text: rendered.text || '' };
        var wa = h('div.tp-wa');
        if (b.headline) wa.appendChild(h('div.tp-wa__bold', { text: b.headline }));
        (b.bodyLines || []).forEach(function (ln) { wa.appendChild(h('div.tp-wa__line', { text: ln })); });
        if (b.linkLine) wa.appendChild(h('div.tp-wa__link', { text: b.linkLine }));
        preview.appendChild(wa);
        preview.appendChild(h('div.small.muted', { text: (LANG_LABELS[activeLang] || activeLang) + ' · ' + b.lineCount + ' lines · sent together with the share card where allowed.' }));
      } else if (t.channel === 'image') {
        var spec = r.imageSpec || rendered;
        preview.appendChild(h('div.tp-cardprev',
          h('div.tp-cardprev__top', h('span.chip.chip--info', { text: spec.badge || 'COROUTE' }), h('span.small.muted', { text: 'Share card' })),
          h('div.tp-cardprev__title', { text: spec.title || '' }),
          h('div.tp-cardprev__sub', { text: spec.subtitle || '' }),
          h('div.tp-cardprev__foot', h('span', { text: spec.footer || '' }), h('span.tp-wm', { text: 'coroute' }))));
      } else if (t.channel === 'og') {
        var og = r.ogPreview || rendered;
        preview.appendChild(h('div.tp-og',
          h('div.tp-og__banner', h('span.tp-og__mark', { text: 'coroute' }), h('span', { text: og.badge || '1200 × 630' })),
          h('div.tp-og__body',
            h('div.tp-og__title', { text: og.title || '' }),
            h('div.tp-og__desc', { text: og.description || '' }))));
      } else if (t.channel === 'sms') {
        preview.appendChild(h('div.tp-sms', { text: rendered.text }));
        preview.appendChild(h('div.small.muted', { text: rendered.text.length + ' characters, ' + smsParts(rendered.text) + ' SMS part(s). Sample values shown.' }));
      } else {
        var card = h('div.np-card.np-card--light', h('div.np-card__top', h('span.np-card__icon'), h('span', { text: t.channel === 'webpush' ? 'Browser · now' : 'CoRoute · now' })),
          h('div.np-card__title', { text: rendered.title }), h('div.np-card__body', { text: rendered.body }));
        preview.appendChild(card);
      }
    }

    var save = h('button.btn.btn--primary', { type: 'button', text: 'Save new version' });
    save.addEventListener('click', function () {
      var go = function () {
        save.disabled = true;
        api('PUT', '/admin/templates/' + encodeURIComponent(t.id), { lang: activeLang, fields: fields() }).then(function (r) {
          ui.toast('Saved (' + (LANG_LABELS[activeLang] || activeLang) + ') version ' + r.version + '.' + (r.warnings && r.warnings.length ? ' ' + r.warnings[0] : ''));
          onSaved();
        }).catch(function (e) { ui.toast(e.message, true); save.disabled = false; });
      };
      if (t.dlt) ui.confirm('DLT template', 'Operators deliver only SMS that match the registered DLT template exactly. Save only after this exact text is registered (and its template id is set in Notifications > SMS).', 'Save').then(function (ok) { if (ok) go(); });
      else go();
    });

    var reset = h('button.btn.btn--ghost', { type: 'button', text: 'Reset to default' });
    reset.addEventListener('click', function () {
      ui.confirm('Reset template', 'Store the default ' + (LANG_LABELS[activeLang] || activeLang) + ' text of "' + t.label + '" as a new version?', 'Reset', true).then(function (ok) {
        if (ok) api('POST', '/admin/templates/' + encodeURIComponent(t.id) + '/reset', { lang: activeLang }).then(function () { ui.toast('Reset to default.'); onSaved(); }).catch(function (e) { ui.toast(e.message, true); });
      });
    });

    var hist = h('button.btn.btn--ghost', { type: 'button', text: 'History' });
    hist.addEventListener('click', function () {
      api('GET', '/admin/templates/' + encodeURIComponent(t.id) + '/history').then(function (r) {
        var list = h('div.stack');
        if (!r.history.length) list.appendChild(h('p.muted', { text: 'Only the default text so far.' }));
        r.history.forEach(function (v) {
          list.appendChild(h('div.card',
            h('div.row.row--between',
              h('b', { text: 'Version ' + v.version + (v.lang ? ' · ' + v.lang.toUpperCase() : '') + (v.reset ? ' (reset)' : '') }),
              h('span.small.muted', { text: CR.util.date(v.updatedAt, true) + ' · ' + (v.updatedBy || '') })),
            Object.keys(v.fields).map(function (k) { return h('div.small', h('span.muted', { text: k + ': ' }), v.fields[k]); }),
            h('div.row.row--end', h('button.btn.btn--ghost.btn--sm', {
              type: 'button',
              text: 'Load into editor',
              onclick: function () {
                if (v.lang && langs.indexOf(v.lang) !== -1) loadLangIntoInputs(v.lang);
                Object.keys(inputs).forEach(function (k) { if (v.fields[k] !== undefined) inputs[k].value = v.fields[k]; });
                drafts[activeLang] = fields();
                document.querySelectorAll('.scrim').forEach(function (s) { s.remove(); });
                refresh();
              },
            }))));
        });
        ui.dialog({ title: 'History: ' + t.label, body: list, wide: true });
      }).catch(function (e) { ui.toast(e.message, true); });
    });

    clear(view);
    view.appendChild(ui.pageHead(t.label, t.description, h('button.btn.btn--ghost.btn--sm', { type: 'button', text: 'All templates', onclick: function () { CR.go('#/templates'); } })));
    if (t.warning) view.appendChild(h('div.banner.banner--info', { text: t.warning }));
    if (t.playNeutral) view.appendChild(h('div.banner.banner--info', { text: 'Reaches the Play app or public share channels: no prices, buying, renew, upgrade or offer words.' }));
    if (t.id === 'welcome') view.appendChild(welcomeSettings());
    var leftCard = h('div.card.stack');
    if (langs.length > 1) leftCard.appendChild(h('div.field', h('span', 'Language'), langBar));
    leftCard.appendChild(form);
    leftCard.appendChild(h('div.field', h('span', 'Variables (click to insert)'), vars));
    leftCard.appendChild(problems);
    leftCard.appendChild(h('div.row.row--end', hist, reset, save));
    view.appendChild(h('div.grid2.section-gap',
      leftCard,
      h('div.card', h('div.card__head', h('h3', { text: 'Preview' }), h('p', { text: 'With sample values. Version ' + t.version + (t.isDefault ? ' (default text)' : '') })), preview)));
    refresh();
  }

  /* 3.57 "Welcome coupon code": optional; must be an active public coupon. The welcome e-mail's
     "See group plans" button then opens /plans?coupon=CODE (only for riders who keep Tips and news on). */
  function welcomeSettings() {
    var input = h('input', { type: 'text', maxlength: '24', placeholder: 'No coupon', autocomplete: 'off' });
    var info = h('p.small.muted', { text: 'Loading…' });
    var save = h('button.btn.btn--primary.btn--sm', { type: 'button', text: 'Save coupon setting' });
    api('GET', '/admin/email/lifecycle/settings').then(function (r) {
      input.value = r.welcomeCoupon || '';
      info.textContent = (r.enabled ? 'E-mail is on.' : 'E-mail is off on this server (SMTP_HOST / MAIL_FROM): nothing is sent.')
        + ' Ride summaries go out ' + r.tripDelayMinutes + ' min after a ride ends, for rides of ' + r.thresholds.minKm + ' km and ' + r.thresholds.minMinutes + ' min or more.';
    }).catch(function (e) { info.textContent = e.message; });
    save.addEventListener('click', function () {
      save.disabled = true;
      api('PUT', '/admin/email/lifecycle/settings', { welcomeCoupon: input.value.trim() }).then(function (r) {
        save.disabled = false;
        input.value = r.welcomeCoupon || '';
        ui.toast(r.welcomeCoupon ? 'Welcome coupon set to ' + r.welcomeCoupon + '.' : 'Welcome coupon removed.');
      }).catch(function (e) { save.disabled = false; ui.toast(e.message, true); });
    });
    return h('div.card.section-gap.stack', h('div.card__head', h('h3', { text: 'Welcome coupon code' }),
      h('p', { text: 'Optional. Must be an active public coupon (Coupons). It is added to the "See group plans" button as /plans?coupon=CODE, and left out when it stops being active.' })),
      CR.ui.field('Coupon code', input, 'letters, digits, - and _'), info, h('div.row.row--end', save));
  }

  CR.sections.templates = {
    title: 'Templates',
    render: function (view, arg) {
      view.appendChild(ui.loading());
      api('GET', '/admin/templates').then(function (r) {
        var pick = arg && r.templates.filter(function (x) { return x.id === arg; })[0];
        if (pick) return editor(view, pick, function () { CR.go('#/templates/' + pick.id); });
        clear(view);
        view.appendChild(ui.pageHead('Templates', 'Message, e-mail, share card and link preview templates in English, Hindi and Telugu. Saved with versions; reset any time.'));

        var filter = 'all';
        var filters = h('div.toolbar.eng-tabs');
        var tb = h('tbody');
        function renderRows() {
          clear(tb);
          r.templates.filter(function (t) {
            if (filter === 'share') return !!t.item || t.channel === 'message' || t.channel === 'image' || t.channel === 'og';
            if (filter === 'email') return t.channel === 'email';
            if (filter === 'app') return t.channel === 'sms' || t.channel === 'push' || t.channel === 'webpush';
            return true;
          }).forEach(function (t) {
            tb.appendChild(h('tr',
              h('td', h('a', { href: '#/templates/' + t.id, text: t.label }), h('div.small.muted', { text: t.description })),
              h('td', ui.chip(ITEM_LABELS[t.item] || 'System / Account', t.item ? 'info' : '')),
              h('td', ui.chip(CHANNEL[t.channel] || t.channel, t.dlt ? 'warn' : '')),
              h('td', { text: (t.languages || ['en']).map(function (x) { return x.toUpperCase(); }).join(' / ') }),
              h('td.num', { text: String(t.version) }),
              h('td', { text: t.isDefault ? 'Default' : (t.updatedAt ? CR.util.date(t.updatedAt, true) : 'Edited') })));
          });
        }
        [
          ['all', 'All (' + r.templates.length + ')'],
          ['share', 'Share Kit'],
          ['email', 'E-mails'],
          ['app', 'Push & SMS'],
        ].forEach(function (pair) {
          filters.appendChild(h('button.btn.btn--ghost.btn--sm', {
            type: 'button',
            'aria-pressed': filter === pair[0] ? 'true' : 'false',
            text: pair[1],
            onclick: function () {
              filter = pair[0];
              Array.prototype.forEach.call(filters.children, function (b, idx) {
                b.setAttribute('aria-pressed', idx === ['all', 'share', 'email', 'app'].indexOf(filter) ? 'true' : 'false');
              });
              renderRows();
            },
          }));
        });

        renderRows();
        view.appendChild(filters);
        view.appendChild(h('div.card.section-gap', h('div.table-wrap', h('table.table', h('thead', h('tr', ['Template', 'Group', 'Channel', 'Languages', 'Version', 'Text'].map(function (x, i) { return h('th', { class: i === 4 ? 'num' : '', text: x }); }))), tb))));
      }).catch(function (e) { clear(view).appendChild(ui.error(e)); });
    },
  };
})();
