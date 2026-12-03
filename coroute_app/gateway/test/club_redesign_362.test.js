'use strict';
/**
 * v3.62 gateway gaps for the redesigned club / community / rewards / review screens
 * (docs/design/v3.62_redesign/CONTRACT_v3.62.md, "Gateway build notes, round 2"):
 *   GET join-rules (clubJoinRules), club look / city / house rules / cover / pinned chat message and discover
 *   city + sort (redesignV362), "meets N of M" on join requests (clubJoinRules), club Road points total and the
 *   values table (roadCred), stay answers on place reviews (reviewsV2). Every switch off = 404 (or ignored on the
 *   older endpoints), members are refused admin actions, and hidden numbers never leak.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const F = require('../src/friends');
const CR = require('../src/crews');
const CH = require('../src/chat');
const RC = require('../src/road_cred');
const { boot } = require('./_helpers');

let t; let seq = 0;
const FLAGS = ['roadCred', 'clubJoinRules', 'reviewsV2', 'redesignV362', 'ridingPrivacy'];
before(async () => {
  t = await boot();
  for (const f of FLAGS) await t.gw.featureFlags.set(f, true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

/** Registers a rider from its own client address (the sign-up limit is 30 per address per 15 minutes). */
async function rider(name) {
  seq++;
  const r = await t.api('POST', '/auth/register', {
    name, email: `cr362_${seq}_${Date.now()}@coroute.test`, password: 'Password#123',
    phone: `+9196${String(10000000 + seq).slice(-8)}`, vehicleType: 'Motorcycle', vehicleNo: `TS07CR${String(1000 + seq).slice(-4)}`,
    emergencyContact: '+919000000001', emergencyContactName: 'Family Contact',
  }, null, { 'X-Forwarded-For': `198.51.100.${seq % 250}` });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return r.json;
}
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
async function befriend(x, y) {
  const out = await F.sendRequest(t.soda, x.user.userId, y.user.userId);
  if (out.status === 'REQUESTED') await F.respond(t.soda, y.user.userId, out.edge.requestId, true);
}
async function withFlagOff(id, fn) {
  await t.gw.featureFlags.set(id, false, { reason: 'test' });
  try { await fn(); } finally { await t.gw.featureFlags.set(id, true, { reason: 'test' }); }
}
/** A public club with an admin, a co-admin and a member. */
async function club(name, visibility = 'public') {
  const admin = await rider(`${name} Admin`);
  const co = await rider(`${name} Co`);
  const mem = await rider(`${name} Member`);
  const crew = (await t.api('POST', '/crews', { name, visibility: 'public' }, admin.token)).json.crew;
  for (const x of [co, mem]) assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, x.token)).json.status, 'MEMBER');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}/members/${co.user.username}`, { role: 'CO_ADMIN' }, admin.token)).status, 200);
  if (visibility === 'private') assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { visibility: 'private' }, admin.token)).status, 200);
  return { admin, co, mem, crew };
}
const upload = (crewId, token, query = '') => fetch(`${t.base}/crews/${crewId}/cover${query}`, { method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/png' }, body: PNG })
  .then(async (r) => ({ status: r.status, json: await r.json().catch(() => ({})) }));

test('GET join-rules: members and admins read them; non-members 404; switch off 404', async () => {
  const { admin, mem, crew } = await club('Rule Readers');
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 300, minRides: 2 }, admin.token)).status, 200);
  const a = await t.api('GET', `/crews/${crew.crewId}/join-rules`, null, admin.token);
  assert.equal(a.status, 200, JSON.stringify(a.json));
  assert.equal(a.json.rules.minKm, 300);
  assert.equal(a.json.canEdit, true);
  assert.equal(a.json.rules.updatedBy, undefined, 'no userId leaves');
  const m = await t.api('GET', `/crews/${crew.crewId}/join-rules`, null, mem.token);
  assert.deepEqual([m.status, m.json.canEdit, m.json.rules.minRides, m.json.allowApprovalOverride], [200, false, 2, true]);
  const stranger = await rider('Rule Stranger');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/join-rules`, null, stranger.token)).status, 404);
  await withFlagOff('clubJoinRules', async () => {
    const off = await t.api('GET', `/crews/${crew.crewId}/join-rules`, null, admin.token);
    assert.deepEqual([off.status, off.json.code], [404, 'FEATURE_OFF']);
  });
});

