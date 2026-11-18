/* CoRoute web admin: My account (v3.64). The signed-in administrator's own 2-step verification (authenticator app):
   on or off. Off asks for the password AND a current code (a stolen password alone cannot switch it off); it is
   audited and e-mailed. On shows a QR code to scan, then a code, then new recovery codes.
   GET /api/me/security, POST /api/me/mfa/disable, POST /api/me/mfa/setup, POST /api/me/mfa/confirm.
   Text is always set as text. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;

  function render(view) {
    view.appendChild(h('div.cc-hero', h('div', h('p.cc-eyebrow', { text: 'Your account' }), h('h1', { text: 'My account' }),
      h('p.muted', { text: 'Sign-in security for your own administrator account.' }))));
    var body = h('div', ui.loading());
    view.appendChild(body);

    function load() {
      api('GET', '/me/security').then(function (s) {
        clear(body);
        var on = !!s.mfaEnabled;
        var card = h('section.card',
          h('div.cc-card__head', h('h2', { text: '2-step verification' }), ui.chip(on ? 'On' : 'Off', on ? 'ok' : 'warn')),
          h('p', { text: on
            ? 'Signing in asks for a code from your authenticator app after the password.'
            : 'Signing in needs only your password. We recommend turning 2-step on for the owner account: the console controls payments, riders and settings.' }));
        var area = h('div');
        card.appendChild(area);
        body.appendChild(card);
        if (on) offForm(area); else onButton(area);
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }

    function offForm(area) {
      var pw = h('input', { type: 'password', autocomplete: 'current-password', 'aria-label': 'Password' });
      var code = h('input', { type: 'text', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: '11', 'aria-label': 'Code from your authenticator app' });
      var btn = h('button.btn', { type: 'button', text: 'Turn 2-step off' });
      btn.addEventListener('click', function () {
        if (!pw.value || !code.value.trim()) { ui.toast('Enter your password and the current code.', true); return; }
        ui.confirm('Turn 2-step verification off?', 'Signing in will need only your password. You get an e-mail about this change, and it is recorded in the audit log.', 'Turn off', true).then(function (ok) {
          if (!ok) return;
          btn.disabled = true;
          var v = code.value.trim();
          var body = { currentPassword: pw.value };
          if (/^\d{6}$/.test(v.replace(/\s+/g, ''))) body.code = v.replace(/\s+/g, ''); else body.recoveryCode = v;
          api('POST', '/me/mfa/disable', body).then(function () { ui.toast('2-step verification is off.'); load(); })
            .catch(function (e) { btn.disabled = false; ui.toast(e.message, true); });
        });
      });
      area.appendChild(h('div.section-gap', ui.field('Your password', pw), ui.field('Current code (or a recovery code)', code), h('div.row', btn)));
    }

    function onButton(area) {
      var pw = h('input', { type: 'password', autocomplete: 'current-password', 'aria-label': 'Password' });
      var btn = h('button.btn.btn--primary', { type: 'button', text: 'Turn 2-step on' });
      btn.addEventListener('click', function () {
        if (!pw.value) { ui.toast('Enter your password first.', true); return; }
        btn.disabled = true;
        api('POST', '/me/mfa/setup', { currentPassword: pw.value }).then(function (r) { setup(area, r); })
          .catch(function (e) { btn.disabled = false; ui.toast(e.message, true); });
      });
      area.appendChild(h('div.section-gap', ui.field('Your password', pw), h('div.row', btn)));
    }

    function setup(area, r) {
      clear(area);
      var qr = h('div.mfa-qr');
      CR.util.drawQr(qr, r.otpauthUrl);
      var code = h('input', { type: 'text', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: '6', 'aria-label': '6-digit code' });
      var btn = h('button.btn.btn--primary', { type: 'button', text: 'Confirm' });
      btn.addEventListener('click', function () {
        btn.disabled = true;
        api('POST', '/me/mfa/confirm', { code: code.value.replace(/\s+/g, '') }).then(function (res) {
          clear(area);
          var ol = h('ol.small');
          (res.recoveryCodes || []).forEach(function (c) { ol.appendChild(h('li', h('code', { text: c }))); });
          area.appendChild(h('div.section-gap', h('p', h('strong', { text: '2-step verification is on.' })),
            h('p.muted', { text: 'Save these recovery codes somewhere safe. Each works once if you lose your phone.' }), ol,
            h('div.row', (function () { var d = h('button.btn', { type: 'button', text: 'Done' }); d.addEventListener('click', load); return d; })())));
          ui.toast('2-step verification is on.');
        }).catch(function (e) { btn.disabled = false; ui.toast(e.message, true); });
      });
      area.appendChild(h('div.section-gap',
        h('p', { text: '1. Scan this QR code with your authenticator app (Google Authenticator, Microsoft Authenticator, Authy).' }), qr,
        h('p.small', null, 'Or enter this key: ', h('code', { text: String(r.secret || '').replace(/(.{4})/g, '$1 ').trim() })),
        h('p', { text: '2. Enter the 6-digit code the app shows.' }), ui.field('6-digit code', code), h('div.row', btn)));
      code.focus();
    }
    load();
  }

  CR.sections.myaccount = { title: 'My account', render: render };
})();
