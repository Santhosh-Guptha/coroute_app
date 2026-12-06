'use strict';
/**
 * v3.60 chat (docs/features_355/communities_chat_v360.md, section Chat). Text only: no photos, videos, voice
 * notes or files, ever. Every message is deleted 90 days after it was sent.
 *
 *   - Friend chat (kind 'dm'): two riders who are friends and have not blocked each other. Ending the friendship
 *     or a block closes the chat for new messages (history stays until it expires or the account is deleted).
 *   - Community chat (kind 'crew'): the members of a community of up to `chatMembersMax` members (the community
 *     admin's plan limit, default 50). A bigger community has no chat (members still have polls and rides).
 *   - v3.64 trip chat (kind 'trip', chatId `tc_` + the planned trip's id): one thread per planned trip
 *     (src/trip_plans.js), before, during and after the ride. Host, co-hosts and riders who are going or maybe
 *     write; invited riders read only (they answer first); riders who declined or left lose access. Cancelled /
 *     not-started / ended trips stay readable (read only) until the messages expire. Messages pass the text filter
 *     (no links, e-mails, @handles or bad words; numbers are fine for meeting times). Blocks either way: neither rider
 *     sees the other's messages nor gets them pushed. Host and co-hosts may delete any message; anyone may report a
 *     message (chat_reports). Push TRIP_CHAT (category messages, 10-minute digest per trip, skipped for a muted trip,
 *     never while the receiver is riding). The host's "Message riders" announcement also lands in the thread.
 *
 * Collections (created on first use):
 *   chats          { chatId, kind, members:[a,b] + a, b (dm, sorted; a/b are the indexed lookups), crewId (crew), createdAt, lastAt, lastPreview, lastBy }
 *   chat_messages  { messageId, chatId, senderId, text, clientId, at, expiresAt }
 *   chat_reads     { readKey "<chatId>|<userId>", chatId, userId, lastReadAt }
 *
 * Realtime: CHAT_MESSAGE over the socket to the other members, and a push, EXCEPT while the receiver is on a ride
 * (an active trip): a rider is never distracted by chat while riding. Ride alerts are separate: they are never
 * counted as messages (the app keeps two badges, Alerts and Messages).
 *
 * registerChatRoutes({ r, repo, hub, wrap, flagsOf }) once on the authenticated router.
 * Switches: `friendChat`, `communityChat` (feature_flags.js) and the same ids per plan (plans.js).
 */
const crypto = require('crypto');
const rateLimit = require('express-rate-limit');
const F = require('./friends');
const U = require('./usernames');
const A = require('./avatars');
const CR = require('./crews');
const PL = require('./plans');
const { firstNameOf } = require('./social_routes');
const { stampEvent } = require('./push');

const DAY = 86400000;
const C = Object.freeze({ chats: 'chats', messages: 'chat_messages', reads: 'chat_reads', reports: 'chat_reports' });
const LIMITS = Object.freeze({ TEXT_MAX: 1000, KEEP_MS: 90 * DAY, PAGE: 50, LIST_MAX: 200, PREVIEW: 80 });
const CHAT_RE = /^(dm_[a-f0-9]{24}|cc_[a-f0-9]{16}|tc_[a-z0-9]{8})$/;
const REPORT_REASONS = Object.freeze(['SPAM', 'ABUSE', 'UNSAFE', 'OTHER']);
const MSG_RE = /^cm_[a-f0-9]{16}$/;
const RIDING = ['PLANNING', 'STARTED', 'PAUSED', 'ACTIVE'];

class ChatError extends Error {
  constructor(message, code, status = 400) { super(message); this.code = code; this.status = status; }
}

let migrated = new WeakSet();
async function ensureChatStore(soda) {
  if (migrated.has(soda)) return;
  for (const c of Object.values(C)) await soda.ensureCollection(c);
  const idx = (coll, name, fields, unique = false) => soda.ensureIndex(coll, { name, unique, fields: fields.map((path) => ({ path })) });
  await idx(C.chats, 'chats_id_ux', ['chatId'], true);
  await idx(C.chats, 'chats_a_ix', ['a']);
  await idx(C.chats, 'chats_b_ix', ['b']);
  await idx(C.chats, 'chats_crew_ix', ['crewId']);
  await idx(C.messages, 'chat_msgs_id_ux', ['messageId'], true);
  await idx(C.messages, 'chat_msgs_chat_ix', ['chatId', 'at']);
  await idx(C.messages, 'chat_msgs_sender_ix', ['senderId']);
  await idx(C.messages, 'chat_msgs_exp_ix', ['expiresAt']);
  await idx(C.reads, 'chat_reads_ux', ['readKey'], true);
  await idx(C.reads, 'chat_reads_user_ix', ['userId']);
  await idx(C.reports, 'chat_reports_ux', ['reportKey'], true);
  await idx(C.reports, 'chat_reports_at_ix', ['at']);
  migrated.add(soda);
}