test('club look: fixed inks and accents, ring text up to 28; admin and co-admins only; on GET crew; off = ignored', async () => {
  assert.deepEqual([...CR.STAMP_INKS], RC.UNLOCKS.filter((u) => u.slot === 'stampInk').map((u) => u.id), 'stamp inks = the unlock ids');
  const { admin, co, mem, crew } = await club('Ink Riders');
  const ok = await t.api('PATCH', `/crews/${crew.crewId}`, { look: { stampInk: 'rust', ringText: 'DECCAN RIDERS · HYDERABAD', accent: 'monsoon' }, city: 'Hyderabad' }, co.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.deepEqual(ok.json.crew.look, { stampInk: 'rust', ringText: 'DECCAN RIDERS · HYDERABAD', accent: 'monsoon' });
  assert.equal(ok.json.crew.city, 'Hyderabad');
  // partial change keeps the rest
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { look: { accent: 'night' } }, admin.token)).json.crew.look.stampInk, 'rust');
  const seen = await t.api('GET', `/crews/${crew.crewId}`, null, mem.token);
  assert.deepEqual(seen.json.crew.look, { stampInk: 'rust', ringText: 'DECCAN RIDERS · HYDERABAD', accent: 'night' });
  assert.equal(seen.json.crew.canEditClub, false);

  const long = await t.api('PATCH', `/crews/${crew.crewId}`, { look: { ringText: 'X'.repeat(29) } }, admin.token);
  assert.deepEqual([long.status, long.json.code, long.json.reason], [400, 'RING_TEXT', 'TOO_LONG']);
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { look: { ringText: 'Call 98765 43210' } }, admin.token)).json.code, 'RING_TEXT');
  for (const look of [{ stampInk: 'purple' }, { accent: 'neon' }, { font: 'bold' }]) {
    const r = await t.api('PATCH', `/crews/${crew.crewId}`, { look }, admin.token);
    assert.deepEqual([r.status, r.json.code], [400, 'BAD_LOOK'], JSON.stringify(look));
  }
  const refused = await t.api('PATCH', `/crews/${crew.crewId}`, { look: { stampInk: 'gold' } }, mem.token);
  assert.deepEqual([refused.status, refused.json.code], [403, 'NOT_CREW_ADMIN']);
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { name: 'Renamed By Co' }, co.token)).status, 403, 'name stays admin only');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { name: 'Renamed Mixed', look: { accent: 'sunrise' } }, co.token)).status, 403, 'mixed edit needs the admin');

  await withFlagOff('redesignV362', async () => {
    const g = await t.api('GET', `/crews/${crew.crewId}`, null, admin.token);
    assert.equal(g.json.crew.look, undefined, 'off: no new fields');
    assert.equal(g.json.pinned, undefined);
    assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { look: { stampInk: 'teal' } }, co.token)).status, 403, 'off: look ignored, older admin-only rule applies');
    await t.api('PATCH', `/crews/${crew.crewId}`, { look: { stampInk: 'teal' }, description: 'Still here' }, admin.token);
  });
  assert.equal((await CR.getCrew(t.soda, crew.crewId)).look.stampInk, 'rust', 'look unchanged while off');
});

