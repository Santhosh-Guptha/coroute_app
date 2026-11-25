'use strict';
/**
 * v3.57.4 safety audit (S1): SOS delivery receipts (src/sos_receipts.js).
 *  - a rider whose socket only LOOKS open (no SOS_SEEN) is pushed after the fallback delay; a rider who confirmed is not;
 *  - an older app on an open socket (no 'seen1') is left alone, as before;
 *  - the room hears SOS_SEEN_BY (capability seen1 only); own alert / stranger / closed alert are ignored;
 *  - nobody confirmed: one re-alert with a new eventId; somebody confirmed or answered: none;
 *  - a closed alert stops everything; the push cap is respected.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot, sleep } = require('./_helpers');
const { SosReceipts } = require('../src/sos_receipts');

let t, gw;
before(async () => { t = await boot(); gw = t.gw; });
after(async () => { await gw.shutdown(); });

let n = 0;
const register = async (name) => {
  n++;
  return JSON.parse(JSON.stringify(await gw.auth.register({
    name: `${name} ${n}`, email: `seen${n}@coroute.test`, password: 'Password#123', phone: `+9198755${String(10000 + n).slice(-5)}`,
    vehicleType: 'Motorcycle', vehicleNo: `TS13AB${String(1000 + n).slice(-4)}`,
    emergencyContact: '+919000000001', emergencyContactName: 'Family Contact',
  })));
};
async function ride(names) {
  const users = [];
  for (const nm of names) users.push(await register(nm));
  const c = (await t.api('POST', '/convoys', { name: 'Ghat ride' }, users[0].token)).json;
  for (const u of users.slice(1)) assert.equal((await t.api('POST', '/convoys/join', { code: c.joinCode }, u.token)).status, 200);
  return { c, users };
}
function fakePush() {
  const calls = [];
  const real = gw.convoys.push;
  gw.convoys.push = { notifyUsers: async (ids, opts) => { calls.push({ ids: [...ids], opts }); return { sent: ids.length }; } };
  return { calls, restore: () => { gw.convoys.push = real; } };
}
/** A room socket that announces capabilities like the app does. */
async function joinWith(token, groupId, caps) {
  const ws = await t.connect(token);
  ws.sendJson({ type: 'JOIN', groupId, ...(caps ? { caps } : {}) });
  await ws.next((m) => m.type === 'SNAPSHOT');
  return ws;
}

test('the gateway announces seen1 and the live service tracks a raised SOS', async () => {
  const { c, users } = await ride(['Asha Host', 'Kiran Down', 'Meera Seen']);
  const ws = await t.connect(users[0].token);
  const hello = await ws.next((m) => m.type === 'HELLO');
  assert.ok(hello.features.includes('seen1'));
  ws.close();
  const p = fakePush();
  try {
    const r = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: 'seen-0', lat: 17.4, lng: 78.4 }, users[1].token);
    assert.equal(r.status, 201);
    assert.deepEqual(gw.sosReceipts.counts(r.json.alertId), { alertId: r.json.alertId, seen: 0, total: 2 });
    await gw.convoys.resolveSos(c.groupId, users[1].user, r.json.alertId);
    assert.equal(gw.sosReceipts.counts(r.json.alertId), null, 'a closed alert is no longer tracked');
  } finally { p.restore(); }
});

test('fallback push: silent "connected" phones are pushed, confirmed phones and older apps are not; room hears SOS_SEEN_BY', async () => {
  const { c, users } = await ride(['Asha Host', 'Kiran Down', 'Meera Seen', 'Ravi Silent', 'Old App']);
  const [host, down, seenUser, silent, old] = users;
  const wsHost = await joinWith(host.token, c.groupId, ['net1', 'seen1']);
  const wsDown = await joinWith(down.token, c.groupId, ['net1', 'seen1']);
  const wsSeen = await joinWith(seenUser.token, c.groupId, ['net1', 'seen1']);
  const wsSilent = await joinWith(silent.token, c.groupId, ['net1', 'seen1']); // looks open, never confirms
  const wsOld = await joinWith(old.token, c.groupId, null); // an app from before 'seen1'
  const p = fakePush();
  try {
    wsDown.sendJson({ type: 'SOS', clientId: 'seen-1', lat: 17.41, lng: 78.41 });
    const alert = (await wsSeen.next((m) => m.type === 'ALERT')).alert;
    // Meera's phone raised its alarm; the host answers "I'm going" (also counts as knowing).
    wsSeen.sendJson({ type: 'SOS_SEEN', alertId: alert.alertId });
    const by = await wsDown.next((m) => m.type === 'SOS_SEEN_BY');
    assert.deepEqual({ alertId: by.alertId, seen: by.seen, total: by.total }, { alertId: alert.alertId, seen: 1, total: 4 });
    wsSeen.sendJson({ type: 'SOS_SEEN', alertId: alert.alertId }); // again: no second broadcast
    wsDown.sendJson({ type: 'SOS_SEEN', alertId: alert.alertId }); // own alert: ignored
    await gw.convoys.respondSos(c.groupId, host.user, { alertId: alert.alertId, kind: 'GOING' });
    await sleep(60);
    assert.equal(wsOld.inbox.filter((m) => m.type === 'SOS_SEEN_BY').length, 0, 'older apps never get the new message');
    assert.deepEqual(gw.sosReceipts.counts(alert.alertId), { alertId: alert.alertId, seen: 2, total: 4 });

    p.calls.length = 0;
    const pushed = gw.sosReceipts.runFallback(alert.alertId);
    assert.deepEqual(pushed, [silent.user.userId], 'only the phone that looks connected but never confirmed');
    await sleep(20);
    const call = p.calls.find((x) => x.opts.type === 'GROUP_SOS');
    assert.ok(call);
    assert.deepEqual(call.ids, [silent.user.userId]);
    assert.equal(call.opts.skipConnected, false, 'pushed although the socket looks open');
    assert.equal(call.opts.urgent, true);
    assert.equal(call.opts.data.eventId, `SOS:${alert.alertId}:R`, 'same id as the first push: nobody is pushed twice');
    assert.deepEqual(Object.keys(call.opts.data).sort(), ['alertId', 'eventId', 'groupId'], 'no position, no medical data');
    assert.deepEqual(gw.sosReceipts.runFallback(alert.alertId), [], 'runs once');
    // Somebody knows: no "nobody has seen it" re-alert.
    assert.deepEqual(gw.sosReceipts.runUnseen(alert.alertId), []);
  } finally {
    p.restore();
    for (const ws of [wsHost, wsDown, wsSeen, wsSilent, wsOld]) ws.close();
  }
});