const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const dmIdOf = (a, b) => `dm_${crypto.createHash('sha256').update([a, b].sort().join('|')).digest('hex').slice(0, 24)}`;
const crewChatIdOf = (crewId) => `cc_${String(crewId).slice(3)}`;
const crewIdOfChat = (chatId) => `cr_${chatId.slice(3)}`;
// v3.64 trip chat: TRP-ABCD2345 <-> tc_abcd2345 (trip ids use A-Z and 2-9 only).
const tripChatIdOf = (tripId) => `tc_${String(tripId).slice(4).toLowerCase()}`;
const tripIdOfChat = (chatId) => `TRP-${chatId.slice(3).toUpperCase()}`;

/**
 * Trip chat text: the chat cleaner plus the public text filter (no links, e-mails, @handles or bad words). Numbers
 * are allowed (meeting times, kilometres): only the public filter's phone-number rule is skipped here.
 */
function cleanTripMessage(raw) {
  const v = cleanMessage(raw);
  const { cleanText } = require('./public_ride');
  const c = cleanText(v.replace(/\n/g, ' '), LIMITS.TEXT_MAX + 50);
  if (!c.ok && c.reason === 'LINK') throw new ChatError('Links, e-mails and @handles are not allowed in trip chat.', 'LINK', 422);
  if (!c.ok && c.reason === 'LANGUAGE') throw new ChatError('Please keep the trip chat friendly.', 'LANGUAGE', 422);
  return v;
}

/** Text: control / bidi characters out, whitespace kept tidy, 1..1000 characters. */
function cleanMessage(raw) {
  if (typeof raw !== 'string') throw new ChatError('Write a message.', 'EMPTY');
  const v = raw.normalize('NFC')
    .replace(/[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]/g, '')
    .replace(/[ \t]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
  if (!v) throw new ChatError('Write a message.', 'EMPTY');
  if ([...v].length > LIMITS.TEXT_MAX) throw new ChatError(`A message has up to ${LIMITS.TEXT_MAX} characters.`, 'TOO_LONG', 422);
  return v;
}
const previewOf = (text) => { const one = text.replace(/\s+/g, ' '); return [...one].length > LIMITS.PREVIEW ? `${[...one].slice(0, LIMITS.PREVIEW - 1).join('')}…` : one; };

async function getChat(soda, chatId) {
  if (!CHAT_RE.test(String(chatId || ''))) return null;
  await ensureChatStore(soda);
  return withKey(await soda.findOne(C.chats, { chatId }));
}

async function ensureDm(soda, a, b, now = Date.now()) {
  await ensureChatStore(soda);
  const chatId = dmIdOf(a, b);
  const found = await getChat(soda, chatId);
  if (found) return found;
  const [x, y] = [a, b].sort();
  const doc = { chatId, kind: 'dm', members: [x, y], a: x, b: y, createdAt: now, lastAt: 0, lastPreview: '', lastBy: null };
  try { doc.key = await soda.insert(C.chats, doc); } catch { return getChat(soda, chatId); }
  return doc;
}

async function ensureCrewChat(soda, crewId, now = Date.now()) {
  await ensureChatStore(soda);
  const chatId = crewChatIdOf(crewId);
  const found = await getChat(soda, chatId);
  if (found) return found;
  const doc = { chatId, kind: 'crew', crewId, createdAt: now, lastAt: 0, lastPreview: '', lastBy: null };
  try { doc.key = await soda.insert(C.chats, doc); } catch { return getChat(soda, chatId); }
  return doc;
}

async function ensureTripChat(soda, tripId, now = Date.now()) {
  await ensureChatStore(soda);
  const chatId = tripChatIdOf(tripId);
  const found = await getChat(soda, chatId);
  if (found) return found;
  const doc = { chatId, kind: 'trip', tripId, createdAt: now, lastAt: 0, lastPreview: '', lastBy: null };
  try { doc.key = await soda.insert(C.chats, doc); } catch { return getChat(soda, chatId); }
  return doc;
}

/** Inserts one message (the trip announcement path; the route path is below). Returns the stored message. */
async function insertMessage(soda, chatId, senderId, text, { announcement = false, now = Date.now(), clientId = null } = {}) {
  await ensureChatStore(soda);
  const msg = { messageId: `cm_${crypto.randomBytes(8).toString('hex')}`, chatId, senderId, text, clientId, at: now, expiresAt: now + LIMITS.KEEP_MS, ...(announcement ? { announcement: true } : {}) };
  await soda.insert(C.messages, msg);
  const chat = await getChat(soda, chatId);
  if (chat) { const { key, ...v } = chat; await soda.replace(C.chats, key, { ...v, lastAt: now, lastPreview: previewOf(text), lastBy: senderId }); }
  await markRead(soda, chatId, senderId, now);
  return msg;
}

/** v3.64: the host's "Message riders" announcement, posted into the trip's chat thread. Never throws. */
async function postTripAnnouncement(soda, tripId, senderId, text, now = Date.now()) {
  try {
    await ensureTripChat(soda, tripId, now);
    return await insertMessage(soda, tripChatIdOf(tripId), senderId, text, { announcement: true, now });
  } catch { return null; }
}

/** Deletes messages older than 90 days (all chats). Returns how many. */
async function sweepExpired(soda, now = Date.now()) {
  await ensureChatStore(soda);
  let n = 0;
  for (;;) {
    const rows = await soda.query(C.messages, { expiresAt: { $lt: now } }, { limit: 500 });
    if (!rows.length) break;
    for (const r of rows) { await soda.remove(C.messages, r.key); n++; }
    if (rows.length < 500) break;
  }
  return n;
}

async function messagesOf(soda, chatId, { before = 0, limit = LIMITS.PAGE, now = Date.now() } = {}) {
  await ensureChatStore(soda);
  const filter = { chatId, expiresAt: { $gte: now } };
  if (before > 0) filter.at = { $lt: before };
  const rows = await soda.query(C.messages, filter, { limit: Math.max(1, Math.min(LIMITS.PAGE, limit)), orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }] });
  return rows.map(withKey).reverse();
}