test('cover photo + framing: admin and co-admins, 2 MB pipeline, crop checked; off = 404', async () => {
  const { admin, co, mem, crew } = await club('Cover Crew');
  const up = await upload(crew.crewId, co.token, '?zoom=2&x=0.3&y=0.6');
  assert.equal(up.status, 201, JSON.stringify(up.json));
  assert.match(up.json.cover.url, /\/api\/avatars\/av_/);
  assert.deepEqual(up.json.cover.crop, { zoom: 2, x: 0.3, y: 0.6 });
  const g = await t.api('GET', `/crews/${crew.crewId}`, null, mem.token);
  assert.equal(g.json.crew.cover.url, up.json.cover.url);
  const img = await fetch(`${t.base}${up.json.cover.url.replace(/^\/api/, '')}`, { headers: { Authorization: `Bearer ${mem.token}` } });
  assert.equal(img.status, 200);
  assert.equal((await t.api('GET', `/communities/${crew.crewId}`, null, (await rider('Cover Looker')).token)).json.community.coverUrl, up.json.cover.url);

  const crop = await t.api('PUT', `/crews/${crew.crewId}/cover/crop`, { zoom: 1.5, x: 0.5, y: 0.25 }, admin.token);
  assert.deepEqual(crop.json.cover.crop, { zoom: 1.5, x: 0.5, y: 0.25 });
  assert.equal(crop.json.cover.url, up.json.cover.url, 'reframing keeps the picture');
  for (const bad of [{ zoom: 9 }, { x: 1.5 }, { y: -0.1 }, { zoom: 'big' }]) {
    const r = await t.api('PUT', `/crews/${crew.crewId}/cover/crop`, bad, admin.token);
    assert.deepEqual([r.status, r.json.code], [400, 'BAD_CROP'], JSON.stringify(bad));
  }
  assert.equal((await upload(crew.crewId, admin.token, '?zoom=20')).json.code, 'BAD_CROP');
  assert.equal((await upload(crew.crewId, mem.token)).status, 403);
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/cover/crop`, { zoom: 1 }, mem.token)).status, 403);
  assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/cover`, null, mem.token)).status, 403);

  const second = await upload(crew.crewId, admin.token);
  assert.notEqual(second.json.cover.url, up.json.cover.url);
  assert.equal((await t.soda.query('avatars', { userId: crew.crewId, kind: 'crew_cover' }, { limit: 10 })).length, 1, 'the old cover is removed');
  await withFlagOff('redesignV362', async () => {
    assert.equal((await upload(crew.crewId, admin.token)).status, 404);
    assert.equal((await t.api('PUT', `/crews/${crew.crewId}/cover/crop`, { zoom: 1 }, admin.token)).status, 404);
    assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/cover`, null, admin.token)).status, 404);
  });
  assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/cover`, null, admin.token)).json.cover, null);
  assert.equal((await t.soda.query('avatars', { userId: crew.crewId, kind: 'crew_cover' }, { limit: 10 })).length, 0);
});

test('house rules: up to 10 x 140, public text rules, ordered; accept to join; accept later; off = 404', async () => {
  const { admin, co, mem, crew } = await club('Rule Book');
  const rules = ['Full gear on every ride: helmet, jacket, gloves.', 'No overtaking the lead rider.', 'Keep CoRoute on during club rides.'];
  const set = await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: rules, requireRulesAccept: true }, co.token);
  assert.equal(set.status, 200, JSON.stringify(set.json));
  assert.deepEqual(set.json.crew.houseRules.rules, rules, 'order kept');
  assert.equal(set.json.crew.houseRules.requireAccept, true);
  const firstAt = set.json.crew.houseRules.updatedAt;
  assert.ok(firstAt > 0);

  const phone = await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['Ride safe', 'Call me on 98765 43210 for details'] }, admin.token);
  assert.deepEqual([phone.status, phone.json.code, phone.json.reason, phone.json.index], [400, 'BAD_RULE', 'NUMBER', 1]);
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['Join us at www.example.com'] }, admin.token)).json.reason, 'LINK');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['x'.repeat(141)] }, admin.token)).json.reason, 'TOO_LONG');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['   '] }, admin.token)).json.reason, 'EMPTY');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: Array.from({ length: 11 }, (_, i) => `Rule ${i}`) }, admin.token)).json.code, 'TOO_MANY_RULES');
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['Mine now'] }, mem.token)).status, 403);
  assert.deepEqual((await CR.getCrew(t.soda, crew.crewId)).houseRules.rules, rules, 'refused edits change nothing');

  // A rider deciding to join sees the rules, and must accept them.
  const newbie = await rider('Rule Newbie');
  const view = await t.api('GET', `/communities/${crew.crewId}`, null, newbie.token);
  assert.deepEqual(view.json.community.houseRules.rules, rules);
  const no = await t.api('POST', `/communities/${crew.crewId}/join`, null, newbie.token);
  assert.deepEqual([no.status, no.json.code], [409, 'RULES_NOT_ACCEPTED']);
  assert.deepEqual(no.json.houseRules.rules, rules);
  const yes = await t.api('POST', `/communities/${crew.crewId}/join`, { acceptRules: true }, newbie.token);
  assert.equal(yes.json.status, 'MEMBER');
  const nv = await t.api('GET', `/crews/${crew.crewId}`, null, newbie.token);
  assert.equal(nv.json.crew.rulesAccepted, true);
  assert.ok(nv.json.crew.rulesAcceptedAt >= firstAt);

  // A member who joined before accepts later; the admins see when.
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.crew.rulesAccepted, false);
  const acc = await t.api('POST', `/crews/${crew.crewId}/rules/accept`, null, mem.token);
  assert.equal(acc.status, 200, JSON.stringify(acc.json));
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.crew.rulesAccepted, true);
  const adminView = await t.api('GET', `/crews/${crew.crewId}`, null, admin.token);
  assert.ok(adminView.json.members.find((x) => x.username === mem.user.username).rulesAcceptedAt > 0);
  const memView = await t.api('GET', `/crews/${crew.crewId}`, null, mem.token);
  assert.equal(memView.json.members[0].rulesAcceptedAt, undefined, 'members do not see each other\'s acceptance');

  // Changing the text asks again; changing only requireAccept does not.
  await new Promise((r) => setTimeout(r, 5));
  await t.api('PATCH', `/crews/${crew.crewId}`, { requireRulesAccept: true }, admin.token);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.crew.rulesAccepted, true);
  await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: [...rules, 'Be kind in chat.'] }, admin.token);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.crew.rulesAccepted, false);

  await withFlagOff('redesignV362', async () => {
    assert.equal((await t.api('POST', `/crews/${crew.crewId}/rules/accept`, null, mem.token)).status, 404);
    const walk = await rider('Rules Off Walker');
    assert.equal((await t.api('POST', `/communities/${crew.crewId}/join`, null, walk.token)).json.status, 'MEMBER', 'off: rules not enforced');
  });
});