test('nobody confirmed: one re-alert with a new eventId; strangers and other rides cannot confirm; closed alert stops it', async () => {
  const { c, users } = await ride(['Asha Host', 'Kiran Down', 'Meera Away']);
  const other = await ride(['Other Host', 'Other Rider']);
  const p = fakePush();
  try {
    const r = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: 'seen-2', lat: 17.4, lng: 78.4 }, users[1].token);
    const alertId = r.json.alertId;
    // A rider of another ride, and a wrong group id, change nothing.
    assert.equal(gw.sosReceipts.seen(other.c.groupId, other.users[1].user, alertId).ok, false);
    assert.equal(gw.sosReceipts.seen(c.groupId, other.users[1].user, alertId).ok, false);
    assert.equal(gw.sosReceipts.seen(c.groupId, users[1].user, alertId).ok, false, 'never the rider in trouble');
    assert.equal(gw.sosReceipts.counts(alertId).seen, 0);
    p.calls.length = 0;
    const again = gw.sosReceipts.runUnseen(alertId);
    assert.deepEqual(again.sort(), [users[0].user.userId, users[2].user.userId].sort());
    await sleep(20);
    const call = p.calls.find((x) => x.opts.type === 'GROUP_SOS');
    assert.equal(call.opts.data.eventId, `SOS:${alertId}:R2`, 'a new id: it rings again');
    assert.match(call.opts.body, /Nobody has answered yet/);
    assert.deepEqual(gw.sosReceipts.runUnseen(alertId), [], 'only once');

    // A second SOS closed before the timers: nothing is pushed for it.
    const r2 = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: 'seen-3', lat: 17.4, lng: 78.4 }, users[2].token);
    await gw.convoys.resolveSos(c.groupId, users[2].user, r2.json.alertId);
    p.calls.length = 0;
    assert.deepEqual(gw.sosReceipts.runFallback(r2.json.alertId), []);
    assert.deepEqual(gw.sosReceipts.runUnseen(r2.json.alertId), []);
    assert.equal(p.calls.length, 0);
  } finally { p.restore(); }
});

test('timers: the fallback fires by itself; an SOS capped by the v3.62 push limit gets no fallback push', async () => {
  const { c, users } = await ride(['Asha Host', 'Kiran Down']);
  const p = fakePush();
  const quick = new SosReceipts({ convoys: gw.convoys, hub: gw.hub, pushOf: () => gw.convoys.push, logger: { warn() {} }, fallbackMs: 2000, unseenMs: 7000 });
  // (the constructor clamps nothing: these are direct values) use short timers for the test
  quick.fallbackMs = 40; quick.unseenMs = 90;
  quick.attach();
  try {
    const r = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: 'seen-4', lat: 17.4, lng: 78.4 }, users[1].token);
    p.calls.length = 0;
    await sleep(160);
    const ids = p.calls.filter((x) => x.opts.type === 'GROUP_SOS').map((x) => x.opts.data.eventId);
    assert.deepEqual(ids, [`SOS:${r.json.alertId}:R`, `SOS:${r.json.alertId}:R2`], 'fallback, then the re-alert');
    await gw.convoys.resolveSos(c.groupId, users[1].user, r.json.alertId);

    const r2 = await t.api('POST', `/convoys/${c.groupId}/sos`, { clientId: 'seen-5', lat: 17.4, lng: 78.4 }, users[1].token);
    (gw.convoys._sosCapped || (gw.convoys._sosCapped = new Set())).add(r2.json.alertId);
    p.calls.length = 0;
    assert.deepEqual(quick.runFallback(r2.json.alertId), []);
    assert.deepEqual(quick.runUnseen(r2.json.alertId), []);
    assert.equal(p.calls.length, 0);
    gw.convoys._sosCapped.delete(r2.json.alertId);
    await gw.convoys.resolveSos(c.groupId, users[1].user, r2.json.alertId);
  } finally { quick.stop(); p.restore(); }
});