async function readOf(soda, chatId, userId) {
  return withKey(await soda.findOne(C.reads, { readKey: `${chatId}|${userId}` }));
}
async function markRead(soda, chatId, userId, at = Date.now()) {
  await ensureChatStore(soda);
  const prev = await readOf(soda, chatId, userId);
  const doc = { readKey: `${chatId}|${userId}`, chatId, userId, lastReadAt: Math.max(at, prev ? prev.lastReadAt : 0) };
  if (prev) await soda.replace(C.reads, prev.key, doc); else await soda.insert(C.reads, doc);
  return doc;
}
async function unreadIn(soda, chatId, userId, now = Date.now()) {
  const r = await readOf(soda, chatId, userId);
  const since = r ? r.lastReadAt : 0;
  const rows = await soda.query(C.messages, { chatId, at: { $gt: since }, expiresAt: { $gte: now } }, { limit: 100 });
  return rows.filter((x) => x.value.senderId !== userId).length;
}

/** My friend chats (a and b are queried separately: SODA filters on scalars). */
async function dmsOf(soda, userId, limit = LIMITS.LIST_MAX) {
  await ensureChatStore(soda);
  const rows = [...await soda.query(C.chats, { a: userId }, { limit }), ...await soda.query(C.chats, { b: userId }, { limit })];
  const seen = new Set();
  return rows.map(withKey).filter((c) => c.kind === 'dm' && !seen.has(c.chatId) && seen.add(c.chatId));
}

/** Account erase: my messages, my friend chats and read marks. */
async function forgetChatUser(soda, userId) {
  await ensureChatStore(soda);
  await soda.removeWhere(C.messages, { senderId: userId });
  await soda.removeWhere(C.reads, { userId });
  for (const c of await dmsOf(soda, userId, 5000)) {
    await soda.removeWhere(C.messages, { chatId: c.chatId });
    await soda.removeWhere(C.reads, { chatId: c.chatId });
    await soda.remove(C.chats, c.key);
  }
}

// ------------------------------------------------------------------ v3.62 pinned club chat message (redesignV362)
/**
 * One pinned message per community chat, stored on the chat doc as `pinned: { messageId, by, at }`. A pin whose
 * message was deleted or has expired (90 days) reads as null and is cleared on the way.
 */
async function pinMessage(soda, crewId, messageId, byId, now = Date.now()) {
  if (!MSG_RE.test(String(messageId || ''))) return null;
  const chat = await ensureCrewChat(soda, crewId, now);
  const m = withKey(await soda.findOne(C.messages, { messageId }));
  if (!m || m.chatId !== chat.chatId || m.expiresAt < now) return null;
  const fresh = await getChat(soda, chat.chatId);
  const { key, ...v } = fresh;
  await soda.replace(C.chats, key, { ...v, pinned: { messageId, by: byId, at: now } });
  return { message: m, pinned: { messageId, by: byId, at: now } };
}

async function unpinMessage(soda, crewId) {
  const chat = await getChat(soda, crewChatIdOf(crewId));
  if (!chat || !chat.pinned) return false;
  const { key, pinned, ...v } = chat; // eslint-disable-line no-unused-vars
  await soda.replace(C.chats, key, v);
  return true;
}

/** { message, pinned } of a community chat, or null (none, deleted or expired: a stale pin is cleared). */
async function pinnedOf(soda, crewId, now = Date.now()) {
  const chat = await getChat(soda, crewChatIdOf(crewId));
  if (!chat || !chat.pinned) return null;
  const m = withKey(await soda.findOne(C.messages, { messageId: chat.pinned.messageId }));
  if (!m || m.chatId !== chat.chatId || m.expiresAt < now) { await unpinMessage(soda, crewId).catch(() => {}); return null; }
  return { message: m, pinned: chat.pinned };
}

async function deleteCrewChat(soda, crewId) {
  await ensureChatStore(soda);
  const chatId = crewChatIdOf(crewId);
  await soda.removeWhere(C.messages, { chatId });
  await soda.removeWhere(C.reads, { chatId });
  await soda.removeWhere(C.chats, { chatId });
}