test('pinned club chat message: admin and co-admins pin and unpin, one at a time; members refused; off = 404', async () => {
  const { admin, co, mem, crew } = await club('Pin Pack');
  const chatId = CH.crewChatIdOf(crew.crewId);
  const m1 = (await t.api('POST', `/chats/${chatId}/messages`, { text: 'Sunrise ride to Ananthagiri, Sat 5:30 am' }, admin.token)).json.message;
  const m2 = (await t.api('POST', `/chats/${chatId}/messages`, { text: 'Bring rain gear' }, mem.token)).json.message;
  assert.ok(m1 && m2);
  const p1 = await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: m1.messageId }, co.token);
  assert.equal(p1.status, 200, JSON.stringify(p1.json));
  assert.equal(p1.json.pinned.messageId, m1.messageId);
  assert.equal(p1.json.pinned.pinnedBy, co.user.username);
  assert.equal(JSON.stringify(p1.json).includes(admin.user.userId), false, 'no userId');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.pinned.text, m1.text);
  assert.equal((await t.api('GET', `/chats/${chatId}/messages`, null, mem.token)).json.chat.pinned.messageId, m1.messageId);

  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: m2.messageId }, mem.token)).status, 403);
  assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/chat/pin`, null, mem.token)).status, 403);
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: 'cm_0000000000000000' }, admin.token)).status, 404);
  // one at a time: a new pin replaces the old one
  await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: m2.messageId }, admin.token);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.pinned.messageId, m2.messageId);
  // deleting the pinned message clears the pin
  assert.equal((await t.api('DELETE', `/chats/${chatId}/messages/${m2.messageId}`, null, mem.token)).status, 200);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.pinned, null);
  await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: m1.messageId }, admin.token);
  assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/chat/pin`, null, admin.token)).json.pinned, null);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, mem.token)).json.pinned, null);

  // a message from another club cannot be pinned here
  const other = await club('Pin Other');
  const foreign = (await t.api('POST', `/chats/${CH.crewChatIdOf(other.crew.crewId)}/messages`, { text: 'not yours' }, other.admin.token)).json.message;
  assert.equal((await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: foreign.messageId }, admin.token)).status, 404);

  await withFlagOff('redesignV362', async () => {
    assert.equal((await t.api('PUT', `/crews/${crew.crewId}/chat/pin`, { messageId: m1.messageId }, admin.token)).status, 404);
    assert.equal((await t.api('DELETE', `/crews/${crew.crewId}/chat/pin`, null, admin.token)).status, 404);
    assert.equal((await t.api('GET', `/chats/${chatId}/messages`, null, mem.token)).json.chat.pinned, undefined);
  });
});

