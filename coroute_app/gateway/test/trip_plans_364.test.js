'use strict';
/**
 * v3.64 planned trips (src/trip_plans.js, src/trip_plan_routes.js, docs/trip_plans_api_v364.md).
 * A plan is not a live ride: no room, no live-ride slot, no positions. Start creates the live ride; riders join it.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const F = require('../src/friends');
const U = require('../src/usernames');
const { quietAt, eveningBefore } = require('../src/trip_plans');

const NEW = { 'X-CoRoute-Build': '10037' };
const HOUR = 3600000;
// A fixed daytime clock (Thu 19 Nov 2026 11:30 IST) so quiet hours never hold a push back by accident.
const BASE = Date.UTC(2026, 10, 19, 6, 0);
let t; let n = 0; let pushes = []; const clock = { t: BASE };

const { beforeEach } = require('node:test');
beforeEach(() => { clock.t = BASE; pushes = []; });
before(async () => {
  t = await boot();
  const svc = t.gw.convoys.tripPlans;
  svc.pushOf = () => ({ notifyUsers: async (ids, msg) => { pushes.push({ ids, msg }); return { sent: ids.length }; } });
  svc.clock = () => clock.t;
});
after(async () => { await t.gw.shutdown(); });

const reg = async (tag) => {
  n++;
  const r = await t.register(`${tag} Rider${n}`, `plan${n}.${tag.toLowerCase()}@coroute.test`);
  const u = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: u.username };
};
const friends = async (a, b) => { await F.sendRequest(t.gw.soda, a.userId, b.userId); await F.sendRequest(t.gw.soda, b.userId, a.userId); };
const api = (m, p, body, who, h = {}) => t.api(m, p, body, who.token, { ...NEW, ...h });
const plan = async (host, extra = {}) => {
  const r = await api('POST', '/convoys', { name: 'Weekend ride', startMode: 'later', scheduledAt: clock.t + 3 * 24 * HOUR,
    start: { lat: 17.44, lng: 78.35, name: 'Gachibowli' }, destination: { lat: 17.24, lng: 77.86, name: 'Ananthagiri' }, ...extra }, host);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return r.json;
};
const sent = (type) => pushes.filter((p) => p.msg.type === type);

test('plan for later (new build): a plan, not a ride; the slot stays free; old builds keep the planned room', async () => {
  const h = await reg('Host');
  const p = await plan(h);
  assert.equal(p.plan, true);
  assert.match(p.tripId, /^TRP-[A-Z0-9]{8}$/);
  assert.equal(p.trip.status, 'PLANNED');
  assert.equal(p.trip.myRole, 'host');
  assert.ok(!t.gw.convoys.rooms.has(p.tripId), 'no live room for a plan');
  assert.equal((await t.api('GET', '/convoys/active', null, h.token)).json.convoy, null, 'not the active ride');
  // The host can still start (and end) a ride today.
  const now = await t.api('POST', '/convoys', { name: 'Ride today' }, h.token);
  assert.equal(now.status, 201, JSON.stringify(now.json));
  assert.equal(now.json.tripStatus, 'STARTED');
  // ...and join another rider's ride.
  await t.api('POST', `/convoys/${now.json.groupId}/status`, { status: 'ENDED' }, h.token);
  const o = await reg('Other');
  const other = (await t.api('POST', '/convoys', { name: 'Other ride' }, o.token)).json;
  const j = await t.api('POST', '/convoys/join', { code: other.joinCode }, h.token);
  assert.ok([200, 202].includes(j.status), JSON.stringify(j.json));
  // Lists
  const up = (await api('GET', '/trips?scope=upcoming', null, h)).json.trips;
  assert.ok(up.some((x) => x.tripId === p.tripId));
  assert.ok((await t.api('GET', '/trips', null, h.token)).json.trips, 'records list unchanged without scope');
  // Old build: startMode later keeps the PLANNING room (the 10036 app expects it).
  const old = await reg('OldBuild');
  const r = await t.api('POST', '/convoys', { name: 'Old planned', startMode: 'later' }, old.token);
  assert.equal(r.json.tripStatus, 'PLANNING');
  assert.ok(t.gw.convoys.rooms.has(r.json.groupId));
  // A plan's code is not a live ride: older builds are told it has not started.
  const code = await t.api('POST', '/convoys/join', { code: p.joinCode }, o.token);
  assert.equal(code.status, 409);
  assert.equal(code.json.code, 'PLAN_NOT_STARTED');
});

test('invites, answers, permissions, preview privacy, drafts and the limits', async () => {
  pushes = [];
  const h = await reg('Host'); const a = await reg('Arjun'); const s = await reg('Sneha'); const x = await reg('Stranger');
  await friends(h, a); await friends(h, s);
  const p = await plan(h);
  const inv = await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username, s.username, x.username, 'nobody_zz'] }, h);
  assert.equal(inv.status, 200, JSON.stringify(inv.json));
  const st = Object.fromEntries(inv.json.results.map((r) => [r.username, r.status]));
  assert.equal(st[a.username], 'INVITED');
  assert.equal(st[x.username], 'NOT_A_FRIEND');
  assert.equal(sent('TRIP_INVITE').length, 2);
  assert.equal(sent('TRIP_INVITE')[0].msg.data.channel, 'trip_plans');
  assert.equal(sent('TRIP_INVITE')[0].msg.data.actions, 'going,declined');
  // Again: already invited.
  assert.equal((await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username] }, h)).json.results[0].status, 'ALREADY_INVITED');
  // Only managers invite / edit.
  assert.equal((await api('POST', `/trips/${p.tripId}/invite`, { usernames: [s.username] }, a)).status, 403);
  assert.equal((await api('PATCH', `/trips/${p.tripId}`, { name: 'Mine now' }, a)).status, 403);
  // Strangers see nothing (404), invited riders see the detail.
  assert.equal((await api('GET', `/trips/${p.tripId}`, null, x)).status, 404);
  const d = (await api('GET', `/trips/${p.tripId}`, null, a)).json.trip;
  assert.equal(d.myRsvp, 'invited');
  assert.equal(d.joinCode, null, 'invited riders do not get the code');
  assert.ok(d.riders.every((r) => !('lat' in r) && !('lng' in r)), 'no positions of riders');
  // Answers
  pushes = [];
  assert.equal((await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, a)).json.trip.myRsvp, 'going');
  assert.equal(sent('TRIP_RSVP').length, 1, 'first answer pushed at once');
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'maybe' }, s);
  assert.equal(sent('TRIP_RSVP').length, 1, 'later answers wait for the 10-minute digest');
  clock.t += 11 * 60000;
  await t.gw.convoys.tripPlans.tick();
  assert.equal(sent('TRIP_RSVP').length, 2, 'digest sent by the job');
  assert.match(sent('TRIP_RSVP')[1].msg.body, /2 going, 1 maybe/, 'host + Arjun going, Sneha maybe');
  // A code holder (not invited) previews and answers.
  const prev = await api('GET', `/trips/by-code/${p.joinCode}`, null, x);
  assert.equal(prev.status, 200);
  assert.ok(!('joinCode' in prev.json.trip) && !('riders' in prev.json.trip) && !JSON.stringify(prev.json).includes(a.userId), 'preview: no code, ids or riders');
  assert.equal(prev.json.trip.goingFirstNames.length, 2, 'host + Arjun');
  assert.equal((await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, x)).status, 404, 'no code, not invited: 404');
  assert.equal((await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going', code: p.joinCode }, x)).status, 200);
  // Bad input
  assert.equal((await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'sure' }, a)).status, 422);
  assert.equal((await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, h)).status, 409, 'host cannot answer');
  // Drafts (no time) and a bad time
  const draft = await plan(h, { scheduledAt: null, name: 'Someday ride' });
  assert.equal(draft.trip.scheduledAt, null);
  assert.ok((await api('GET', '/trips?scope=drafts', null, h)).json.trips.some((y) => y.tripId === draft.tripId));
  assert.ok(!(await api('GET', '/trips?scope=upcoming', null, h)).json.trips.some((y) => y.tripId === draft.tripId));
  const far = await api('POST', '/convoys', { name: 'Too far', startMode: 'later', scheduledAt: clock.t + 70 * 24 * HOUR }, h);
  assert.equal(far.status, 422);
  // 20 open plans at most
  const busy = await reg('Busy');
  for (let i = 0; i < 20; i++) await plan(busy, { name: `Plan ${i}` });
  const one = await api('POST', '/convoys', { name: 'One too many', startMode: 'later' }, busy);
  assert.equal(one.status, 409);
  assert.equal(one.json.code, 'TOO_MANY_PLANS');
});

test('edit -> TRIP_CHANGED (muted riders skipped), message filter, late, cancel', async () => {
  const h = await reg('Host'); const a = await reg('Arjun'); const s = await reg('Sneha');
  await friends(h, a); await friends(h, s);
  const p = await plan(h);
  await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username, s.username] }, h);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, a);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, s);
  assert.deepEqual((await api('PUT', `/trips/${p.tripId}/prefs`, { muted: true }, s)).json.prefs.muted, true);
  pushes = [];
  const e = await api('PATCH', `/trips/${p.tripId}`, { scheduledAt: clock.t + 4 * 24 * HOUR }, h);
  assert.equal(e.status, 200, JSON.stringify(e.json));
  const ch = sent('TRIP_CHANGED');
  assert.equal(ch.length, 1);
  assert.deepEqual(ch[0].ids, [a.userId], 'muted Sneha is skipped');
  // Host message: filtered
  assert.equal((await api('POST', `/trips/${p.tripId}/message`, { text: 'call me on 98765 43210' }, h)).status, 422);
  assert.equal((await api('POST', `/trips/${p.tripId}/message`, { text: 'see www.spam.com' }, h)).status, 422);
  assert.equal((await api('POST', `/trips/${p.tripId}/message`, { text: 'Bring rain gear' }, h)).status, 200);
  assert.equal((await api('POST', `/trips/${p.tripId}/message`, { text: 'Bring rain gear' }, a)).status, 403, 'riders cannot message all');
  // Running late
  assert.equal((await api('POST', `/trips/${p.tripId}/late`, { etaMin: 2 }, a)).status, 422);
  pushes = [];
  assert.equal((await api('POST', `/trips/${p.tripId}/late`, { etaMin: 15 }, a)).status, 200);
  assert.ok(sent('TRIP_RUNNING_LATE')[0].ids.includes(h.userId));
  assert.equal((await api('POST', `/trips/${p.tripId}/late`, { etaMin: 15 }, a)).status, 429);
  // Host leaves without co-host: refused; with co-host: hands over
  assert.equal((await api('POST', `/trips/${p.tripId}/leave`, {}, h)).json.code, 'HOST_MUST_HANDOVER');
  // Cancel: muted riders still told
  pushes = [];
  assert.equal((await api('POST', `/trips/${p.tripId}/cancel`, { note: 'Rain forecast' }, h)).status, 200);
  const c = sent('TRIP_CANCELLED');
  assert.deepEqual(c.flatMap((x) => x.ids).sort(), [a.userId, s.userId].sort());
  assert.match(c[0].msg.body, /Rain forecast/);
  assert.ok((await api('GET', '/trips?scope=past', null, a)).json.trips.some((x) => x.tripId === p.tripId && x.status === 'CANCELLED'));
  assert.equal((await api('PATCH', `/trips/${p.tripId}`, { name: 'Back again' }, h)).status, 409);
});

test('start: only the host is in the live ride; riders get TRIP_STARTED and join with join-live', async () => {
  const h = await reg('Host'); const a = await reg('Arjun'); const s = await reg('Sneha');
  await friends(h, a); await friends(h, s);
  const p = await plan(h);
  await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username, s.username] }, h);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, a);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'declined' }, s);
  assert.equal((await api('POST', `/trips/${p.tripId}/start`, {}, a)).status, 403, 'riders cannot start');
  assert.equal((await api('POST', `/trips/${p.tripId}/join-live`, {}, a)).json.code, 'PLAN_NOT_STARTED');
  pushes = [];
  const st = await api('POST', `/trips/${p.tripId}/start`, {}, h);
  assert.equal(st.status, 200, JSON.stringify(st.json));
  const gid = st.json.convoy.groupId;
  assert.equal(st.json.convoy.tripStatus, 'STARTED');
  assert.equal(st.json.convoy.joinCode, p.joinCode, 'same code');
  assert.deepEqual([...t.gw.convoys.rooms.get(gid).riders.keys()], [h.userId], 'only the host');
  const started = sent('TRIP_STARTED');
  assert.deepEqual(started.flatMap((x) => x.ids), [a.userId], 'going riders only (declined Sneha not)');
  assert.equal(started[0].msg.data.actions, 'join,late');
  assert.equal(st.json.trip.status, 'LIVE');
  const j = await api('POST', `/trips/${p.tripId}/join-live`, {}, a);
  assert.equal(j.status, 200, JSON.stringify(j.json));
  assert.ok(t.gw.convoys.rooms.get(gid).riders.has(a.userId));
  assert.equal((await api('POST', `/trips/${p.tripId}/join-live`, {}, s)).json.code, 'NOT_GOING');
  // SOS in the live ride still works (unchanged safety path).
  const sos = await t.api('POST', `/convoys/${gid}/sos`, { clientId: 'sos-plan-1', kind: 'SOS' }, a.token);
  assert.ok(sos.status < 300, JSON.stringify(sos.json));
  // Ride ends -> plan ENDED (lazy)
  await t.gw.convoys.setTripStatus(gid, 'ENDED', { system: true });
  const past = (await api('GET', '/trips?scope=past', null, h)).json.trips;
  assert.ok(past.some((x) => x.tripId === p.tripId && x.status === 'ENDED'));
});

test('heading to the meeting point: window, going riders only get the positions', async () => {
  const h = await reg('Host'); const a = await reg('Arjun'); const m = await reg('Maybe');
  await friends(h, a); await friends(h, m);
  const p = await plan(h, { scheduledAt: clock.t + 3 * HOUR });
  await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username, m.username] }, h);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, a);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'maybe' }, m);
  assert.equal((await api('POST', `/trips/${p.tripId}/heading`, { on: true }, a)).json.code, 'HEADING_TOO_EARLY');
  clock.t += 2.5 * HOUR; // 30 min before
  pushes = [];
  const on = await api('POST', `/trips/${p.tripId}/heading`, { on: true }, a);
  assert.equal(on.status, 200, JSON.stringify(on.json));
  assert.equal(sent('TRIP_HEADING').length, 1);
  assert.equal((await api('POST', `/trips/${p.tripId}/heading`, { on: true }, m)).json.code, 'NOT_GOING');
  const wsH = await t.connect(h.token); const wsM = await t.connect(m.token); const wsA = await t.connect(a.token);
  wsA.sendJson({ type: 'TRIP_POS', tripId: p.tripId, lat: 17.4401, lng: 78.3501 });
  const got = await wsH.next((x) => x.type === 'TRIP_HEADING_POS');
  assert.equal(got.tripId, p.tripId);
  assert.equal(got.firstName, 'Arjun');
  await new Promise((r) => setTimeout(r, 300));
  assert.ok(!wsM.inbox.some((x) => x.type === 'TRIP_HEADING_POS'), 'maybe riders get no positions');
  // The host (not heading) sending a position: ignored.
  wsH.sendJson({ type: 'TRIP_POS', tripId: p.tripId, lat: 17.44, lng: 78.35 });
  await new Promise((r) => setTimeout(r, 300));
  assert.ok(!wsA.inbox.some((x) => x.type === 'TRIP_HEADING_POS'));
  // Off
  await api('POST', `/trips/${p.tripId}/heading`, { on: false }, a);
  t.gw.convoys.tripPlans.lastPos.clear();
  wsA.sendJson({ type: 'TRIP_POS', tripId: p.tripId, lat: 17.4402, lng: 78.3502 });
  await new Promise((r) => setTimeout(r, 300));
  assert.equal(wsH.inbox.filter((x) => x.type === 'TRIP_HEADING_POS').length, 0);
  for (const w of [wsH, wsM, wsA]) w.close();
});

test('reminders: evening before, maybe nudge, 1 h, ready, +3 h, +24 h NOT_STARTED, each once; quiet hours queue', async () => {
  const svc = t.gw.convoys.tripPlans;
  const h = await reg('Host'); const a = await reg('Arjun'); const m = await reg('Maybe');
  await friends(h, a); await friends(h, m);
  // Sat 22 Nov 2026 06:00 IST = 00:30 UTC
  const start = Date.UTC(2026, 10, 22, 0, 30);
  clock.t = Date.UTC(2026, 10, 19, 6, 0); // Thu 11:30 IST
  const p = await plan(h, { scheduledAt: start });
  await api('POST', `/trips/${p.tripId}/invite`, { usernames: [a.username, m.username] }, h);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'going' }, a);
  await api('POST', `/trips/${p.tripId}/rsvp`, { rsvp: 'maybe' }, m);
  await api('PUT', `/trips/${p.tripId}/prefs`, { remindEve: false }, a);
  const at = async (ms) => { clock.t = ms; pushes = []; await svc.tick(); await svc.tick(); return pushes; };
  const mine = new Set([h.userId, a.userId, m.userId]); // other tests' plans are in the same window
  const ofType = (ps, type) => ps.filter((x) => x.msg.type === type && x.msg.data.tripId && [p.tripId, q && q.tripId].includes(x.msg.data.tripId)).flatMap((x) => x.ids).filter((id) => mine.has(id)).sort();
  let q = null;
  const eve = eveningBefore(start, 'Asia/Kolkata');
  assert.equal(new Date(eve).toISOString(), '2026-11-21T14:30:00.000Z', 'Fri 20:00 IST');
  // Fri 07:00 IST: maybe nudge (24 h before is Fri 06:00 IST)
  let ps = await at(Date.UTC(2026, 10, 21, 1, 30));
  assert.deepEqual(ofType(ps, 'TRIP_MAYBE_NUDGE'), [m.userId]);
  assert.equal(ofType(ps, 'TRIP_REMINDER_EVE').length, 0);
  // Fri 20:05 IST: evening reminder to host and maybe (Arjun turned it off), once.
  ps = await at(eve + 5 * 60000);
  assert.deepEqual(ofType(ps, 'TRIP_REMINDER_EVE'), [h.userId, m.userId].sort());
  ps = await at(eve + 10 * 60000);
  assert.equal(ofType(ps, 'TRIP_REMINDER_EVE').length, 0, 'once');
  // Sat 05:05 IST (quiet hours end 05:00): 1 h reminder to host + going, not maybe.
  ps = await at(start - 55 * 60000);
  assert.deepEqual(ofType(ps, 'TRIP_REMINDER_HOUR'), [h.userId, a.userId].sort());
  // 06:00: ready to start (host)
  ps = await at(start + 60000);
  assert.deepEqual(ofType(ps, 'TRIP_READY'), [h.userId]);
  assert.equal(ps.find((x) => x.msg.type === 'TRIP_READY').msg.data.actions, 'start,later10');
  // +3 h: late prompt
  ps = await at(start + 3 * HOUR + 60000);
  assert.deepEqual(ofType(ps, 'TRIP_LATE_HOST'), [h.userId]);
  ps = await at(start + 4 * HOUR);
  assert.equal(ofType(ps, 'TRIP_LATE_HOST').length, 0, 'once');
  // +24 h: NOT_STARTED, host and going told (Sun 06:00 IST, not quiet)
  ps = await at(start + 24 * HOUR + 60000);
  assert.deepEqual(ofType(ps, 'TRIP_NOT_STARTED'), [h.userId, a.userId].sort());
  assert.equal((await api('GET', `/trips/${p.tripId}`, null, h)).json.trip.status, 'NOT_STARTED');
  // Quiet hours: an answer at 23:30 IST waits until 05:00 IST.
  q = await plan(h, { scheduledAt: Date.UTC(2026, 10, 28, 0, 30) });
  await api('POST', `/trips/${q.tripId}/invite`, { usernames: [a.username] }, h);
  clock.t = Date.UTC(2026, 10, 23, 18, 0); // 23:30 IST
  pushes = [];
  await api('POST', `/trips/${q.tripId}/rsvp`, { rsvp: 'going' }, a);
  assert.equal(sent('TRIP_RSVP').length, 0, 'held back');
  ps = await at(Date.UTC(2026, 10, 23, 23, 31)); // 05:01 IST
  assert.equal(ofType(ps, 'TRIP_RSVP').length, 1, 'sent at 05:00');
  assert.equal(quietAt(Date.UTC(2026, 10, 23, 18, 0), 'Asia/Kolkata'), true);
  assert.equal(quietAt(Date.UTC(2026, 10, 23, 23, 31), 'Asia/Kolkata'), false);
});

test('a planned trip never blocks or delays SOS: no room means nothing to clean, the live ride SOS path is unchanged', async () => {
  const h = await reg('Host');
  await plan(h);
  const ride = (await t.api('POST', '/convoys', { name: 'Ride now' }, h.token)).json;
  const sos = await t.api('POST', `/convoys/${ride.groupId}/sos`, { clientId: 'sos-plan-2', kind: 'SOS' }, h.token);
  assert.ok(sos.status < 300, JSON.stringify(sos.json));
  // Ending with the SOS open is still refused (unchanged guard).
  assert.equal((await t.api('POST', `/convoys/${ride.groupId}/status`, { status: 'ENDED' }, h.token)).status, 409);
});
