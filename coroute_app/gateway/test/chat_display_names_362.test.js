'use strict';
/**
 * v3.62 (owner, 5 Dec 2026): chat shows display names by the short-name rule, never usernames as the main label.
 * The DM row in GET /chats, POST /chats/dm and the DM meta of GET /chats/:id/messages carry `displayName`
 * (firstNameOf: "Kiran Sharma" -> "Kiran", "QA Rookie" -> "QA R.", never a surname); `title` stays the username
 * for older builds. Message senders already carry from.displayName.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const { SOCKET_EVENTS } = require('../src/push');
const { boot } = require('./_helpers');

let t; let seq = 0;
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

async function rider(name) {
  seq++;
  return t.register(name, `dn362_${seq}_${Date.now()}@coroute.test`);
}
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}

test('DM payloads carry the short display name; title stays the username', async () => {
  const a = await rider('Anu Prakash');
  const b = await rider('Kiran Sharma');
  await befriend(a, b);
  const dm = await t.api('POST', '/chats/dm', { username: b.user.username }, a.token);
  assert.equal(dm.status, 200, JSON.stringify(dm.json));
  assert.equal(dm.json.chat.displayName, 'Kiran');
  assert.equal(dm.json.chat.title, b.user.username, 'old builds keep the title');
  const id = dm.json.chat.chatId;
  assert.equal((await t.api('POST', `/chats/${id}/messages`, { text: 'Sunday?' }, a.token)).status, 201);

  const list = await t.api('GET', '/chats', null, b.token);
  const row = list.json.chats.find((c) => c.chatId === id);
  assert.equal(row.displayName, 'Anu');
  assert.ok(!row.displayName.includes('Prakash'), 'never a surname');

  const msgs = await t.api('GET', `/chats/${id}/messages`, null, b.token);
  assert.equal(msgs.json.chat.displayName, 'Anu');
  assert.equal(msgs.json.chat.username, a.user.username);
  assert.equal(msgs.json.messages[0].from.displayName, 'Anu');
});

test('a two-letter first name takes the next initial', async () => {
  const a = await rider('Me Here');
  const b = await rider('QA Rookie');
  await befriend(a, b);
  const dm = await t.api('POST', '/chats/dm', { username: b.user.username }, a.token);
  assert.equal(dm.json.chat.displayName, 'QA R.');
});

test('the chat socket event and its push title carry the short name, never the username', async () => {
  const a = await rider('Meena Iyer');
  const b = await rider('Bala Krishnan');
  await befriend(a, b);
  const id = (await t.api('POST', '/chats/dm', { username: b.user.username }, a.token)).json.chat.chatId;
  const wsB = await t.connect(b.token);
  await new Promise((r) => setTimeout(r, 50));
  assert.equal((await t.api('POST', `/chats/${id}/messages`, { text: 'Fuel stop?' }, a.token)).status, 201);
  const live = await wsB.next((m) => m.type === 'CHAT_MESSAGE');
  wsB.close();
  assert.equal(live.fromName, 'Meena');
  const push = SOCKET_EVENTS.CHAT_MESSAGE(live);
  assert.equal(push.title, 'Meena');
  assert.ok(!push.title.includes(a.user.username));
  assert.equal(SOCKET_EVENTS.CHAT_MESSAGE({ fromName: 'Kiran', username: 'kiran.x', crewName: 'Deccan Riders' }).title, 'Kiran in Deccan Riders');
  assert.equal(SOCKET_EVENTS.CHAT_MESSAGE({ username: 'kiran.x' }).title, 'New message', 'no name: never the username');
});
