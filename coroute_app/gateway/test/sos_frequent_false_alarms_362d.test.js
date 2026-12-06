'use strict';
/**
 * v3.62 part D (item 30): repeated false SOS. A rider's own cancels of button SOS are counted per rolling 24 h; at 3
 * or more, the Lead (and the admin emergencies list) gets a small "frequent false alarms" note on that rider's next
 * SOS. The SOS itself is NEVER blocked, delayed, downgraded or capped: same status, same ALERT to everyone, same push.
 * The count is kept apart from falseAlarmAt (the safety network's abuser limits).
 */
process.env.NODE_ENV = 'test';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { netBoot, line, E_LAT, sleep } = require('./_net_helpers');

let h;
const pushCalls = [];
let laneNo = 0;
const lane = () => 91 + (laneNo++) * 0.6;

before(async () => {
  h = await netBoot();
  const orig = h.t.gw.convoys.push;
  h.t.gw.convoys.push = {
    notifyUsers: async (ids, opts) => {
      pushCalls.push({ ids, opts });
      return orig ? orig.notifyUsers(ids, opts) : { sent: 0 };
    },
  };
});
after(async () => { await h.t.gw.shutdown(); });

const userDoc = (uid) => h.t.gw.repo.findUserById(uid);

async function setup() {
  const lng = lane();
  const G = await h.rideOn(line(lng, 17.40, 17.70), { name: 'False Alarm Ride' });
  G.subject = await h.join(G, 'Subject');
  G.pack = await h.join(G, 'Pack');
  G.wLead = await h.net1(G.lead.token, G.gid);
  G.wSub = await h.net1(G.subject.token, G.gid);
  G.wPack = await h.net1(G.pack.token, G.gid);
  G.lng = lng;
  return G;
}

async function close(G) {
  for (const w of [G.wLead, G.wSub, G.wPack]) { try { w.close(); } catch {} }
  await h.endRide(G).catch(() => {});
}

/** A button SOS from the subject, seen by the pack rider. */
async function raise(G, extra = {}) {
  const clientId = `ffa-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const t0 = Date.now();
  G.wSub.sendJson({ type: 'SOS', lat: E_LAT, lng: G.lng, alertType: 'EMERGENCY', source: 'MANUAL', clientId, ...extra });
  const seen = await G.wPack.next((m) => m.type === 'ALERT' && m.alert.clientId === clientId);
  return { alert: seen.alert, ms: Date.now() - t0 };
}

async function cancel(G, alertId, reason = 'CANCELLED') {
  G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId, reason });
  await G.wPack.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === alertId);
}

async function waitCancels(uid, n) {
  for (let i = 0; i < 200; i++) {
    const d = await userDoc(uid);
    if (d && Array.isArray(d.sosSelfCancelAt) && d.sosSelfCancelAt.length >= n) return d;
    await sleep(10);
  }
  throw new Error(`never reached ${n} self cancels`);
}

test('3 own cancels in 24 h: the 4th SOS is delivered as normal; only the Lead gets the note', async () => {
  const G = await setup();
  const uid = G.subject.user.userId;
  for (let i = 0; i < 3; i++) {
    const { alert } = await raise(G);
    assert.equal(alert.frequentFalseAlarms, undefined, `SOS ${i + 1}: no note yet`);
    await cancel(G, alert.alertId, i === 2 ? 'FALSE_ALARM' : 'CANCELLED');
  }
  const doc = await waitCancels(uid, 3);
  assert.equal(doc.sosSelfCancelAt.length, 3);
  // Never the safety network's abuser counter (that one delays / caps outside help).
  assert.ok(!Array.isArray(doc.falseAlarmAt) || doc.falseAlarmAt.length === 0, 'falseAlarmAt untouched');

  G.wLead.frames.length = 0; G.wPack.frames.length = 0; G.wSub.frames.length = 0;
  const pushBefore = pushCalls.length;
  const { alert, ms } = await raise(G);
  assert.ok(ms < 1500, `delivered at once (${ms} ms)`);
  assert.equal(alert.status, 'ASSISTANCE_REQUESTED', 'same status: never downgraded');
  assert.notEqual(alert.resolved, true);
  assert.equal(alert.frequentFalseAlarms, undefined, 'the room-wide ALERT carries no note');

  const leadAlert = await G.wLead.next((m) => m.type === 'ALERT' && m.alert.alertId === alert.alertId);
  assert.equal(leadAlert.alert.status, 'ASSISTANCE_REQUESTED');
  const note = await G.wLead.next((m) => m.type === 'SOS_NOTE' && m.alertId === alert.alertId);
  assert.equal(note.frequentFalseAlarms, 3);
  assert.equal(note.userId, uid);
  await h.settle(60);
  assert.equal(h.got(G.wPack, 'SOS_NOTE').length, 0, 'the pack never gets the note');
  assert.equal(h.got(G.wSub, 'SOS_NOTE').length, 0, 'the rider never gets the note');

  // Still pushed loud to the closed-app riders.
  const pushed = pushCalls.slice(pushBefore).find((c) => c.opts.type === 'GROUP_SOS' && c.opts.data.alertId === alert.alertId);
  assert.ok(pushed, 'the SOS push still goes out');
  assert.equal(pushed.opts.urgent, true);

  // Reconnect / other node: the Lead's snapshot has it, the pack's does not.
  const leadSnap = (await h.t.api('GET', `/convoys/${G.gid}`, null, G.lead.token)).json;
  const packSnap = (await h.t.api('GET', `/convoys/${G.gid}`, null, G.pack.token)).json;
  assert.equal(leadSnap.activeAlerts.find((a) => a.alertId === alert.alertId).frequentFalseAlarms, 3);
  assert.equal(packSnap.activeAlerts.find((a) => a.alertId === alert.alertId).frequentFalseAlarms, undefined);

  // Admin emergencies list (the app's admin panel).
  const list = await h.t.gw.convoys.emergencies();
  assert.equal(list.find((e) => e.alertId === alert.alertId).frequentFalseAlarms, 3);

  await cancel(G, alert.alertId);
  await close(G);
});

test('cancels older than 24 h do not count; help-reached (RESOLVED) never counts', async () => {
  const G = await setup();
  const uid = G.subject.user.userId;
  const d = await userDoc(uid);
  const t = Date.now();
  await h.t.gw.repo.updateUser(d.key, { sosSelfCancelAt: [t - 25 * 3600000, t - 26 * 3600000, t - 30 * 3600000, t - 1000, t - 2000] });
  const { alert } = await raise(G);
  await h.settle(60);
  assert.equal(h.got(G.wLead, 'SOS_NOTE').length, 0, 'only 2 within 24 h: no note');
  G.wSub.sendJson({ type: 'SOS_RESOLVE', alertId: alert.alertId, reason: 'RESOLVED' });
  await G.wPack.next((m) => m.type === 'ALERT_RESOLVED' && m.alertId === alert.alertId);
  await h.settle(60);
  assert.equal((await userDoc(uid)).sosSelfCancelAt.length, 5, '"Help reached me" is not a false alarm');
  await close(G);
});

test('a crash-detection alarm the rider cancels is not counted against them', async () => {
  const G = await setup();
  const uid = G.subject.user.userId;
  const { alert } = await raise(G, { alertType: 'CRASH', source: 'CRASH_AUTO', auto: true });
  await cancel(G, alert.alertId);
  await h.settle(80);
  const d = await userDoc(uid);
  assert.ok(!Array.isArray(d.sosSelfCancelAt) || d.sosSelfCancelAt.length === 0);
  await close(G);
});
