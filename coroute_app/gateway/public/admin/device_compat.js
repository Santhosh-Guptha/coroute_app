/* CoRoute web admin: Device compatibility (src/device_compat.js).
   Manage mobile baseline requirements, manufacturer/brand/model override rules, and test any phone tuple live. */
(function () {
  'use strict';
  var CR = window.CR;
  if (!CR) return;
  var h = CR.util.h, clear = CR.util.clear, ui = CR.ui, api = CR.api;

  var QUIRK_LABELS = {
    disableWakeUpAccel: 'Use standard motion sensor (skip wake-up HAL)',
    relaxAccelHzThreshold: 'Relax accelerometer Hz floor (down to 10 Hz)',
    disableBleCodedPhy: 'Disable BLE Coded PHY (use 1M fallback)',
    disableBleL2cap: 'Disable BLE L2CAP CoC (use GATT fallback)',
    requireOemBatterySteps: 'Require OEM battery steps',
    preferStandardSmsComposer: 'Prefer standard SMS composer fallback',
    bypassNonCriticalWarnings: 'Silence non-critical hardware warnings'
  };

  function render(view) {
    view.appendChild(h('div.cc-hero', h('div', h('p.cc-eyebrow', { text: 'Settings' }), h('h1', { text: 'Device compatibility' }),
      h('p.muted', { text: 'Validate mobile baseline requirements and configure manufacturer/model overrides or safe fallback quirks.' }))));
    var body = h('div', ui.loading());
    view.appendChild(body);

    function load() {
      api('GET', '/admin/device-compat').then(function (r) {
        clear(body);
        var req = r.requirements || {};
        var rules = Array.isArray(r.rules) ? r.rules.slice() : [];

        // Baseline requirements form
        var minSdk = h('input', { type: 'number', min: '24', max: '60', value: String(req.minSdk || 24), 'aria-label': 'Minimum Android API level' });
        var minHz = h('input', { type: 'number', min: '10', max: '100', value: String(req.minAccelHz || 15), 'aria-label': 'Minimum accelerometer Hz' });
        var recHz = h('input', { type: 'number', min: '10', max: '200', value: String(req.recommendedAccelHz || 40), 'aria-label': 'Recommended accelerometer Hz' });
        var reqAccel = h('input', { type: 'checkbox', checked: req.requireAccelerometer !== false });
        var allow32 = h('input', { type: 'checkbox', checked: req.allow32BitAbi !== false });
        var warnGyro = h('input', { type: 'checkbox', checked: req.warnOnMissingGyro !== false });

        var saveReq = h('button.btn.btn--primary', { type: 'button', text: 'Save requirements' });
        saveReq.addEventListener('click', function () {
          saveReq.disabled = true;
          api('PUT', '/admin/device-compat', {
            requirements: {
              minSdk: parseInt(minSdk.value, 10) || 24,
              minAccelHz: Number(minHz.value) || 15,
              recommendedAccelHz: Number(recHz.value) || 40,
              requireAccelerometer: reqAccel.checked,
              allow32BitAbi: allow32.checked,
              warnOnMissingGyro: warnGyro.checked
            },
            rules: rules
          }).then(function () {
            ui.toast('Mobile requirements saved.');
            load();
          }).catch(function (e) {
            saveReq.disabled = false;
            ui.toast(e.message, true);
          });
        });

        body.appendChild(h('section.card.stack',
          h('div.cc-card__head', h('h2', { text: 'Mobile baseline requirements' }), ui.chip('v' + (r.version || 1), 'info')),
          h('div.es-row2', ui.field('Minimum Android API (floor 24)', minSdk), ui.field('Minimum accel Hz (floor 10)', minHz), ui.field('Recommended accel Hz', recHz)),
          h('div.row',
            h('label.check', reqAccel, 'Require accelerometer hardware'),
            h('label.check', allow32, 'Allow 32-bit ABI (armeabi-v7a)'),
            h('label.check', warnGyro, 'Warn when gyroscope missing')),
          h('div.row', saveReq)));

        // Rules list + add rule form
        var rulesCard = h('section.card.stack.section-gap',
          h('div.cc-card__head', h('h2', { text: 'Manufacturer & model overrides (' + rules.length + ')' })));

        if (!rules.length) {
          rulesCard.appendChild(h('p.muted', { text: 'No custom manufacturer/model overrides configured yet.' }));
        } else {
          var tb = h('tbody');
          rules.forEach(function (rule) {
            var matchDesc = [rule.canonicalOem && ('OEM:' + rule.canonicalOem), rule.manufacturer, rule.brand, rule.model || rule.modelPrefix,
              rule.abi, (rule.minSdk || rule.maxSdk) ? ('API ' + (rule.minSdk || '*') + '..' + (rule.maxSdk || '*')) : ''].filter(Boolean).join(' · ');
            var kind = rule.action === 'block' ? 'bad' : (rule.action === 'warn' ? 'warn' : 'ok');
            var del = h('button.btn.btn--ghost.btn--sm', { type: 'button', text: 'Delete' });
            del.addEventListener('click', function () {
              api('DELETE', '/admin/device-compat/rules/' + encodeURIComponent(rule.id))
                .then(function () { ui.toast('Rule removed.'); load(); })
                .catch(function (e) { ui.toast(e.message, true); });
            });
            tb.appendChild(h('tr',
              h('td', h('strong', { text: rule.id }), rule.message ? h('div.small.muted', { text: rule.message }) : null),
              h('td', ui.chip(rule.action, kind)),
              h('td.small', { text: matchDesc || 'Any' }),
              h('td.small', { text: (rule.quirks || []).join(', ') || '-' }),
              h('td', del)));
          });
          rulesCard.appendChild(h('div.table-wrap', h('table.table', h('thead', h('tr',
            h('th', { text: 'Rule' }), h('th', { text: 'Action' }), h('th', { text: 'Matcher' }), h('th', { text: 'Quirks' }), h('th', { text: '' }))), tb)));
        }

        // Add / upsert rule
        var idIn = h('input', { type: 'text', placeholder: 'e.g. xiaomi-redmi-9a-accel', 'aria-label': 'Rule ID' });
        var actIn = ui.select([['warn', 'Warn + fallback'], ['allow', 'Allow / override'], ['block', 'Block device']], 'warn', 'Action');
        var mfgIn = h('input', { type: 'text', placeholder: 'e.g. Xiaomi', 'aria-label': 'Manufacturer' });
        var brandIn = h('input', { type: 'text', placeholder: 'e.g. POCO (optional)', 'aria-label': 'Brand' });
        var modelIn = h('input', { type: 'text', placeholder: 'Exact Build.MODEL (optional)', 'aria-label': 'Model' });
        var prefixIn = h('input', { type: 'text', placeholder: 'Model prefix (optional)', 'aria-label': 'Model prefix' });
        var oemIn = ui.select([['', 'Any OEM'], ['xiaomi', 'xiaomi (Xiaomi/Redmi/POCO)'], ['samsung', 'samsung'], ['oneplus', 'oneplus'], ['oppo', 'oppo (OPPO/realme)'], ['vivo', 'vivo (vivo/iQOO)'], ['huawei', 'huawei (Huawei/Honor)'], ['motorola', 'motorola'], ['transsion', 'transsion (Tecno/Infinix/itel)'], ['google', 'google']], '', 'Canonical OEM');
        var maxSdkIn = h('input', { type: 'number', placeholder: 'maxSdk (opt)', 'aria-label': 'Max SDK' });
        var msgIn = h('input', { type: 'text', placeholder: 'Rider explanation message (max 240 chars)', 'aria-label': 'Message' });
        var quirkBoxes = {};
        var quirksRow = h('div.row');
        (r.allowedQuirks || Object.keys(QUIRK_LABELS)).forEach(function (q) {
          var cb = h('input', { type: 'checkbox' });
          quirkBoxes[q] = cb;
          quirksRow.appendChild(h('label.check', cb, QUIRK_LABELS[q] || q));
        });
        var addBtn = h('button.btn.btn--primary', { type: 'button', text: 'Save rule' });
        addBtn.addEventListener('click', function () {
          var selectedQuirks = Object.keys(quirkBoxes).filter(function (k) { return quirkBoxes[k].checked; });
          var payload = {
            id: idIn.value.trim(),
            action: actIn.value,
            manufacturer: mfgIn.value.trim(),
            brand: brandIn.value.trim(),
            model: modelIn.value.trim(),
            modelPrefix: prefixIn.value.trim(),
            canonicalOem: oemIn.value,
            message: msgIn.value.trim(),
            quirks: selectedQuirks
          };
          if (maxSdkIn.value.trim()) payload.maxSdk = parseInt(maxSdkIn.value.trim(), 10);
          addBtn.disabled = true;
          api('POST', '/admin/device-compat/rules', payload).then(function () {
            ui.toast('Device rule saved.');
            load();
          }).catch(function (e) {
            addBtn.disabled = false;
            ui.toast(e.message, true);
          });
        });

        rulesCard.appendChild(h('hr'));
        rulesCard.appendChild(h('h3', { text: 'Add or update model override rule' }));
        rulesCard.appendChild(h('div.es-row2', ui.field('Rule ID', idIn), ui.field('Action', actIn), ui.field('Canonical OEM', oemIn)));
        rulesCard.appendChild(h('div.es-row2', ui.field('Manufacturer', mfgIn), ui.field('Brand', brandIn), ui.field('Model', modelIn)));
        rulesCard.appendChild(h('div.es-row2', ui.field('Model prefix', prefixIn), ui.field('Max SDK', maxSdkIn), ui.field('Message', msgIn)));
        rulesCard.appendChild(quirksRow);
        rulesCard.appendChild(h('div.row', addBtn));
        body.appendChild(rulesCard);

        // Device compatibility test simulator
        var tMfg = h('input', { type: 'text', placeholder: 'Samsung', value: 'Xiaomi' });
        var tBrand = h('input', { type: 'text', placeholder: 'POCO', value: 'POCO' });
        var tModel = h('input', { type: 'text', placeholder: '2201117TI' });
        var tSdk = h('input', { type: 'number', value: '34' });
        var tHz = h('input', { type: 'number', value: '50' });
        var tOut = h('pre.small.muted');
        var testBtn = h('button.btn', { type: 'button', text: 'Validate device' });
        testBtn.addEventListener('click', function () {
          api('POST', '/device-compat/validate', {
            device: {
              manufacturer: tMfg.value.trim(),
              brand: tBrand.value.trim(),
              model: tModel.value.trim(),
              sdkInt: parseInt(tSdk.value, 10) || 34,
              accelHz: Number(tHz.value) || 50,
              hasAccel: true
            }
          }).then(function (res) {
            tOut.textContent = JSON.stringify(res.evaluation, null, 2);
          }).catch(function (e) {
            ui.toast(e.message, true);
          });
        });
        body.appendChild(h('section.card.stack.section-gap',
          h('div.cc-card__head', h('h2', { text: 'Test manufacturer/model rule match' })),
          h('div.es-row2', ui.field('Manufacturer', tMfg), ui.field('Brand', tBrand), ui.field('Model', tModel)),
          h('div.es-row2', ui.field('SDK', tSdk), ui.field('Accel Hz', tHz)),
          h('div.row', testBtn),
          tOut));
      }).catch(function (e) { clear(body).appendChild(ui.error(e)); });
    }
    load();
  }

  CR.sections.devicecompat = { title: 'Device compatibility', render: render };
})();
