'use strict';
// v3.64 daily issue report: detectors on synthetic data, read-only, no personal data in the output.
process.env.NODE_ENV = 'test';
const { test } = require('node:test');
const assert = require('node:assert');
const zlib = require('zlib');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { encodePolyline } = require('../src/geo_math');
const { userKeyOf } = require('../src/push_log');
const R = require('../tool/support/daily_report');

const ENV = { BLIND_INDEX_KEY: 'test-key' };
const { start } = R.dayBounds('2026-11-21', 'Asia/Kolkata');
const T0 = start + 3 * 3600000 + 25 * 60000; // 03:25 IST
const MIN = 60000;

function chunk(groupId, userId, seq, pts) {
  return { groupId, userId, seq, startTs: pts[0].ts, endTs: pts[pts.length - 1].ts, enc: encodePolyline(pts), t: pts.map((p) => p.ts - pts[0].ts), v: pts.map((p) => p.v), acc: pts.map(() => 8) };
}

async function fixture() {
  const soda = new MemorySoda();
  const G = 'GRP-TEST1';
  const users = ['usr_kiran_1', 'usr_priya_2', 'usr_arjun_3'];
  await soda.insert('convoys', { groupId: G, name: 'Srisailam call +919876543210', tripStatus: 'ENDED', createdAtEpochMs: T0, endedAtEpochMs: T0 + 120 * MIN,
    members: { [users[0]]: { userId: users[0], name: 'Kiran Kumar Reddy', role: 'LEAD', joinedAt: T0 }, [users[1]]: { userId: users[1], name: 'Priya S', role: 'PACK', joinedAt: T0 }, [users[2]]: { userId: users[2], name: 'Arjun M', role: 'PACK', joinedAt: T0 } } });
  // Tracks: everyone rides 0-30 min, all stopped together 30-45 min at the same spot, ride again; R3 has a 20 min gap and null speeds.
  for (const [i, u] of users.entries()) {
    const pts = [];
    for (let m = 0; m <= 90; m++) {
      if (i === 2 && m > 50 && m < 70) continue; // background gap
      const stopped = m >= 30 && m < 45;
      const lat = 17.40 + (stopped ? 0.05 : m * 0.0017) + i * 0.0002;
      pts.push({ ts: T0 + m * MIN, lat, lng: 78.40 + i * 0.0002, v: stopped ? 0 : (i === 2 ? null : 55) });
    }
    await soda.insert('track_chunks', chunk(G, u, 1, pts));
  }
  // Timeline: R2 STOPPED at 32 min while all together; pause at 31, resume at 44, R2 event left open to 60.
  await soda.insert('trip_events', { eventId: 'e1', groupId: G, userId: users[1], type: 'STOPPED', startedAt: T0 + 32 * MIN, endedAt: T0 + 60 * MIN, data: { reason: 'tea call 9876543210' } });
  await soda.insert('trip_events', { eventId: 'e2', groupId: G, type: 'TRIP_PAUSED', startedAt: T0 + 31 * MIN });
  await soda.insert('trip_events', { eventId: 'e3', groupId: G, type: 'TRIP_RESUMED', startedAt: T0 + 44 * MIN });
  // A false crash alert while riding at 55 km/h.
  await soda.insert('alerts', { alertId: 'SOS-1', groupId: G, userId: users[0], userName: 'Kiran Kumar Reddy', alertType: 'CRASH', auto: true, timestamp: T0 + 10 * MIN, resolved: true, resolvedAt: T0 + 11 * MIN, status: 'FALSE_ALARM', resolvedBy: users[0], lat: 17.4123, lng: 78.4567, details: { impactG: 4.2 }, medicalInfo: { blood: 'O+' } });
  // Push log: duplicate eventId to R1, a ride push after the end, a push to a user without a live session.
  const k = (u) => userKeyOf(u, ENV);
  for (const row of [
    { at: T0 + 10 * MIN, type: 'SOS_ALERT', eventId: 'ev1', userKey: k(users[1]), groupId: G, result: 'sent', sessionActive: true },
    { at: T0 + 11 * MIN, type: 'SOS_ALERT', eventId: 'ev1', userKey: k(users[1]), groupId: G, result: 'sent', sessionActive: true },
    { at: T0 + 200 * MIN, type: 'RIDE_REGROUP', eventId: 'ev2', userKey: k(users[2]), groupId: G, result: 'sent', sessionActive: false },
  ]) await soda.insert('push_log', row);
  // Diagnostic ride_end log of R3 with a RIDE_SUMMARY line.
  const lines = [{ t: T0, l: 'I', c: 'realtime', e: 'reconnect' }, { t: T0, l: 'W', c: 'intercom', e: 'stream_drop' }, { t: T0, l: 'I', c: 'crash', e: 'trigger' },
    { t: T0, l: 'I', c: 'ride', e: 'ride_summary', f: { fixes: 70, speedNull: 70, killGaps: 1 } }];
  const gz = zlib.gzipSync(Buffer.from(lines.map((l) => JSON.stringify(l)).join('\n')));
  await soda.insert('diag_logs', { id: 'dl_aaaaaaaaaaaaaaaaaaaa', userId: users[2], username: 'arjun', reason: 'ride_end', rideId: G, at: T0 + 125 * MIN, lines: 4, bytes: gz.length, storage: 'db', device: 'samsung SM-A515F', build: '10039' });
  await soda.insert('diag_log_chunks', { id: 'dl_aaaaaaaaaaaaaaaaaaaa', i: 0, data: gz.toString('base64') });
  await soda.insert('users', { userId: users[2], name: 'Arjun M', email: 'arjun@example.com', phone: '+919999999999', lastDeviceProfile: { manufacturer: 'samsung', model: 'SM-A515F', osVersion: '14', batteryOptimizationExempt: false, powerSaveMode: true, locationPermission: 'always' } });
  await soda.insert('auth_sessions', { userId: users[1], revokedAt: T0 + 300 * MIN, revokeReason: 'REFRESH_REUSE', refreshHash: 'secret-hash' });
  await soda.insert('safety_audit', { at: T0 + 10 * MIN, kind: 'SOS_RAISED', actorId: users[0] });
  return { soda, users };
}

