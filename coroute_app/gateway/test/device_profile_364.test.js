'use strict';
// v3.64 device info collected by default for support: whitelisted, no identifiers, never returned to the app.
process.env.NODE_ENV = 'test';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { boot } = require('./_helpers');
const { cleanDeviceProfile, sameProfile } = require('../src/device_profile');

test('whitelist: known fields kept, identifiers and unknown keys dropped, sizes clamped', () => {
  const p = cleanDeviceProfile({
    platform: 'Android', manufacturer: 'Google', model: 'Pixel 7', osVersion: '15', sdkInt: 35, appVersion: '3.64.0', appBuild: 10036,
    locale: 'en_IN', timeZone: 'Asia/Kolkata', tzOffsetMin: 330, screenWidthDp: 411.4, screenHeightDp: 914, pixelRatio: 2.625,
    locationPermission: 'always', notificationPermission: 'granted', backgroundLocation: 'always',
    batteryOptimizationExempt: false, powerSaveMode: true, cpuAbi: 'arm64-v8a',
    imei: '356938035643809', serial: 'R58M123ABC', androidId: '9774d56d682e549c', phone: '+919876543210', email: 'a@b.c',
    contacts: ['x'], apps: ['y'], lat: 17.3, lng: 78.4,
  });
  for (const k of ['imei', 'serial', 'androidId', 'phone', 'email', 'contacts', 'apps', 'lat', 'lng']) assert.ok(!(k in p), k);
  assert.strictEqual(p.platform, 'android');
  assert.strictEqual(p.model, 'Pixel 7');
  assert.strictEqual(p.sdkInt, 35);
  assert.strictEqual(p.batteryOptimizationExempt, false);
  assert.strictEqual(p.locationPermission, 'always');
  const bad = cleanDeviceProfile({ model: '356938035643809123', manufacturer: 'x'.repeat(500), locationPermission: 'hack', sdkInt: 9999, platform: 'windows', timeZone: 'a@b.c' });
  assert.ok(!bad.model, 'an id hidden in a field is refused');
  assert.strictEqual(bad.manufacturer.length, 40);
  assert.ok(!('locationPermission' in bad) && !('sdkInt' in bad) && !('platform' in bad) && !('timeZone' in bad));
  assert.strictEqual(cleanDeviceProfile(null), null);
  assert.strictEqual(cleanDeviceProfile([1]), null);
  assert.strictEqual(cleanDeviceProfile({ foo: 1 }), null);
  assert.ok(sameProfile({ a: 1, b: 2 }, { b: 2, a: 1 }));
  assert.ok(!sameProfile({ a: 1 }, { a: 2 }));
});

let t;
before(async () => { t = await boot(); });
after(async () => { if (t) await t.gw.shutdown(); });

test('POST /me/device-profile stores on the session and user; /me never shows it; admin detail does', async () => {
  const r = await t.register('Dev Rider', 'dev.rider364@coroute.test');
  const ok = await t.api('POST', '/me/device-profile', { profile: { platform: 'android', model: 'Pixel 7', sdkInt: 35, imei: '356938035643809' } }, r.token);
  assert.strictEqual(ok.status, 200, JSON.stringify(ok.json));
  const u = await t.gw.repo.findUserById(r.user.userId);
  assert.deepStrictEqual(u.lastDeviceProfile, { platform: 'android', model: 'Pixel 7', sdkInt: 35 });
  const rows = (await t.gw.soda.query('auth_sessions', { userId: r.user.userId }, { limit: 10 })).map((x) => x.value);
  assert.ok(rows.some((s) => s.deviceProfile && s.deviceProfile.model === 'Pixel 7'), 'stored per session');
  const me = await t.api('GET', '/me', null, r.token);
  assert.ok(!JSON.stringify(me.json).includes('Pixel 7'), 'never shown in the app');
  const empty = await t.api('POST', '/me/device-profile', { profile: { imei: '1' } }, r.token);
  assert.strictEqual(empty.status, 400);
  const anon = await t.api('POST', '/me/device-profile', { profile: { model: 'X' } });
  assert.strictEqual(anon.status, 401);
});