function registerChatRoutes({ r, repo, hub = null, wrap, flagsOf = () => null, tripPlansOf = () => null, requireAdmin = null }) {
  const soda = repo.soda;
  const plans = PL.forRepo(repo);
  const perUser = (req) => req.user?.userId || req.ip;
  const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
  const readLimiter = limiter(60 * 1000, 240, 'Too many requests. Wait a minute.');
  const sendLimiter = limiter(60 * 1000, 30, 'You are sending messages too fast. Wait a moment.');
  const isOn = (id) => { const fl = flagsOf(); return !fl || fl.isOn(id); };
  const noStore = (res) => res.set('Cache-Control', 'no-store');
  const fail = (res, e) => {
    if (e instanceof ChatError || e instanceof CR.CrewError) return res.status(e.status).json({ error: e.message, code: e.code });
    throw e;
  };

  // Account erase and community deletion clean up the chat.
  if (!repo.__chatCascade) {
    repo.__chatCascade = true;
    const cascade = repo.deleteUserCascade.bind(repo);
    repo.deleteUserCascade = async (user, opts) => {
      const out = await cascade(user, opts);
      if (user && user.userId) await forgetChatUser(soda, user.userId).catch(() => {});
      return out;
    };
  }
  // 90-day retention: hourly sweep (reads also never return expired messages).
  if (!soda.__chatSweep) {
    soda.__chatSweep = setInterval(() => { sweepExpired(soda).catch(() => {}); }, 3600000);
    soda.__chatSweep.unref?.();
  }

  const usersByIds = async (ids) => {
    const map = new Map();
    const list = [...new Set(ids.filter(Boolean))];
    for (let i = 0; i < list.length; i += 100) {
      const rows = await soda.query('users', { userId: { $in: list.slice(i, i + 100) } }, { limit: 100 });
      for (const row of rows) {
        const u = { ...row.value, key: row.key };
        map.set(u.userId, u.username ? u : await U.ensureUsername(repo, u).catch(() => u));
      }
    }
    return map;
  };
  const avatarOf = (u) => (isOn('profilePhotos') ? A.avatarUrlOf(u && u.avatarId) : null);
  const cardOf = (u) => ({ username: (u && u.username) || '', displayName: firstNameOf(u && u.name), avatarUrl: avatarOf(u) });

  /** The chat size limit of a community: its admin's plan (default 50). */
  const crewChatAllowed = async (crew) => {
    if (!isOn('communityChat')) return { ok: false, reason: 'OFF' };
    const eff = await plans.effectiveFor(crew.adminId);
    if (!eff.features.communityChat) return { ok: false, reason: 'PLAN' };
    if ((crew.memberCount || 0) > eff.limits.chatMembersMax) return { ok: false, reason: 'TOO_BIG', max: eff.limits.chatMembersMax };
    return { ok: true, max: eff.limits.chatMembersMax };
  };

  /**
   * Access to a chat for `uid`: { chat, kind, others:[userIds], crew?, canSend, closedReason? } or null (= 404).
   */
  const access = async (chatId, uid) => {
    if (!CHAT_RE.test(String(chatId || ''))) return null;
    if (chatId.startsWith('dm_')) {
      const chat = await getChat(soda, chatId);
      if (!chat || !chat.members.includes(uid)) return null;
      const other = chat.members.find((m) => m !== uid) || uid;
      let closedReason = null;
      if (!isOn('friendChat')) closedReason = 'OFF';
      else if (!(await F.areFriends(soda, uid, other))) closedReason = 'NOT_FRIENDS';
      else if (await F.blockedEither(soda, uid, other)) closedReason = 'BLOCKED';
      return { chat, kind: 'dm', others: [other], canSend: !closedReason, closedReason };
    }
    if (chatId.startsWith('tc_')) return tripAccess(chatId, uid);
    const crewId = crewIdOfChat(chatId);
    const crew = await CR.getCrew(soda, crewId);
    if (!crew || !(await CR.memberOf(soda, crewId, uid))) return null;
    const allowed = await crewChatAllowed(crew);
    const chat = await ensureCrewChat(soda, crewId);
    const members = (await CR.membersOf(soda, crewId)).map((m) => m.userId);
    return { chat, kind: 'crew', crew, others: members.filter((m) => m !== uid), canSend: allowed.ok, closedReason: allowed.ok ? null : allowed.reason, max: allowed.max };
  };

  /**
   * v3.64 trip chat access. Writers: host, co-hosts, going and maybe riders of a trip that is planned or live.
   * Readers only: invited riders (NOT_GOING), and everyone once the trip is over (TRIP_OVER). Declined / left / not a
   * member: null (404). `others` = the writers except `uid` (who get the message by socket and push).
   */
  const tripAccess = async (chatId, uid) => {
    const svc = tripPlansOf();
    if (!svc) return null;
    const tripId = tripIdOfChat(chatId);
    const plan = await svc.plan(tripId).catch(() => null);
    if (!plan) return null;
    const members = await svc.members(tripId);
    const mine = members.find((m) => m.userId === uid) || null;
    const manager = svc.isManager(plan, uid);
    if (!manager && (!mine || mine.rsvp === 'declined')) return null;
    const writerOf = (m) => svc.isManager(plan, m.userId) || m.rsvp === 'going' || m.rsvp === 'maybe';
    const open = ['PLANNED', 'LIVE'].includes(plan.status);
    let closedReason = null;
    if (!open) closedReason = 'TRIP_OVER';
    else if (!manager && !writerOf(mine)) closedReason = 'NOT_GOING';
    const chat = await ensureTripChat(soda, tripId);
    const others = members.filter((m) => m.userId !== uid && m.rsvp !== 'declined' && writerOf(m)).map((m) => m.userId);
    return { chat, kind: 'trip', plan, member: mine, manager, others, canSend: !closedReason, closedReason, members };
  };

  /** Senders whose messages `uid` must not see (a block either way). */
  const hiddenSenders = async (uid, senderIds) => {
    const out = new Set();
    for (const s of [...new Set(senderIds)]) if (s !== uid && await F.blockedEither(soda, uid, s).catch(() => false)) out.add(s);
    return out;
  };

  const messageView = (m, users, uid) => ({
    messageId: m.messageId, chatId: m.chatId, text: m.text, at: m.at, expiresAt: m.expiresAt, clientId: m.clientId || null,
    mine: m.senderId === uid, from: users.get(m.senderId) ? cardOf(users.get(m.senderId)) : { username: '', displayName: 'Former rider', avatarUrl: null },
    ...(m.announcement ? { announcement: true } : {}),
  });

  /** v3.62 the pinned message as members see it (usernames only). */
  const pinView = async (p, uid) => {
    const users = await usersByIds([p.message.senderId, p.pinned.by]);
    return { ...messageView(p.message, users, uid), pinnedAt: p.pinned.at, pinnedBy: users.get(p.pinned.by) ? users.get(p.pinned.by).username || null : null };
  };

  const riding = async (userId) => {
    const t = await repo.getActiveTrip(userId).catch(() => null);
    return !!(t && RIDING.includes(String(t.status || 'ACTIVE').toUpperCase()));
  };

  /**
   * v3.64 trip chat fan-out: socket CHAT_MESSAGE to every writer (blocks either way skipped); push TRIP_CHAT
   * (10-minute digest per trip) to writers who are not riding and have not muted the trip.
   */
  const fanOutTrip = async (a, uid, sender, msg, view) => {
    const push = hub && hub.push;
    const fromName = firstNameOf(sender && sender.name) || 'A rider';
    for (const other of a.others) {
      if (await F.blockedEither(soda, uid, other).catch(() => false)) continue;
      const payload = stampEvent({ type: 'CHAT_MESSAGE', chatId: a.chat.chatId, messageId: msg.messageId, kind: 'trip', tripId: a.plan.tripId,
        username: sender ? sender.username : '', fromName, tripName: a.plan.name, preview: previewOf(msg.text), message: { ...view, mine: false } });
      let delivered = 0;
      try { if (hub) delivered = hub.sendToUser(other, payload) || 0; } catch { /* best effort */ }
      if (!push || delivered) continue;
      const m = (a.members || []).find((x) => x.userId === other);
      if (m && m.prefs && m.prefs.muted) continue;
      if (await riding(other)) continue;
      const opts = {
        type: 'TRIP_CHAT', title: a.plan.name, body: `${fromName}: ${previewOf(msg.text)}`, fromUserId: uid,
        collapseKey: `TRIP_CHAT_${a.plan.tripId}`,
        data: { tripId: a.plan.tripId, chatId: a.chat.chatId, open: 'chat', eventId: `TRIP_CHAT:${msg.messageId}` },
      };
      const tripName = a.plan.name;
      if (typeof push.notifyDigest === 'function') {
        await push.notifyDigest(other, opts, { key: a.plan.tripId, summary: (count) => ({ title: tripName, body: `${count + 1} new messages in the trip chat.` }) });
      } else if (typeof push.notifyUsers === 'function') await push.notifyUsers([other], opts);
    }
  };

  /** Trip chats `uid` can read (planned / live, or over within 7 days), for the chat list and the unread badge. */
  const tripChatsOf = async (uid, now = Date.now()) => {
    const svc = tripPlansOf();
    if (!svc) return [];
    await svc.ensureStore();
    const rows = (await soda.query('trip_plan_members', { userId: uid }, { limit: 300 })).map(withKey);
    const out = [];
    for (const m of rows) {
      if (m.rsvp === 'declined') continue;
      const plan = await svc.plan(m.tripId).catch(() => null);
      if (!plan) continue;
      const over = !['PLANNED', 'LIVE'].includes(plan.status);
      if (over && now - (plan.endedAt || plan.updatedAt || 0) > 7 * DAY) continue;
      out.push({ plan, member: m });
    }
    return out;
  };

  // ---- list ----
  r.get('/chats', readLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const now = Date.now();
    await ensureChatStore(soda);
    const out = [];
    // Friend chats with at least one message.
    const dms = (await dmsOf(soda, uid)).filter((c) => c.lastAt > now - LIMITS.KEEP_MS);
    const users = await usersByIds(dms.flatMap((c) => c.members));
    for (const c of dms) {
      const other = users.get(c.members.find((m) => m !== uid));
      if (!other || other.status === 'BLOCKED') continue;
      // v3.62 (owner, 5 Dec 2026): displayName (short-name rule) is the DM's main label in the app; title stays the
      // username for older builds.
      out.push({ chatId: c.chatId, kind: 'dm', title: other.username || 'Rider', subtitle: firstNameOf(other.name), displayName: firstNameOf(other.name), avatarUrl: avatarOf(other),
        lastAt: c.lastAt, lastPreview: c.lastPreview, lastMine: c.lastBy === uid, unread: await unreadIn(soda, c.chatId, uid, now) });
    }
    // Community chats of my communities that have chat.
    for (const m of await CR.membershipsOf(soda, uid)) {
      const crew = await CR.getCrew(soda, m.crewId);
      if (!crew) continue;
      const allowed = await crewChatAllowed(crew);
      if (!allowed.ok) continue;
      const chat = await getChat(soda, crewChatIdOf(crew.crewId));
      const fresh = chat && chat.lastAt > now - LIMITS.KEEP_MS;
      out.push({ chatId: crewChatIdOf(crew.crewId), kind: 'crew', crewId: crew.crewId, title: crew.name, subtitle: `${crew.memberCount || 0} members`,
        avatarUrl: crew.photoId ? A.avatarUrlOf(crew.photoId) : null, lastAt: fresh ? chat.lastAt : 0, lastPreview: fresh ? chat.lastPreview : '',
        lastMine: fresh && chat.lastBy === uid, unread: fresh ? await unreadIn(soda, chat.chatId, uid, now) : 0 });
    }
    // v3.64 trip chats of my planned trips.
    for (const { plan } of await tripChatsOf(uid, now)) {
      const chat = await getChat(soda, tripChatIdOf(plan.tripId));
      const fresh = chat && chat.lastAt > now - LIMITS.KEEP_MS;
      out.push({ chatId: tripChatIdOf(plan.tripId), kind: 'trip', tripId: plan.tripId, title: plan.name, subtitle: 'Trip chat', avatarUrl: null,
        lastAt: fresh ? chat.lastAt : 0, lastPreview: fresh ? chat.lastPreview : '', lastMine: !!(fresh && chat.lastBy === uid),
        unread: fresh ? await unreadIn(soda, chat.chatId, uid, now) : 0 });
    }
    out.sort((a, b) => b.lastAt - a.lastAt || a.title.localeCompare(b.title));
    noStore(res).json({ ok: true, chats: out, unread: out.reduce((n, c) => n + c.unread, 0), keepDays: 90 });
  }));

  r.get('/chats/unread', readLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const now = Date.now();
    await ensureChatStore(soda);
    let n = 0;
    const dms = (await dmsOf(soda, uid)).filter((c) => c.lastAt > now - LIMITS.KEEP_MS);
    for (const c of dms) n += await unreadIn(soda, c.chatId, uid, now);
    for (const m of await CR.membershipsOf(soda, uid)) {
      const chat = await getChat(soda, crewChatIdOf(m.crewId));
      if (chat && chat.lastAt > now - LIMITS.KEEP_MS) n += await unreadIn(soda, chat.chatId, uid, now);
    }
    for (const { plan } of await tripChatsOf(uid, now)) {
      const chat = await getChat(soda, tripChatIdOf(plan.tripId));
      if (chat && chat.lastAt > now - LIMITS.KEEP_MS) n += await unreadIn(soda, chat.chatId, uid, now);
    }
    noStore(res).json({ ok: true, messages: n });
  }));

  // ---- open a friend chat ----
  r.post('/chats/dm', readLimiter, wrap(async (req, res) => {
    if (!isOn('friendChat')) return res.status(403).json({ error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature: 'friendChat' });
    const uid = req.user.userId;
    const other = await U.findUserByUsername(repo, String(req.body?.username || '')).catch(() => null);
    const notFriend = { error: 'You can chat with your friends.', code: 'NOT_A_FRIEND' };
    if (!other || other.userId === uid || other.status === 'BLOCKED') return res.status(404).json(notFriend);
    if (!(await F.areFriends(soda, uid, other.userId)) || await F.blockedEither(soda, uid, other.userId)) return res.status(404).json(notFriend);
    if (!(await plans.featureFor(uid, 'friendChat'))) return res.status(403).json(PL.PLAN_OFF('Chat with friends'));
    const chat = await ensureDm(soda, uid, other.userId);
    noStore(res).json({ ok: true, chat: { chatId: chat.chatId, kind: 'dm', title: other.username, subtitle: firstNameOf(other.name), displayName: firstNameOf(other.name), avatarUrl: avatarOf(other) } });
  }));

  // ---- messages ----
  r.get('/chats/:chatId/messages', readLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const a = await access(String(req.params.chatId), uid);
    if (!a) return noStore(res).status(404).json({ error: 'Chat not found.', code: 'CHAT_NOT_FOUND' });
    const before = Number(req.query.before) || 0;
    const raw = await messagesOf(soda, a.chat.chatId, { before, limit: Number(req.query.limit) || LIMITS.PAGE });
    const hidden = a.kind === 'trip' ? await hiddenSenders(uid, raw.map((m) => m.senderId)) : new Set();
    const list = raw.filter((m) => !hidden.has(m.senderId));
    const users = await usersByIds(list.map((m) => m.senderId));
    const meta = { chatId: a.chat.chatId, kind: a.kind, canSend: a.canSend, closedReason: a.closedReason, keepDays: 90 };
    if (a.kind === 'trip') {
      Object.assign(meta, { tripId: a.plan.tripId, title: a.plan.name, tripStatus: a.plan.status, canModerate: a.manager,
        memberCount: (a.members || []).filter((m) => m.rsvp === 'going' || m.rsvp === 'maybe').length });
    } else if (a.kind === 'crew') {
      Object.assign(meta, { crewId: a.crew.crewId, title: a.crew.name, memberCount: a.crew.memberCount || 0, chatMembersMax: a.max || null });
      // v3.62 pinned message (redesignV362; strict check: off = the field is not sent).
      const fl = flagsOf();
      if (fl && fl.isOn('redesignV362')) {
        const p = await pinnedOf(soda, a.crew.crewId).catch(() => null);
        meta.pinned = p && !(await hiddenSenders(uid, [p.message.senderId])).size ? await pinView(p, uid) : null;
      }
    }
    else {
      const ou = (await usersByIds(a.others)).get(a.others[0]);
      // v3.62 (owner, 5 Dec 2026): displayName for the thread's app bar (never the username as the main label).
      Object.assign(meta, { title: ou ? ou.username : 'Rider', username: ou ? ou.username : '', displayName: firstNameOf(ou && ou.name) });
    }
    noStore(res).json({ ok: true, chat: meta, messages: list.map((m) => messageView(m, users, uid)), more: raw.length >= LIMITS.PAGE });
  }));

  r.post('/chats/:chatId/messages', sendLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const a = await access(String(req.params.chatId), uid);
    if (!a) return res.status(404).json({ error: 'Chat not found.', code: 'CHAT_NOT_FOUND' });
    if (!a.canSend) {
      const why = { OFF: 'Chat is turned off for now.', NOT_FRIENDS: 'You can chat with your friends only.', BLOCKED: 'You cannot message this rider.', PLAN: 'Chat is not included in this plan.', TOO_BIG: `Community chat is for communities of up to ${a.max} members.`,
        NOT_GOING: 'Say you are going (or maybe) to write in the trip chat.', TRIP_OVER: 'This trip is over. The chat is read only.' };
      return res.status(403).json({ error: why[a.closedReason] || 'You cannot send messages here.', code: `CHAT_${a.closedReason || 'CLOSED'}` });
    }
    if (a.kind === 'dm' && !(await plans.featureFor(uid, 'friendChat'))) return res.status(403).json(PL.PLAN_OFF('Chat with friends'));
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    // Text only: any attachment field is refused outright.
    if (['image', 'images', 'photo', 'video', 'file', 'attachment', 'attachments', 'media', 'audio'].some((k) => b[k] !== undefined)) {
      return res.status(415).json({ error: 'Chat is text only.', code: 'TEXT_ONLY' });
    }
    let text;
    try { text = a.kind === 'trip' ? cleanTripMessage(b.text) : cleanMessage(b.text); } catch (e) { return fail(res, e); }
    const clientId = typeof b.clientId === 'string' && /^[A-Za-z0-9_-]{6,40}$/.test(b.clientId) ? b.clientId : null;
    const now = Date.now();
    if (clientId) {
      const dup = (await soda.query(C.messages, { chatId: a.chat.chatId, senderId: uid, clientId }, { limit: 1 })).map(withKey)[0];
      if (dup) {
        const users = await usersByIds([uid]);
        return res.json({ ok: true, message: messageView(dup, users, uid), duplicate: true });
      }
    }
    const msg = await insertMessage(soda, a.chat.chatId, uid, text, { now, clientId });
    const users = await usersByIds([uid]);
    const sender = users.get(uid);
    const view = messageView(msg, users, uid);
    res.status(201).json({ ok: true, message: view });
    if (a.kind === 'trip') { fanOutTrip(a, uid, sender, msg, view).catch(() => {}); return; }
    // Fan-out after answering: socket to everyone, push only to riders who are not on a ride.
    for (const other of a.others) {
      const payload = stampEvent({ type: 'CHAT_MESSAGE', chatId: a.chat.chatId, messageId: msg.messageId, kind: a.kind,
        // v3.62: fromName (short-name rule) is what the app notice and the push title show; username stays for old builds.
        username: sender ? sender.username : '', fromName: firstNameOf(sender && sender.name), crewName: a.kind === 'crew' ? a.crew.name : undefined, preview: previewOf(text),
        message: { ...view, mine: false } });
      let delivered = 0;
      try { if (hub) delivered = hub.sendToUser(other, payload) || 0; } catch { /* best effort */ }
      riding(other).then((onRide) => {
        if (onRide || !hub || !hub.push) return;
        hub.push.onSocketEvent(other, payload, { delivered }).catch(() => {});
      }).catch(() => {});
    }
  }));

  r.post('/chats/:chatId/read', readLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const a = await access(String(req.params.chatId), uid);
    if (!a) return res.status(404).json({ error: 'Chat not found.', code: 'CHAT_NOT_FOUND' });
    const at = Math.min(Date.now(), Number(req.body?.at) || Date.now());
    await markRead(soda, a.chat.chatId, uid, at);
    res.json({ ok: true });
  }));

  r.delete('/chats/:chatId/messages/:messageId', readLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const a = await access(String(req.params.chatId), uid);
    const id = String(req.params.messageId || '');
    if (!a || !MSG_RE.test(id)) return res.status(404).json({ error: 'Message not found.', code: 'NOT_FOUND' });
    const m = withKey(await soda.findOne(C.messages, { messageId: id }));
    if (!m || m.chatId !== a.chat.chatId) return res.status(404).json({ error: 'Message not found.', code: 'NOT_FOUND' });
    let may = m.senderId === uid;
    if (!may && a.kind === 'crew') may = CR.canManage(await CR.memberOf(soda, a.crew.crewId, uid));
    if (!may && a.kind === 'trip') may = !!a.manager;
    if (!may) return res.status(403).json({ error: 'You can delete your own messages.', code: 'NOT_ALLOWED' });
    await soda.remove(C.messages, m.key);
    // v3.62: a deleted message is no longer pinned.
    if (a.kind === 'crew' && a.chat.pinned && a.chat.pinned.messageId === id) await unpinMessage(soda, a.crew.crewId).catch(() => {});
    for (const other of a.others) { try { if (hub) hub.sendToUser(other, { type: 'CHAT_DELETED', chatId: a.chat.chatId, messageId: id }); } catch { /* best effort */ } }
    res.json({ ok: true, deleted: true });
  }));

  // ---- v3.64 report a message (any chat the rider can read): one report per rider per message, 20 a day.
  const reportLimiter = rateLimit({ windowMs: DAY, limit: 20, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: 'You sent several reports today. Our team is looking at them.', code: 'RATE_LIMITED' } });
  r.post('/chats/:chatId/messages/:messageId/report', reportLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const a = await access(String(req.params.chatId), uid);
    const id = String(req.params.messageId || '');
    if (!a || !MSG_RE.test(id)) return res.status(404).json({ error: 'Message not found.', code: 'NOT_FOUND' });
    const m = withKey(await soda.findOne(C.messages, { messageId: id }));
    if (!m || m.chatId !== a.chat.chatId) return res.status(404).json({ error: 'Message not found.', code: 'NOT_FOUND' });
    if (m.senderId === uid) return res.status(422).json({ error: 'You cannot report your own message.', code: 'OWN_MESSAGE' });
    const reason = REPORT_REASONS.includes(String(req.body?.reason || '').toUpperCase()) ? String(req.body.reason).toUpperCase() : 'OTHER';
    const doc = { reportKey: `${id}|${uid}`, messageId: id, chatId: m.chatId, kind: a.kind, senderId: m.senderId, reporterId: uid, reason,
      text: m.text.slice(0, 1000), at: Date.now(), status: 'OPEN' };
    try { await soda.insert(C.reports, doc); } catch { /* already reported: same answer */ }
    res.json({ ok: true, reported: true });
  }));
  if (requireAdmin) {
    r.get('/admin/chat-reports', requireAdmin, readLimiter, wrap(async (req, res) => {
      await ensureChatStore(soda);
      const rows = (await soda.query(C.reports, {}, { limit: 200, orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }] })).map(withKey);
      const users = await usersByIds(rows.flatMap((x) => [x.senderId, x.reporterId]));
      noStore(res).json({ ok: true, reports: rows.map((x) => ({ messageId: x.messageId, chatId: x.chatId, kind: x.kind, reason: x.reason, text: x.text, at: x.at, status: x.status,
        sender: cardOf(users.get(x.senderId)), reporter: cardOf(users.get(x.reporterId)) })) });
    }));
  }
}

module.exports = {
  COLLECTIONS: C, LIMITS, ChatError, ensureChatStore, dmIdOf, crewChatIdOf, tripChatIdOf, tripIdOfChat, cleanMessage, cleanTripMessage, previewOf, ensureDm, ensureCrewChat,
  ensureTripChat, insertMessage, postTripAnnouncement,
  pinMessage, unpinMessage, pinnedOf, MSG_RE,
  dmsOf, messagesOf, markRead, unreadIn, sweepExpired, forgetChatUser, deleteCrewChat, registerChatRoutes,
  _resetForTests: () => { migrated = new WeakSet(); },
};