test('discover: city and sort; counts only for public clubs and mine; bad sort 400; off = ignored', async () => {
  const tag = `Zq${Date.now() % 100000}`;
  const viewer = await rider('Finder');
  const a = await club(`${tag} Alpha`);
  const b = await club(`${tag} Bravo`);
  const c = await club(`${tag} Charlie`, 'private');
  await t.api('PATCH', `/crews/${a.crew.crewId}`, { city: 'Hyderabad' }, a.admin.token);
  await t.api('PATCH', `/crews/${b.crew.crewId}`, { city: 'Bengaluru' }, b.admin.token);
  await t.api('PATCH', `/crews/${c.crew.crewId}`, { city: 'Hyderabad' }, c.admin.token);
  assert.equal((await t.api('PATCH', `/crews/${a.crew.crewId}`, { city: 'Call 9876543210' }, a.admin.token)).json.code, 'BAD_CITY');
  // friends of the viewer: one in Bravo, two in private Charlie
  await befriend(viewer, b.mem);
  await befriend(viewer, c.mem);
  await befriend(viewer, c.co);

  const hyd = await t.api('GET', `/communities/discover?q=${tag}&city=hyderabad`, null, viewer.token);
  assert.equal(hyd.status, 200);
  assert.deepEqual(hyd.json.communities.map((x) => x.crewId).sort(), [a.crew.crewId, c.crew.crewId].sort());
  assert.equal(hyd.json.communities.find((x) => x.crewId === a.crew.crewId).city, 'Hyderabad');

  const fr = await t.api('GET', `/communities/discover?q=${tag}&sort=friends`, null, viewer.token);
  assert.equal(fr.json.sort, 'friends');
  assert.equal(fr.json.communities[0].crewId, b.crew.crewId, 'private friends are not counted, so Bravo leads');
  assert.equal(fr.json.communities[0].friendsHere, 1);
  const priv = fr.json.communities.find((x) => x.crewId === c.crew.crewId);
  assert.equal(priv.friendsHere, undefined, 'no friend count for a private club I am not in');
  assert.equal(priv.ridesLast30Days, undefined, 'no activity for a private club I am not in');
  for (const s of ['active', 'new', 'members']) assert.equal((await t.api('GET', `/communities/discover?q=${tag}&sort=${s}`, null, viewer.token)).status, 200, s);
  assert.equal((await t.api('GET', `/communities/discover?q=${tag}&sort=closest`, null, viewer.token)).json.code, 'BAD_SORT');

  await withFlagOff('redesignV362', async () => {
    const off = await t.api('GET', `/communities/discover?q=${tag}&city=hyderabad&sort=nonsense`, null, viewer.token);
    assert.equal(off.status, 200);
    assert.equal(off.json.communities.length, 3, 'off: city and sort ignored');
    assert.equal(off.json.communities[0].friendsHere, undefined);
  });
});

test('join requests: "meets N of M" for the admins (counts only); members refused; off = not sent', async () => {
  const { admin, mem, crew } = await club('Gate Count', 'private');
  await t.api('PUT', `/crews/${crew.crewId}/join-rules`, { minKm: 400, minRides: 3, minLevel: 2 }, admin.token);
  await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['Full gear'], requireRulesAccept: true }, admin.token);
  const asker = await rider('Gate Asker');
  const asked = await t.api('POST', `/communities/${crew.crewId}/join`, { acceptRules: true }, asker.token);
  assert.equal(asked.json.status, 'REQUESTED');
  const list = await t.api('GET', `/crews/${crew.crewId}/requests`, null, admin.token);
  const row = list.json.requests.find((x) => x.username === asker.user.username);
  assert.deepEqual(row.eligibility, { meets: 0, of: 3, qualifies: false });
  assert.equal(row.rulesAccepted, true);
  assert.ok(!/"have"|"need"|roadPoints|"level"/.test(JSON.stringify(list.json)), 'never the rider\'s numbers');
  assert.equal((await t.api('GET', `/crews/${crew.crewId}/requests`, null, mem.token)).status, 403);
  // approving carries the acceptance over
  await t.api('POST', `/crews/${crew.crewId}/requests/${asker.user.username}/approve`, null, admin.token);
  assert.equal((await t.api('GET', `/crews/${crew.crewId}`, null, asker.token)).json.crew.rulesAccepted, true);

  const late = await rider('Gate Late');
  await t.api('POST', `/communities/${crew.crewId}/join`, { acceptRules: true }, late.token);
  await withFlagOff('clubJoinRules', async () => {
    const off = await t.api('GET', `/crews/${crew.crewId}/requests`, null, admin.token);
    assert.equal(off.json.requests.find((x) => x.username === late.user.username).eligibility, undefined);
  });
});

