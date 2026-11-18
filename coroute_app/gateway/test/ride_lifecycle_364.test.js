'use strict';
/**
 * v3.64 #50 one ride type + #51 rider-started lifecycle.
 * - A ride of one rider is the same ride a group gets: the first rider who joins makes it a group ride.
 * - Older builds (no startMode) start at once, as before; the new app plans first (startMode 'later') and the host taps Start.
 * - PLANNING -> STARTED <-> PAUSED -> ENDED; repeats are no-ops; going back / pausing before start: 409 BAD_TRANSITION.
 * - Schedule: POST /convoys/:id/schedule (host / head, not after start, 60 days max). Round trip: back to the start.
 * - SOS works while planning and paused; the open-SOS end guard stays.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');

let t; let n = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });
const reg = async (tag) => { n++; return t.register(`${tag} Rider${n}`, `life${n}.${tag.toLowerCase()}@coroute.test`); };
const status = (gid, s, tok) => t.api('POST', `/convoys/${gid}/status`, { status: s }, tok);
const meta = (gid) => t.gw.convoys.rooms.get(gid).meta;

test('older builds: no startMode -> the ride starts at once (unchanged); legacy solo flags are a normal ride', async () => {
  const h = await reg('Old');
  const c = await t.api('POST', '/convoys', { name: 'Old build ride', solo: true, soloRide: true }, h.token);
  assert.equal(c.status, 201, JSON.stringify(c.json));
  assert.equal(c.json.tripStatus, 'STARTED');
  assert.ok(c.json.startedAtEpochMs > 0);
  const r = await reg('Joiner');
  const j = await t.api('POST', '/convoys/join', { code: c.json.joinCode }, r.token);
  assert.equal(j.status, 200, 'anyone may join: one ride type');
  assert.equal(Object.keys(j.json.riders).length, 2, 'one rider + a joiner = a group ride');
  assert.equal((await status(c.json.groupId, 'ENDED', h.token)).status, 200);
});

test('plan first: PLANNING until the host starts; members join while planned; full lifecycle with pause / resume', async () => {
  const h = await reg('Host');
  const m = await reg('Member');
  const c = (await t.api('POST', '/convoys', { name: 'Planned ride', startMode: 'later' }, h.token)).json;
  assert.equal(c.tripStatus, 'PLANNING');
  assert.equal(c.startedAtEpochMs, 0);
  assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, m.token)).status, 200);
  const w = await t.joinRoom(m.token, c.groupId);

  const pauseEarly = await status(c.groupId, 'PAUSED', h.token);
  assert.deepEqual([pauseEarly.status, pauseEarly.json.code], [409, 'BAD_TRANSITION']);
  assert.equal((await status(c.groupId, 'STARTED', m.token)).status, 403, 'a member cannot start the ride');

  assert.equal((await status(c.groupId, 'STARTED', h.token)).json.tripStatus, 'STARTED');
  const ev = await w.next((x) => x.type === 'TRIP_STATUS' && x.tripStatus === 'STARTED');
  assert.ok(ev.startedAtEpochMs > 0);
  assert.ok(meta(c.groupId).startedAtEpochMs > 0);

  assert.equal((await status(c.groupId, 'PAUSED', h.token)).json.tripStatus, 'PAUSED');
  await w.next((x) => x.type === 'TRIP_STATUS' && x.tripStatus === 'PAUSED');
  const pausedAt = meta(c.groupId).pausedAt;
  assert.ok(pausedAt > 0);
  assert.equal((await status(c.groupId, 'PAUSED', h.token)).status, 200, 'repeat = no-op');
  assert.equal(meta(c.groupId).pausedAt, pausedAt, 'a repeated pause keeps the first pause time');

  // SOS still works while paused (and the end guard still holds).
  const sos = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: `life-${n}`, lat: 17.4, lng: 78.4 }, m.token);
  assert.equal(sos.status, 201);
  const end = await status(c.groupId, 'ENDED', h.token);
  assert.equal(end.json.code, 'OPEN_EMERGENCY');
  const hw = await t.joinRoom(h.token, c.groupId);
  hw.sendJson({ type: 'SOS_RESOLVE', alertId: sos.json.alertId });
  await hw.next((x) => x.type === 'ALERT_RESOLVED');

  assert.equal((await status(c.groupId, 'STARTED', h.token)).json.tripStatus, 'STARTED', 'resume');
  assert.equal(meta(c.groupId).pausedAt, 0);
  assert.ok(meta(c.groupId).pausedTotalMs >= 0);
  const back = await status(c.groupId, 'PLANNING', h.token);
  assert.deepEqual([back.status, back.json.code], [409, 'BAD_TRANSITION']);
  assert.equal((await status(c.groupId, 'ENDED', h.token)).status, 200);
  w.close(); hw.close();
});

test('a planned ride can be cancelled (ENDED) before it starts', async () => {
  const h = await reg('Cancel');
  const c = (await t.api('POST', '/convoys', { name: 'Maybe later', startMode: 'later' }, h.token)).json;
  assert.equal((await status(c.groupId, 'ENDED', h.token)).json.tripStatus, 'ENDED');
});

test('schedule: create with a time, change / clear it; only the host; never after the start; 60 days max', async () => {
  const h = await reg('Sched');
  const m = await reg('SchedM');
  const at = Date.now() + 2 * 86400000;
  const c = (await t.api('POST', '/convoys', { name: 'Sunday ride', scheduledAt: at }, h.token)).json;
  assert.equal(c.tripStatus, 'PLANNING', 'a scheduled ride does not start by itself');
  assert.equal(c.scheduledAt, at);
  await t.api('POST', '/convoys/join', { code: c.joinCode }, m.token);
  const w = await t.joinRoom(m.token, c.groupId);
  const at2 = at + 3600000;
  const s = await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: at2 }, h.token);
  assert.equal(s.status, 200);
  assert.equal((await w.next((x) => x.type === 'TRIP_SCHEDULE')).scheduledAt, at2);
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: at2 }, m.token)).status, 403);
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: Date.now() + 90 * 86400000 }, h.token)).json.code, 'BAD_TIME');
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: 'soon' }, h.token)).status, 400);
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: null }, h.token)).json.scheduledAt, 0);
  // The stale-ride job leaves a scheduled ride alone until its time.
  await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: at }, h.token);
  const doc = await t.gw.soda.findOne('convoys', { groupId: c.groupId });
  await t.gw.soda.replace('convoys', doc.key, { ...doc.value, updatedAt: Date.now() - 48 * 3600000 });
  assert.ok((await t.gw.repo.listStaleActiveConvoys(Date.now() - 36 * 3600000)).some((x) => x.groupId === c.groupId), 'looks stale');
  await t.gw.convoys.autoEndStaleConvoys(Date.now() - 36 * 3600000);
  assert.equal(meta(c.groupId).tripStatus, 'PLANNING');
  assert.equal((await status(c.groupId, 'STARTED', h.token)).status, 200);
  assert.equal((await t.api('POST', `/convoys/${c.groupId}/schedule`, { scheduledAt: at }, h.token)).json.code, 'ALREADY_STARTED');
  assert.equal((await status(c.groupId, 'ENDED', h.token)).status, 200);
  w.close();
});

test('round trip: the destination is the start; a picked destination becomes the turnaround', async () => {
  const h = await reg('Loop');
  const start = { lat: 17.385, lng: 78.4867, name: 'Charminar' };
  const c = (await t.api('POST', '/convoys', {
    name: 'Loop ride', startMode: 'later', roundTrip: true, start, destination: 'Gandipet', destLat: 17.39, destLng: 78.3,
    stops: [{ lat: 17.4, lng: 78.4, name: 'Tea' }],
  }, h.token)).json;
  assert.equal(c.roundTrip, true);
  const mm = meta(c.groupId);
  assert.equal(mm.destinationLat, start.lat);
  assert.equal(mm.destinationLng, start.lng);
  assert.deepEqual([mm.turnaround.lat, mm.turnaround.lng], [17.39, 78.3]);
  const wp = t.gw.convoys.routeWaypoints(mm);
  assert.deepEqual(wp[0], { lat: start.lat, lng: start.lng });
  assert.deepEqual(wp[wp.length - 1], { lat: start.lat, lng: start.lng });
  assert.ok(wp.some((p) => p.lat === 17.39 && p.lng === 78.3), 'out to the turnaround');
  assert.equal(wp.length, 4, 'start, stop, turnaround, back to start');
  assert.equal((await status(c.groupId, 'ENDED', h.token)).status, 200);
});

test('positions are accepted while planned (before start) and SOS works before start', async () => {
  const h = await reg('Pre');
  const c = (await t.api('POST', '/convoys', { name: 'Warm up', startMode: 'later' }, h.token)).json;
  const w = await t.joinRoom(h.token, c.groupId);
  w.sendJson({ type: 'TELEMETRY', lat: 17.41, lng: 78.41, speedKmh: 0 });
  await new Promise((r) => setTimeout(r, 150));
  const me = t.gw.convoys.rooms.get(c.groupId).riders.get(h.user.userId);
  assert.ok(Math.abs(me.lat - 17.41) < 0.01, 'position stored before start');
  const sos = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: `pre-${n}`, lat: 17.41, lng: 78.41 }, h.token);
  assert.equal(sos.status, 201);
  w.close();
});

test('meet first + planned: starting from the meeting point starts the ride', async () => {
  const h = await reg('Meet');
  const c = (await t.api('POST', '/convoys', { name: 'Meet ride', startMode: 'later', gathering: true, start: { lat: 17.4, lng: 78.4, name: 'Tank Bund' } }, h.token)).json;
  assert.equal(c.tripStatus, 'PLANNING');
  const g = await t.api('POST', `/convoys/${c.groupId}/gathering`, { start: true }, h.token);
  assert.equal(g.status, 200, JSON.stringify(g.json));
  assert.equal(meta(c.groupId).tripStatus, 'STARTED');
  assert.equal((await status(c.groupId, 'ENDED', h.token)).status, 200);
});
