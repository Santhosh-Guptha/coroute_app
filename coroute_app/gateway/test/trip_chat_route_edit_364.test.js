'use strict';
/**
 * v3.64 planned trips, round 2: trip chat (src/chat.js kind 'trip', chatId tc_<trip>) and route editing after saving
 * (PATCH /api/trips/:tripId with start / destination / stops / round trip + polyline / durationS).
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const F = require('../src/friends');
const U = require('../src/usernames');

const NEW = { 'X-CoRoute-Build': '10037' };
const HOUR = 3600000;
const BASE = Date.UTC(2026, 10, 19, 6, 0); // 11:30 IST: never quiet hours
let t; let n = 0; let tripPushes = []; let chatPushes = []; const clock = { t: BASE };

beforeEach(() => { clock.t = BASE; tripPushes = []; chatPushes = []; });
before(async () => {
  t = await boot();
  const svc = t.gw.convoys.tripPlans;
  svc.pushOf = () => ({ notifyUsers: async (ids, msg) => { tripPushes.push({ ids, msg }); return { sent: ids.length }; } });
  svc.clock = () => clock.t;
  // The chat fan-out pushes through hub.push (digest per trip).
  const hp = t.gw.hub.push || (t.gw.hub.push = {});
  hp.notifyDigest = async (userId, opts, o) => { chatPushes.push({ userId, opts, key: o && o.key }); return { sent: 1 }; };
  hp.notifyUsers = async (ids, opts) => { for (const userId of ids) chatPushes.push({ userId, opts }); return { sent: ids.length }; };
  hp.onSocketEvent = async () => {};
});
after(async () => { await t.gw.shutdown(); });

const reg = async (tag) => {
  n++;
  const r = await t.register(`${tag} Rider${n}`, `tchat${n}.${tag.toLowerCase()}@coroute.test`);
  const u = await U.ensureUsername(t.gw.repo, await t.gw.repo.findUserById(r.user.userId));
  return { ...r, userId: r.user.userId, username: u.username };
};
const friends = async (a, b) => { await F.sendRequest(t.gw.soda, a.userId, b.userId); await F.sendRequest(t.gw.soda, b.userId, a.userId); };
const api = (m, p, body, who, h = {}) => t.api(m, p, body, who.token, { ...NEW, ...h });
const settle = () => new Promise((r) => setTimeout(r, 60));

async function trip() {
  const h = await reg('Host'); const a = await reg('Arjun'); const m = await reg('Maybe'); const i = await reg('Invited'); const d = await reg('Declined');
  for (const x of [a, m, i, d]) await friends(h, x);
  const r = await api('POST', '/convoys', { name: 'Chat ride', startMode: 'later', scheduledAt: clock.t + 3 * 24 * HOUR,
    start: { lat: 17.44, lng: 78.35, name: 'Gachibowli' }, destination: { lat: 17.24, lng: 77.86, name: 'Ananthagiri' },
    polyline: 'abc_def~ghi', durationS: 7800 }, h);
  assert.equal(r.status, 201, JSON.stringify(r.json));
  const tripId = r.json.tripId;
  const inv = await api('POST', `/trips/${tripId}/invite`, { usernames: [a.username, m.username, i.username, d.username] }, h);
  assert.equal(inv.status, 200, JSON.stringify(inv.json));
  assert.equal((await api('POST', `/trips/${tripId}/rsvp`, { rsvp: 'going' }, a)).status, 200);
  assert.equal((await api('POST', `/trips/${tripId}/rsvp`, { rsvp: 'maybe' }, m)).status, 200);
  assert.equal((await api('POST', `/trips/${tripId}/rsvp`, { rsvp: 'declined' }, d)).status, 200);
  return { h, a, m, i, d, tripId };
}

test('trip chat: who reads and writes, text filter, digest push, mute, unread badge, announcement', async () => {
  const { h, a, m, i, d, tripId } = await trip();
  const det = (await api('GET', `/trips/${tripId}`, null, h)).json.trip;
  assert.match(det.chatId, /^tc_[a-z0-9]{8}$/);
  assert.equal(det.chatCanSend, true);
  assert.equal(det.polyline, 'abc_def~ghi');
  assert.equal(det.durationS, 7800);
  const chatId = det.chatId;
  // Invited rider: reads, cannot write. Declined rider and strangers: no chat.
  assert.equal((await api('GET', `/trips/${tripId}`, null, i)).json.trip.chatCanSend, false);
  const ri = await api('GET', `/chats/${chatId}/messages`, null, i);
  assert.equal(ri.status, 200);
  assert.equal(ri.json.chat.kind, 'trip');
  assert.equal(ri.json.chat.closedReason, 'NOT_GOING');
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'hello' }, i)).status, 403);
  assert.equal((await api('GET', `/chats/${chatId}/messages`, null, d)).status, 404);
  const stranger = await reg('Stranger');
  assert.equal((await api('GET', `/chats/${chatId}/messages`, null, stranger)).status, 404);
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'hi' }, stranger)).status, 404);
  // Going and maybe write; numbers are fine; links and bad words are refused.
  const ok = await api('POST', `/chats/${chatId}/messages`, { text: 'Meet at 5:45, fuel at km 12' }, a);
  assert.equal(ok.status, 201, JSON.stringify(ok.json));
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'See www.example.com' }, m)).json.code, 'LINK');
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'you shit' }, m)).json.code, 'LANGUAGE');
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'I may come' }, m)).status, 201);
  await settle();
  // Pushes: TRIP_CHAT to the other writers (host + maybe for Arjun's message), never to invited / declined.
  const fromArjun = chatPushes.filter((p) => p.opts.data.messageId === undefined && p.opts.body.startsWith('Arjun'));
  assert.deepEqual(fromArjun.map((p) => p.userId).sort(), [h.userId, m.userId].sort());
  assert.ok(chatPushes.every((p) => p.opts.type === 'TRIP_CHAT' && p.opts.data.tripId === tripId && p.opts.data.open === 'chat' && p.key === tripId));
  assert.ok(!chatPushes.some((p) => [i.userId, d.userId].includes(p.userId)));
  assert.ok(chatPushes.every((p) => p.opts.fromUserId), 'sender id for the block check in push prefs');
  // Mute: the host mutes the trip -> no chat push to the host.
  chatPushes = [];
  await api('PUT', `/trips/${tripId}/prefs`, { muted: true }, h);
  await api('POST', `/chats/${chatId}/messages`, { text: 'Anyone bringing a pump?' }, a);
  await settle();
  assert.ok(!chatPushes.some((p) => p.userId === h.userId));
  assert.ok(chatPushes.some((p) => p.userId === m.userId));
  // Unread badge on the trip card and the chat list.
  const up = (await api('GET', '/trips?scope=upcoming', null, h)).json.trips.find((x) => x.tripId === tripId);
  assert.equal(up.chatId, chatId);
  assert.equal(up.chatUnread, 3);
  const list = (await api('GET', '/chats', null, h)).json;
  const row = list.chats.find((c) => c.chatId === chatId);
  assert.equal(row.kind, 'trip');
  assert.equal(row.unread, 3);
  assert.equal((await api('GET', '/chats/unread', null, h)).json.messages, 3);
  await api('POST', `/chats/${chatId}/read`, {}, h);
  assert.equal((await api('GET', '/trips?scope=upcoming', null, h)).json.trips.find((x) => x.tripId === tripId).chatUnread, 0);
  // The host's "Message riders" announcement lands in the thread.
  assert.equal((await api('POST', `/trips/${tripId}/message`, { text: 'Leaving sharp at 6' }, h)).status, 200);
  const msgs = (await api('GET', `/chats/${chatId}/messages`, null, a)).json.messages;
  const ann = msgs.find((x) => x.text === 'Leaving sharp at 6');
  assert.ok(ann && ann.announcement === true);
  assert.equal(tripPushes.filter((p) => p.msg.type === 'TRIP_MESSAGE').length, 2, 'announcement push to going + maybe');
  // Leaving the trip removes access.
  assert.equal((await api('POST', `/trips/${tripId}/leave`, {}, m)).status, 200);
  assert.equal((await api('GET', `/chats/${chatId}/messages`, null, m)).status, 404);
});

test('trip chat: blocks hide messages both ways and skip pushes; moderation and reports; read only after cancel', async () => {
  const { h, a, m, tripId } = await trip();
  const chatId = (await api('GET', `/trips/${tripId}`, null, h)).json.trip.chatId;
  await F.block(t.gw.soda, a.userId, m.userId); // Arjun blocks Maybe
  chatPushes = [];
  const mm = await api('POST', `/chats/${chatId}/messages`, { text: 'Hello all' }, m);
  assert.equal(mm.status, 201);
  await settle();
  assert.ok(!chatPushes.some((p) => p.userId === a.userId), 'no push to the rider who blocked the sender');
  assert.ok(chatPushes.some((p) => p.userId === h.userId));
  const am = await api('POST', `/chats/${chatId}/messages`, { text: 'Morning' }, a);
  assert.equal(am.status, 201);
  const seenByA = (await api('GET', `/chats/${chatId}/messages`, null, a)).json.messages.map((x) => x.text);
  assert.ok(!seenByA.includes('Hello all'));
  const seenByM = (await api('GET', `/chats/${chatId}/messages`, null, m)).json.messages.map((x) => x.text);
  assert.ok(!seenByM.includes('Morning'));
  const seenByH = (await api('GET', `/chats/${chatId}/messages`, null, h)).json.messages.map((x) => x.text);
  assert.ok(seenByH.includes('Hello all') && seenByH.includes('Morning'));
  // Report (not your own), once per rider; host moderation deletes any message, riders only their own.
  const mid = mm.json.message.messageId;
  assert.equal((await api('POST', `/chats/${chatId}/messages/${mid}/report`, { reason: 'spam' }, h)).status, 200);
  assert.equal((await api('POST', `/chats/${chatId}/messages/${mid}/report`, { reason: 'spam' }, h)).status, 200);
  assert.equal((await api('POST', `/chats/${chatId}/messages/${mid}/report`, {}, m)).json.code, 'OWN_MESSAGE');
  assert.equal((await t.gw.soda.query('chat_reports', { messageId: mid })).length, 1);
  assert.equal((await api('DELETE', `/chats/${chatId}/messages/${am.json.message.messageId}`, null, m)).status, 403);
  assert.equal((await api('DELETE', `/chats/${chatId}/messages/${mid}`, null, h)).status, 200);
  // Cancelled: readable, read only.
  assert.equal((await api('POST', `/trips/${tripId}/cancel`, { note: 'Rain' }, h)).status, 200);
  const after = await api('GET', `/chats/${chatId}/messages`, null, a);
  assert.equal(after.status, 200);
  assert.equal(after.json.chat.closedReason, 'TRIP_OVER');
  assert.equal((await api('POST', `/chats/${chatId}/messages`, { text: 'Next time' }, a)).status, 403);
});

test('route editing after saving: host changes the route, riders get TRIP_CHANGED, old line cleared; validation', async () => {
  const { h, a, i, d, tripId } = await trip();
  tripPushes = [];
  const r = await api('PATCH', `/trips/${tripId}`, {
    start: { lat: 17.45, lng: 78.38, name: 'Hitech City' }, destination: { lat: 17.0, lng: 78.0, name: 'Vikarabad' },
    stops: [{ lat: 17.3, lng: 78.2, name: 'Chevella', category: 'FOOD' }], roundTrip: true, polyline: 'new_line~1', durationS: 9000,
    meetingPoint: { lat: 17.45, lng: 78.38, name: 'Metro station' },
  }, h);
  assert.equal(r.status, 200, JSON.stringify(r.json));
  assert.equal(r.json.trip.destination.name, 'Vikarabad');
  assert.equal(r.json.trip.stops.length, 1);
  assert.equal(r.json.trip.roundTrip, true);
  assert.equal(r.json.trip.polyline, 'new_line~1');
  assert.equal(r.json.trip.durationS, 9000);
  assert.ok(r.json.trip.distanceKm > 0);
  const ch = tripPushes.filter((p) => p.msg.type === 'TRIP_CHANGED');
  const to = ch.flatMap((p) => p.ids).sort();
  assert.ok(to.includes(a.userId) && to.includes(i.userId), 'going and invited riders are told');
  assert.ok(!to.includes(d.userId) && !to.includes(h.userId));
  assert.match(ch[0].msg.title, /route changed/);
  // A route change without a new line clears the old one (weather never shows the old road).
  const r2 = await api('PATCH', `/trips/${tripId}`, { stops: [] }, h);
  assert.equal(r2.json.trip.polyline, '');
  assert.equal(r2.json.trip.durationS, 0);
  // A name-only change keeps the line.
  await api('PATCH', `/trips/${tripId}`, { stops: [], polyline: 'line2', durationS: 100 }, h);
  assert.equal((await api('PATCH', `/trips/${tripId}`, { name: 'Renamed ride' }, h)).json.trip.polyline, 'line2');
  // Validation: a bad place, no destination on a one-way trip, riders cannot edit, bad polyline ignored.
  assert.equal((await api('PATCH', `/trips/${tripId}`, { destination: { lat: 999, lng: 0, name: 'x' } }, h)).json.code, 'BAD_DESTINATION');
  assert.equal((await api('PATCH', `/trips/${tripId}`, { destination: null, roundTrip: false }, h)).json.code, 'DESTINATION_REQUIRED');
  assert.equal((await api('PATCH', `/trips/${tripId}`, { stops: [] }, a)).status, 403);
  const bad = await api('PATCH', `/trips/${tripId}`, { stops: [], polyline: 'bad line <script>' }, h);
  assert.equal(bad.json.trip.polyline, '');
});