test('club Road points total leaves out members who hide their points; values table = POINTS; off = 404', async () => {
  const { admin, co, mem, crew } = await club('Points Pack');
  for (const [r, n] of [[admin, 1], [co, 2], [mem, 3]]) {
    for (let i = 0; i < n; i++) await t.gw.convoys.roadCred.award(r.user.userId, 'review', { ref: `pp_${crew.crewId}_${r.user.userId}_${i}` });
  }
  const all = await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, mem.token);
  assert.equal(all.status, 200, JSON.stringify(all.json));
  assert.deepEqual(all.json.roadPoints, { total: 60, month: 60, countedMembers: 3, hiddenMembers: 0 });
  assert.ok(all.json.level && all.json.level.n >= 1, 'club level still there');

  // mem shows points to friends only: left out for everyone (no subtraction trick).
  assert.equal((await t.api('PUT', '/me/road-cred/privacy', { roadPoints: 'friends' }, mem.token)).status, 200);
  const hid = await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, admin.token);
  assert.deepEqual(hid.json.roadPoints, { total: 30, month: 30, countedMembers: 2, hiddenMembers: 1 });
  assert.deepEqual((await t.api('GET', `/crews/${crew.crewId}/road-cred`, null, mem.token)).json.roadPoints.total, 30, 'the same for the rider who hides');

  const v = await t.api('GET', '/road-cred/values', null, mem.token);
  assert.equal(v.status, 200);
  const byReason = Object.fromEntries(v.json.values.map((x) => [x.reason, x]));
  assert.deepEqual(Object.keys(byReason).sort(), Object.keys(RC.POINTS).sort());
  for (const [k, pts] of Object.entries(RC.POINTS)) {
    if (byReason[k].variable) assert.equal(byReason[k].points, null, k);
    else assert.equal(byReason[k].points, pts, k);
  }
  assert.equal(byReason.review_helpful.perDayMax, 10);
  assert.equal(v.json.dailyCap.points, 300);
  assert.equal(v.json.riderLevels.length, 6);
  assert.deepEqual(v.json.riderLevels[3].needs, { km: 5000, rides: 50, groupRides: 20, ledOrSwept: 5 });
  await withFlagOff('roadCred', async () => {
    assert.equal((await t.api('GET', '/road-cred/values', null, mem.token)).status, 404);
  });
});

test('stay review answers: fixed values, stays only, stored and returned; off = ignored', async () => {
  const w = await rider('Stay Writer');
  let n = 0;
  const post = (body) => { n++; return t.api('POST', '/places/reviews', { placeId: `osm:node:77${n}${Date.now() % 10000}`, placeName: 'Krishna homestay', category: 'stay', lat: 16.07 + n * 0.01, lng: 78.86, rating: 5, ...body }, w.token); };
  const stay = { roomForRiders: 'plenty', bikesSlept: 'inside_covered', stayAgain: 'yes' };
  const ok = await post({ stay });
  assert.equal(ok.status, 201, JSON.stringify(ok.json));
  assert.deepEqual(ok.json.review.stay, stay);
  const raw = (await t.soda.findOne('place_reviews', { reviewId: ok.json.review.reviewId })).value;
  assert.deepEqual(raw.stay, stay);
  const reader = await rider('Stay Reader');
  const list = await t.api('GET', `/places/reviews?placeId=${encodeURIComponent(raw.placeId)}`, null, reader.token);
  assert.deepEqual(list.json.reviews[0].stay, stay);
  // an edit without `stay` keeps it; null removes it
  const again = await t.api('POST', '/places/reviews', { placeId: raw.placeId, placeName: 'Krishna homestay', category: 'stay', lat: raw.lat, lng: raw.lng, rating: 4 }, w.token);
  assert.deepEqual(again.json.review.stay, stay);

  for (const bad of [{ roomForRiders: 'huge' }, { bikesSlept: 'roof' }, { stayAgain: 'never' }, { wifi: 'yes' }, 'plenty']) {
    const r = await post({ stay: bad });
    assert.deepEqual([r.status, r.json.code], [400, 'BAD_STAY'], JSON.stringify(bad));
  }
  const food = await post({ category: 'food', stay });
  assert.deepEqual([food.status, food.json.code], [400, 'BAD_STAY']);

  await withFlagOff('reviewsV2', async () => {
    const off = await post({ stay: { roomForRiders: 'nonsense' } });
    assert.equal(off.status, 201, 'off: stay ignored, as before');
    assert.equal(off.json.review.stay, undefined);
    const offRaw = (await t.soda.findOne('place_reviews', { reviewId: off.json.review.reviewId })).value;
    assert.equal(offRaw.stay, undefined);
    const hidden = await t.api('GET', `/places/reviews?placeId=${encodeURIComponent(raw.placeId)}`, null, reader.token);
    assert.equal(hidden.json.reviews[0].stay, undefined, 'off: not returned');
  });
});