test('daily report: detectors find group-stop alerts, resume, speed, background gaps, pushes and false alerts', async () => {
  const { soda } = await fixture();
  const writesBefore = JSON.stringify(soda);
  const r = await R.buildReport(soda, { date: '2026-11-21', env: ENV, now: T0 + 24 * 3600000 });
  assert.strictEqual(JSON.stringify(soda), writesBefore, 'read-only');
  assert.strictEqual(r.rides.length, 1);
  const ride = r.rides[0];
  assert.strictEqual(ride.groupStop.whileGroupTogether, 1);
  assert.strictEqual(ride.groupStop.whilePaused, 1);
  assert.strictEqual(ride.groupStop.afterResume, 1);
  const r3 = ride.riders.find((x) => x.alias === 'R3');
  assert.ok(r3.track.gapsOver5min >= 1 && r3.track.speedNullPct > 50);
  const status = Object.fromEntries(r.detectors.map((d) => [d.id, d.status]));
  assert.strictEqual(status.D1, 'evidence found');
  assert.strictEqual(status.D2, 'evidence found');
  assert.strictEqual(status.D3, 'evidence found');
  assert.strictEqual(status.D4, 'evidence found');
  assert.strictEqual(status.D5, 'evidence found');
  assert.strictEqual(status.D6, 'evidence found');
  assert.strictEqual(status.D7, 'evidence found');
  assert.strictEqual(status.D8, 'evidence found');
  assert.strictEqual(status.D9, 'evidence found');
  assert.strictEqual(r.devices.byBrand.samsung, 1);
  assert.strictEqual(r.sessions.refreshReuse, 1);
  assert.deepStrictEqual(r.diag[0].digest.rideSummary, { fixes: 70, speedNull: 70, killGaps: 1 });
});

test('daily report: no personal data in report.json or REPORT.md', async () => {
  const { soda, users } = await fixture();
  const r = await R.buildReport(soda, { date: '2026-11-21', env: ENV, now: T0 + 24 * 3600000 });
  const text = JSON.stringify(r) + R.toMarkdown(r);
  for (const bad of [...users, 'Kumar', 'Reddy', 'arjun@example.com', '9999999999', '9876543210', 'secret-hash', 'O+', '17.4123', '78.4567']) {
    assert.ok(!text.includes(bad), `leaked: ${bad}`);
  }
  assert.ok(text.includes('Kiran') && text.includes('R1'), 'first names and pseudonyms are kept');
});

test('daily report: empty day says not enough data instead of guessing', async () => {
  const r = await R.buildReport(new MemorySoda(), { date: '2026-11-21', env: ENV, now: T0 });
  assert.strictEqual(r.rides.length, 0);
  assert.ok(r.detectors.filter((d) => d.id !== 'D10').every((d) => d.status === 'not enough data'));
});

test('dayBounds: IST day is 18:30 UTC to 18:30 UTC', () => {
  const b = R.dayBounds('2026-11-21', 'Asia/Kolkata');
  assert.strictEqual(new Date(b.start).toISOString(), '2026-11-20T18:30:00.000Z');
  assert.strictEqual(b.offsetMin, 330);
});
