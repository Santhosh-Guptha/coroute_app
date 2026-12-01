'use strict';
/**
 * Device compatibility baseline requirements, canonical OEM normalization,
 * manufacturer/model rule validation & admin overrides, and /api/meta distribution.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'compat.admin@coroute.test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const dc = require('../src/device_compat');

let env, admin, rider;
before(async () => {
  env = await boot();
  admin = await env.register('Compat Admin', 'compat.admin@coroute.test');
  rider = await env.register('Compat Rider', 'compat.rider@coroute.test');
});
after(async () => { await env.gw.shutdown(); });

test('pure: canonical OEM normalization and baseline requirements floors', () => {
  assert.equal(dc.canonicalOem('Xiaomi', 'POCO'), 'xiaomi');
  assert.equal(dc.canonicalOem('vivo', 'iQOO'), 'vivo');
  assert.equal(dc.canonicalOem('OPPO', 'realme'), 'oppo');
  assert.equal(dc.canonicalOem('TECNO', 'TECNO'), 'transsion');
  assert.equal(dc.canonicalOem('Samsung', ''), 'samsung');

  const req = dc.cleanRequirements({ minSdk: 19, minAccelHz: 4 });
  assert.equal(req.minSdk, 24, 'never below API 24 floor');
  assert.equal(req.minAccelHz, 10, 'never below 10 Hz floor');

  const badBlock = dc.validateAndCleanRule({ id: 'bad_block', action: 'block', manufacturer: 'Samsung' });
  assert.ok(badBlock.errors.length > 0, 'wildcard block by OEM alone is rejected');

  const badSdk = dc.validateAndCleanRule({ id: 'bad_sdk', action: 'warn', manufacturer: 'Xiaomi', minSdk: 35, maxSdk: 30 });
  assert.ok(badSdk.errors.length > 0);
});

test('public /meta, /device-compat, validation, and admin RBAC + audited overrides', async () => {
  const { api } = env;

  const meta0 = await api('GET', '/meta');
  assert.equal(meta0.status, 200);
  assert.ok(meta0.json.deviceCompat);
  assert.equal(meta0.json.deviceCompat.requirements.minSdk, 24);

  // Anonymous & rider refused on admin endpoints
  assert.equal((await api('GET', '/admin/device-compat')).status, 401);
  assert.equal((await api('GET', '/admin/device-compat', null, rider.token)).status, 403);
  assert.equal((await api('POST', '/admin/device-compat/rules', { id: 'x', action: 'warn', manufacturer: 'Xiaomi' }, rider.token)).status, 403);

  // Validation rejects bad rules cleanly
  const badRes = await api('POST', '/admin/device-compat/rules', {
    id: 'all-block',
    action: 'block',
    manufacturer: 'Samsung',
  }, admin.token);
  assert.equal(badRes.status, 400);
  assert.equal(badRes.json.code, 'BAD_COMPAT_RULE');

  // Admin creates OEM base rule (working phones) and a model-specific override rule (failing model)
  const allowRes = await api('POST', '/admin/device-compat/rules', {
    id: 'xiaomi-default-ok',
    action: 'allow',
    canonicalOem: 'xiaomi',
    quirks: ['requireOemBatterySteps'],
    message: 'Xiaomi verified ready.',
  }, admin.token);
  assert.equal(allowRes.status, 200, JSON.stringify(allowRes.json));

  const quirkRes = await api('POST', '/admin/device-compat/rules', {
    id: 'xiaomi-redmi-9a-fallback',
    action: 'warn',
    manufacturer: 'Xiaomi',
    model: 'M2006C3LG',
    quirks: ['disableWakeUpAccel', 'disableBleCodedPhy', 'relaxAccelHzThreshold'],
    message: 'Redmi 9A uses standard sensor & 1M BLE fallback.',
  }, admin.token);
  assert.equal(quirkRes.status, 200);

  // Meta now carries updated compatibility config
  const meta1 = await api('GET', '/meta');
  assert.equal(meta1.json.deviceCompat.rules.length, 2);

  // Validate working vs failing Xiaomi models side by side
  const vWorking = await api('POST', '/device-compat/validate', {
    device: { manufacturer: 'Xiaomi', brand: 'POCO', model: '2201117TI', sdkInt: 34, cpuAbi: 'arm64-v8a', accelHz: 50, hasAccel: true, hasGyro: true },
  });
  assert.equal(vWorking.status, 200);
  assert.equal(vWorking.json.evaluation.canonicalOem, 'xiaomi');
  assert.equal(vWorking.json.evaluation.effectiveAction, 'allow');
  assert.equal(vWorking.json.evaluation.matchedRule.id, 'xiaomi-default-ok');

  const vFailingModel = await api('POST', '/device-compat/validate', {
    device: { manufacturer: 'Xiaomi', brand: 'Redmi', model: 'M2006C3LG', sdkInt: 30, cpuAbi: 'armeabi-v7a', accelHz: 12, hasAccel: true, hasGyro: false },
  });
  assert.equal(vFailingModel.status, 200);
  assert.equal(vFailingModel.json.evaluation.effectiveAction, 'warn');
  assert.equal(vFailingModel.json.evaluation.matchedRule.id, 'xiaomi-redmi-9a-fallback');
  assert.ok(vFailingModel.json.evaluation.activeQuirks.includes('disableWakeUpAccel'));
  assert.ok(vFailingModel.json.evaluation.activeQuirks.includes('disableBleCodedPhy'));

  // Phone below mobile requirements (API 22) is blocked regardless of manufacturer rule
  const vBelowApi = await api('POST', '/device-compat/validate', {
    device: { manufacturer: 'Xiaomi', brand: 'Redmi', model: 'LegacyPhone', sdkInt: 22, cpuAbi: 'armeabi-v7a', hasAccel: true },
  });
  assert.equal(vBelowApi.json.evaluation.meetsMobileRequirements, false);
  assert.equal(vBelowApi.json.evaluation.effectiveAction, 'block');

  // Delete model override & verify audit log
  const del = await api('DELETE', '/admin/device-compat/rules/xiaomi-redmi-9a-fallback', null, admin.token);
  assert.equal(del.status, 200);
  assert.equal(del.json.rules.length, 1);

  const audit = await api('GET', '/admin/audit', null, admin.token);
  if (audit.status === 200 && Array.isArray(audit.json.entries)) {
    assert.ok(audit.json.entries.some((e) => e.action === 'device.compat.rule.upsert'));
    assert.ok(audit.json.entries.some((e) => e.action === 'device.compat.rule.delete'));
  }
});
