'use strict';
/**
 * 3.55 push notifications: Firebase Cloud Messaging (HTTP v1) to the Android app, so friend
 * requests, crew invites, polls and ride invites reach a phone whose app is closed
 * (docs/features_355/push_notifications.md).
 *
 * HOW TO SEND A PUSH (contract for other modules):
 *
 *   // app.js creates ONE PushService per gateway and attaches it to:
 *   //   hub.push, convoys.push and app.locals.push   (also returned by createApp as `push`)
 *   const push = convoys.push || hub.push;            // may be null in old tests: always guard
 *   if (push) push.notifyUsers([userId1, userId2], {
 *     type: 'RIDE_INVITE',                 // A-Z and _ only; the app routes on it
 *     title: 'Ride invitation',                // short, shown as the notification title
 *     body: 'SwiftFalcon482 invited you to a ride',   // usernames only, never phone/e-mail/medical/location
 *     data: { inviteId: 'ri_...' },        // ids only; strings (numbers/booleans are stringified)
 *     ttlSec: 1800,                        // optional (defaults by type)
 *     priority: 'high',                    // optional: 'high' | 'normal' (default by type)
 *     skipConnected: false,                // optional: true = skip riders with a live socket
 *   });
 *   // -> Promise<{ sent, skipped, failed, disabled? }>. NEVER throws, never blocks the caller for
 *   //    long (call it without await on hot paths).
 *
 * Event hook used by social_routes.js / crew_routes.js: push.onSocketEvent(userId, payload, {delivered})
 * after hub.sendToUser(); FRIEND_REQUEST / FRIEND_ACCEPTED / CREW_INVITE / POLL_CREATED are pushed
 * only when no socket received them (a live app already showed it): neither a socket of this gateway
 * nor one on the peer node of the two-node mirror (mirror.userOnPeer, from the peer's LU list; the
 * hub forwards the socket message there). RIDE_INVITE always pushes. `skipConnected` checks both
 * nodes too.
 *
 * Dedupe (app safety net): stampEvent(payload) gives every notice a stable `eventId`
 * (TYPE:requestId / inviteId / pollId); callers stamp the payload BEFORE hub.sendToUser so the socket
 * message and the push data carry the same id, and the app shows one notice per eventId in 10 min.
 *
 * Configuration (env, never in code):
 *   FCM_SERVICE_ACCOUNT_JSON   the service account key JSON (or FCM_SERVICE_ACCOUNT_FILE = its path)
 *   FCM_PROJECT_ID             Firebase project id (defaults to the key's project_id)
 * Without them the service is DISABLED: every call is a no-op (logged once); tokens are still stored.
 * Admin switch `pushNotifications` (feature_flags.js) turns sending off for everyone.
 *
 * Storage: collection push_tokens { userId, token, platform, appVersion, updatedAt }, unique token,
 * at most 5 tokens per rider (oldest dropped). Tokens go with the account on erase and are pruned
 * when FCM answers UNREGISTERED / INVALID_ARGUMENT for them.
 *
 * Privacy: data-only messages; data is filtered (no key that names a phone, e-mail, medical,
 * location or user id field, no value that looks like an e-mail or phone number), short strings.
 */
const fs = require('fs');
const crypto = require('crypto');
const catalogue = require('./push_catalogue');
const rateLimit = require('express-rate-limit');

const COLLECTION = 'push_tokens';
const MAX_TOKENS_PER_USER = 5;
const TOKEN_RE = /^[A-Za-z0-9:_\-.]{20,4096}$/;
const APP_VERSION_RE = /^[A-Za-z0-9.+_\-]{0,32}$/;
const TYPE_RE = /^[A-Z][A-Z_]{2,31}$/;
const PLATFORMS = new Set(['android']);
// Outbound allowlist (same pattern as guardian_push.js HOSTS): the sender only talks to FCM.
const HOSTS = new Set(['fcm.googleapis.com']);
const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

const MIN = 60;
const DEFAULTS = Object.freeze({
  RIDE_INVITE: { ttlSec: 30 * MIN, priority: 'high' },
  FRIEND_REQUEST: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  FRIEND_ACCEPTED: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  CREW_INVITE: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  POLL_CREATED: { ttlSec: 24 * 3600, priority: 'normal' },
  // v3.60 communities and chat (docs/features_355/communities_chat_v360.md)
  CHAT_MESSAGE: { ttlSec: 24 * 3600, priority: 'high' },
  CREW_JOIN_REQUEST: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  CREW_JOIN_APPROVED: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  CREW_RIDE_NEW: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  DIAG_LOG_REQUEST: { ttlSec: 7 * 24 * 3600, priority: 'normal' },
  SUBSCRIPTION_ACTIVATED: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  SUBSCRIPTION_EXPIRING: { ttlSec: 24 * 3600, priority: 'normal' },
  SUBSCRIPTION_EXPIRED: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  SUBSCRIPTION_REVOKED: { ttlSec: 3 * 24 * 3600, priority: 'normal' },
  // 3.56 admin "News and updates" campaigns (src/push_campaigns.js): opt-out category, big picture.
  NEWS: { ttlSec: 2 * 24 * 3600, priority: 'normal' },
  // v3.61: a rider in my ride raised an SOS / it was closed (src/convoys.js _pushSos), to riders with no live socket.
  GROUP_SOS: { ttlSec: 3600, priority: 'high' },
  GROUP_SOS_RESOLVED: { ttlSec: 3600, priority: 'high' },
  // v3.58.2 Calm Alerts: nearest-rider ask and all-clear push.
  SOS_CHECK_ASK: { ttlSec: 3600, priority: 'high' },
  SOS_CLEAR: { ttlSec: 3600, priority: 'high' },
});
/** v3.61: safety pushes: never held back by the per-rider throttle or the admin push switch (opts.urgent). */
const URGENT_TYPES = new Set(['GROUP_SOS', 'GROUP_SOS_RESOLVED', 'SOS_CHECK_ASK', 'SOS_CLEAR']);
// v3.57.3: ride kinds that make no sense once the ride has ended (RIDE_ENDED itself and SOS closes still go).
const RIDE_SCOPED = new Set(['RIDE_JOIN_REQUEST', 'RIDE_REGROUP', 'RIDE_LEAD_CHANGED', 'RIDE_ROLE_CHANGED', 'RIDE_ROUTE_CHANGED', 'RIDE_PAUSED', 'RIDE_RESUMED', 'RIDE_WEATHER']);
const DEDUP_COLLECTION = 'push_dedup';
const DEDUP_MS = 10 * 60000;

/*
 * 3.56 admin-editable plan notice texts (src/templates.js push_plan_active / push_plan_ending).
 * setPlanTextProvider(fn): fn(templateId, vars) -> {title, body} | null, synchronous (a cached copy).
 * A provider answer with a forbidden word (PLAN_TEXT_FORBIDDEN) is ignored: the built-in text is used.
 */
let planTextProvider = null;
function setPlanTextProvider(fn) { planTextProvider = typeof fn === 'function' ? fn : null; }
function providedPlanText(id, vars) {
  if (!planTextProvider) return null;
  try {
    const t = planTextProvider(id, vars);
    if (!t || typeof t.title !== 'string' || typeof t.body !== 'string' || !t.title.trim() || !t.body.trim()) return null;
    if (PLAN_TEXT_FORBIDDEN.test(`${t.title} ${t.body}`)) return null;
    return { title: t.title.slice(0, 65), body: t.body.slice(0, 240) };
  } catch { return null; }
}

/** Deep-link targets an admin push may open (app: lib/domain/notify/push_routing.dart). No plans / offers screen. */
const NEWS_TARGETS = Object.freeze(['home', 'friends', 'crews', 'rides', 'settings']);
/** https image URL of a push (served by push_campaigns.js), checked again here before it is sent. */
const IMAGE_URL_RE = /^https:\/\/[A-Za-z0-9.-]{1,253}(?::\d{2,5})?\/media\/push\/pi_[a-f0-9]{24}\.(?:jpg|png|webp)$/;

/*
 * Plan notices (SUBSCRIPTION_*) reach the Play app, which is consumption-only
 * (docs/features_355/play_payments_policy.md): neutral account status only. Never a price, never
 * "renew", "upgrade", "buy" or "pay", never a link or a hint to pay elsewhere. E-mail / SMS texts
 * (outside the app) are not built here.
 */
const PLAN_NAMES = Object.freeze({
  community: 'Community', group_small: 'Small Group', group_large: 'Large Group', individual: 'Individual',
  proRider: 'CoRoute Pro', roadCaptain: 'Road Captain', tourOperator: 'Tour Operator',
});
/** "Small Group" from a plan notice payload (`plan`, `category` or `tier`), else "Your". */
function planNameOf(p) {
  const id = [p && p.plan, p && p.category, p && p.tier].find((v) => typeof v === 'string' && PLAN_NAMES[v]);
  if (id) return PLAN_NAMES[id];
  const n = p && typeof p.planName === 'string' ? p.planName.replace(/\s*\(.*?\)\s*/g, ' ').trim() : '';
  return n && n.length <= 40 && !PLAN_TEXT_FORBIDDEN.test(n) ? n : '';
}
/** "12 Dec" (India time), or '' for no date. */
function planDate(ms) {
  const t = Number(ms);
  if (!Number.isFinite(t) || t <= 0) return '';
  try {
    const parts = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', timeZone: 'Asia/Kolkata' }).formatToParts(new Date(t));
    const day = parts.find((x) => x.type === 'day');
    const month = parts.find((x) => x.type === 'month');
    return day && month ? `${day.value} ${month.value}` : '';
  } catch { return ''; }
}
/** Words a plan notice in the app must never contain (checked by the tests). */
const PLAN_TEXT_FORBIDDEN = /(₹|\bINR\b|price|pricing|per month|upgrade|purchase|\bbuy\b|checkout|coupon|discount|renew|payment|\bpay\b|website)/i;
/** The neutral title and body of a plan notice. */
function planNotice(p) {
  const name = planNameOf(p);
  switch (p && p.type) {
    case 'SUBSCRIPTION_ACTIVATED':
      return (name && providedPlanText('push_plan_active', { plan: name })) || { title: 'Your plan', body: name ? `Your ${name} plan is active.` : 'Your plan is active.' };
    case 'SUBSCRIPTION_EXPIRING': {
      const d = planDate(p.validUntil);
      return (d && providedPlanText('push_plan_ending', { date: d })) || { title: 'Your plan', body: d ? `Your plan ends on ${d}.` : 'Your plan ends soon.' };
    }
    case 'SUBSCRIPTION_EXPIRED':
      return { title: 'Your plan', body: 'Your plan has ended. Solo riding and every safety feature stay free.' };
    case 'SUBSCRIPTION_REVOKED':
      return { title: 'Your plan', body: 'Your plan has changed. Solo riding and every safety feature stay free.' };
    default:
      return null;
  }
}
const planEvent = (p) => ({ ...planNotice(p), data: {}, collapse: 'plan', always: true });
const FALLBACK = { ttlSec: 24 * 3600, priority: 'normal' };
/** Socket events that become pushes (title + body from the event; ids only in data). */
const SOCKET_EVENTS = Object.freeze({
  // v3.60: friend and community notices always push (the app shows one notice per eventId, so a live app does
  // not show it twice). Chat messages are not pushed while the rider is on a ride (chat.js checks that first).
  FRIEND_REQUEST: (p) => ({ title: 'Friend request', body: `${p.username || 'A rider'} sent you a friend request`, data: { requestId: p.requestId }, always: true }),
  FRIEND_ACCEPTED: (p) => ({ title: 'New friend', body: `${p.username || 'A rider'} accepted your friend request`, data: {}, collapse: 'friends', always: true }),
  CREW_INVITE: (p) => ({ title: 'Community invite', body: `${p.username || 'A rider'} invited you to ${p.crewName || 'a community'}`.trim(), data: { inviteId: p.inviteId, crewId: p.crewId }, collapse: `crew_${p.crewId || ''}`, always: true }),
  POLL_CREATED: (p) => ({ title: p.crewName ? `New poll in ${p.crewName}` : 'New community poll', body: p.question ? `${p.username || 'A rider'} asks: ${p.question}` : `${p.username || 'A rider'} started a poll`, data: { crewId: p.crewId, pollId: p.pollId }, always: true }),
  // v3.62 privacy fix (owner, 5 Dec 2026): the writer's short display name (chat.js `fromName`), never the username.
  CHAT_MESSAGE: (p) => ({ title: p.crewName ? `${p.fromName || 'A rider'} in ${p.crewName}` : (p.fromName || 'New message'), body: p.preview || 'New message', data: { chatId: p.chatId, messageId: p.messageId }, collapse: `chat_${p.chatId || ''}`, always: true }),
  CREW_JOIN_REQUEST: (p) => ({ title: 'Join request', body: `${p.username || 'A rider'} asked to join ${p.crewName || 'your community'}`, data: { crewId: p.crewId }, collapse: `crewreq_${p.crewId || ''}`, always: true }),
  CREW_JOIN_APPROVED: (p) => ({ title: 'Welcome in', body: `You are now a member of ${p.crewName || 'the community'}`, data: { crewId: p.crewId }, collapse: `crew_${p.crewId || ''}`, always: true }),
  CREW_RIDE_NEW: (p) => ({ title: p.crewName ? `New ride in ${p.crewName}` : 'New community ride', body: `${p.title || 'A ride'}${p.when ? `, ${p.when}` : ''}. Interested?`, data: { crewId: p.crewId, rideId: p.rideId }, always: true }),
  // 3.55 diagnostics: an admin asked for the rider's app log (the rider must tap Send in the app).
  DIAG_LOG_REQUEST: (p) => ({ title: 'CoRoute support', body: 'Support asked for your app log to fix a problem. Open CoRoute to send it.', data: { requestId: p.requestId }, collapse: 'diag_request' }),
  RIDE_INVITE: (p) => ({ title: 'Ride invitation', body: `${p.username || 'A rider'} invited you to a ride${p.rideName ? `: ${p.rideName}` : ''}`, data: { inviteId: p.inviteId, groupId: p.groupId }, collapse: `ride_${p.inviteId || ''}`, always: true }),
  // Plan notices: the app re-reads the plan on them (socket or push) and the push text is neutral.
  // Always pushed: the socket message itself shows nothing in the app.
  // v3.64 crews: role changes, removal and deletion reach a rider whose app is closed (no socket got them).
  CREW_UPDATED: (p) => (p.event === 'YOU_ARE_ADMIN' || p.event === 'ROLE'
    ? { type: 'CREW_ROLE_CHANGED', title: p.crewName || 'Your community', body: p.event === 'YOU_ARE_ADMIN' ? 'You are now an admin of this community' : 'Your role in this community changed', data: { crewId: p.crewId }, collapse: `crewrole_${p.crewId || ''}` }
    : null),
  CREW_REMOVED: (p) => ({ title: p.crewName || 'Community', body: 'You are no longer a member of this community', data: { crewId: p.crewId }, collapse: `crew_${p.crewId || ''}` }),
  CREW_DELETED: (p) => ({ title: p.crewName || 'Community', body: 'This community was closed by its admin', data: { crewId: p.crewId }, collapse: `crew_${p.crewId || ''}` }),
  // v3.62 road cred (src/road_cred.js): ids and names only; always pushed (the app shows one notice per eventId).
  PATCH_EARNED: (p) => ({ title: 'New patch', body: `You earned the ${p.badgeName || 'new'} patch`, data: { badgeId: p.badgeId }, collapse: `patch_${p.badgeId || ''}`, always: true }),
  LEVEL_UP: (p) => ({ title: 'Level up', body: `You are now level ${p.level || ''}${p.levelName ? `, ${p.levelName}` : ''}`.trim(), data: {}, collapse: 'level_up', always: true }),
  AWARD_WON: (p) => ({ title: p.crewName ? `${p.crewName} awards` : 'Club award', body: `You are ${p.awardName || 'a winner'} for ${p.month || 'last month'}`, data: { crewId: p.crewId, awardId: p.awardId }, collapse: `award_${p.crewId || ''}`, always: true }),
  CLUB_ELIGIBLE: (p) => ({ title: p.crewName || 'Club', body: 'You now meet the join conditions. Ask to join when you are ready.', data: { crewId: p.crewId }, collapse: `eligible_${p.crewId || ''}`, always: true }),
  SUBSCRIPTION_ACTIVATED: planEvent,
  SUBSCRIPTION_EXPIRING: planEvent,
  SUBSCRIPTION_EXPIRED: planEvent,
  SUBSCRIPTION_REVOKED: planEvent,
});

/**
 * Tells a rider's app that their plan changed (`payload.type` SUBSCRIPTION_*): the socket message
 * (the app re-reads the plan at once, so a plan activated in the CoRoute account unlocks without a
 * restart) and the neutral push. Sockets go through `hub.sendToUser` when a hub is given, else
 * through `convoys.emit('userMessage', ...)` (the hub forwards it). Never throws.
 */
function notifyPlanChange({ hub = null, convoys = null, push = null } = {}, userId, payload) {
  if (!userId || !payload || !/^SUBSCRIPTION_[A-Z]+$/.test(String(payload.type || ''))) return;
  try {
    stampEvent(payload);
    if (hub && typeof hub.sendToUser === 'function') hub.sendToUser(userId, payload);
    else if (convoys && typeof convoys.emit === 'function') convoys.emit('userMessage', undefined, userId, payload);
  } catch { /* best effort */ }
  try {
    const p = push || (hub && hub.push) || (convoys && convoys.push);
    if (p && typeof p.onSocketEvent === 'function') p.onSocketEvent(userId, payload, { delivered: 0 }).catch(() => {});
  } catch { /* best effort */ }
}

// Words (camelCase / snake_case parts of a data key) that never travel in a push.
const SENSITIVE_WORDS = new Set(['phone', 'mobile', 'tel', 'email', 'mail', 'medical', 'blood', 'allergy', 'allergies', 'condition', 'conditions',
  'lat', 'lng', 'lon', 'latitude', 'longitude', 'location', 'coords', 'coord', 'address', 'home', 'position', 'pos', 'user', 'userid', 'uid',
  'password', 'secret', 'token', 'contact', 'contacts', 'guardian', 'payment', 'card', 'firstname', 'lastname', 'dob', 'birth']);
const wordsOf = (k) => k.replace(/([a-z0-9])([A-Z])/g, '$1 $2').toLowerCase().split(/[\s_]+/).filter(Boolean);
const isSensitiveKey = (k) => SENSITIVE_WORDS.has(k.toLowerCase()) || wordsOf(k).some((w) => SENSITIVE_WORDS.has(w));
const ID_KEY = /Id$/;
const ID_VALUE = /^[A-Za-z0-9_\-:.]{1,80}$/;
const EMAIL_VALUE = /[^\s@]+@[^\s@]+\.[^\s@]+/;
const PHONE_VALUE = /(?:\+?\d[\s-]?){9,}/;
const clip = (s, n) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);
const cleanText = (v, n) => clip(String(v == null ? '' : v).replace(/[\u0000-\u001f\u007f]+/g, ' ').trim(), n);

const EVENT_REF_KEYS = ['requestId', 'inviteId', 'pollId', 'messageId', 'rideId'];
let eventSeq = 0;
/**
 * Gives a notice payload a stable `eventId` (kept when already set): `TYPE:<requestId|inviteId|pollId>`,
 * or `TYPE:<time><seq>` when it has no such id. Mutates and returns the payload. Call it before
 * hub.sendToUser so the socket message and the push carry the same id (app dedupe, 10 minutes).
 */
function stampEvent(payload) {
  if (!payload || typeof payload !== 'object') return payload;
  if (typeof payload.eventId === 'string' && /^[A-Za-z0-9_\-:.]{1,80}$/.test(payload.eventId)) return payload;
  const type = String(payload.type || 'EVENT').replace(/[^A-Z_]/g, '').slice(0, 31) || 'EVENT';
  const refKey = EVENT_REF_KEYS.find((k) => typeof payload[k] === 'string' && /^[A-Za-z0-9_\-.]{1,40}$/.test(payload[k]));
  const ref = refKey ? payload[refKey] : `${Date.now().toString(36)}${(eventSeq = (eventSeq + 1) % 1e6).toString(36)}`;
  payload.eventId = `${type}:${ref}`.slice(0, 80);
  return payload;
}

/** Data-only payload with nothing sensitive: string values, short, at most 10 keys. */
function safeData(data) {
  const out = {};
  if (!data || typeof data !== 'object' || Array.isArray(data)) return out;
  for (const [k, raw] of Object.entries(data)) {
    if (Object.keys(out).length >= 10) break;
    if (!/^[A-Za-z][A-Za-z0-9_]{0,31}$/.test(k) || isSensitiveKey(k)) continue;
    if (['type', 'title', 'body', 'from', 'notification', 'message_type'].includes(k) || k.startsWith('google') || k.startsWith('gcm')) continue;
    if (raw == null || typeof raw === 'object') continue;
    const v = cleanText(raw, 120);
    if (!v) continue;
    if (ID_KEY.test(k)) { if (!ID_VALUE.test(v)) continue; } // ids: plain id characters only
    else if (EMAIL_VALUE.test(v) || PHONE_VALUE.test(v)) continue;
    out[k] = v;
  }
  return out;
}
/** Visible text: no e-mail addresses or phone numbers even if a caller passed one by mistake. */
function safeText(v, n) {
  return cleanText(v, n).replace(new RegExp(EMAIL_VALUE.source, 'g'), '').replace(new RegExp(PHONE_VALUE.source, 'g'), '').replace(/\s{2,}/g, ' ').trim();
}

/** The FCM HTTP v1 message for one token. */
function buildMessage(token, { type, title, body, data, ttlSec, priority, collapseKey, imageUrl, target }) {
  const info = catalogue.infoOf(type);
  const d = DEFAULTS[type] || (info ? { ttlSec: info.ttl, priority: info.prio } : FALLBACK);
  const ttl = Math.max(0, Math.min(28 * 24 * 3600, Math.round(Number(ttlSec) || d.ttlSec)));
  const prio = (priority || d.priority) === 'high' ? 'HIGH' : 'NORMAL';
  const clean = safeData(data);
  // Default collapse key: one per thing (a stored offline message is replaced only by a newer one
  // about the same invite / request / poll), never one per type across different things.
  const ref = clean.inviteId || clean.requestId || clean.pollId || clean.crewId || clean.groupId || '';
  const collapse = cleanText(collapseKey || (ref ? `${type}_${ref}` : type), 60) || type;
  return {
    message: {
      token,
      data: {
        ...clean, type, title: safeText(title || 'CoRoute', 80) || 'CoRoute', body: safeText(body || '', 240),
        // v3.64: the notification category (app channel + settings), from src/push_catalogue.js.
        cat: catalogue.categoryOf(type),
        // 3.56 admin pushes: a big picture (https, our own /media/push/) and a fixed deep-link target.
        ...(typeof imageUrl === 'string' && IMAGE_URL_RE.test(imageUrl) ? { imageUrl } : {}),
        ...(typeof target === 'string' && NEWS_TARGETS.includes(target) ? { target } : {}),
      },
      android: { priority: prio, ttl: `${ttl}s`, collapse_key: collapse },
    },
  };
}

/** Error code of a failed FCM response ('UNREGISTERED', 'INVALID_ARGUMENT', 'QUOTA_EXCEEDED', ...). */
function fcmErrorCode(status, body) {
  const err = body && body.error;
  const details = (err && Array.isArray(err.details) ? err.details : []).map((x) => x && x.errorCode).filter(Boolean);
  if (details.length) return details[0];
  if (err && err.status) return err.status === 'NOT_FOUND' ? 'UNREGISTERED' : err.status;
  return status === 404 ? 'UNREGISTERED' : `HTTP_${status}`;
}

/** Service account from env: { credentials, projectId } or null (push disabled). */
function serviceAccountFromEnv(env = process.env, logger = console) {
  let raw = env.FCM_SERVICE_ACCOUNT_JSON;
  if ((!raw || !raw.trim()) && env.FCM_SERVICE_ACCOUNT_FILE) {
    try { raw = fs.readFileSync(env.FCM_SERVICE_ACCOUNT_FILE, 'utf8'); } catch (e) { logger.warn?.(`[push] FCM_SERVICE_ACCOUNT_FILE could not be read: ${e.code || e.message}`); return null; }
  }
  if (!raw || !raw.trim()) return null;
  let creds;
  try { creds = JSON.parse(raw); } catch { logger.warn?.('[push] FCM service account JSON is not valid JSON'); return null; }
  const projectId = (env.FCM_PROJECT_ID || creds.project_id || '').trim();
  if (!creds.client_email || !creds.private_key || !projectId) { logger.warn?.('[push] FCM service account is incomplete (client_email, private_key, project id)'); return null; }
  return { credentials: creds, projectId };
}

/**
 * Real transport: one POST to FCM v1 per token, OAuth token from google-auth-library (cached by it).
 * Returns { status, body }; never throws for HTTP errors (network errors throw -> retried).
 */
function fcmTransport({ credentials, projectId, fetchImpl = globalThis.fetch }) {
  const { JWT } = require('google-auth-library');
  const client = new JWT({ email: credentials.client_email, key: credentials.private_key, scopes: [FCM_SCOPE] });
  const url = new URL(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/messages:send`);
  if (url.protocol !== 'https:' || !HOSTS.has(url.hostname)) throw new Error('FCM host is not allowed');
  return async (message) => {
    const { token } = await client.getAccessToken();
    const res = await fetchImpl(url.href, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify(message), redirect: 'error', signal: AbortSignal.timeout(10000),
    });
    let body = null;
    try { body = await res.json(); } catch { body = null; }
    return { status: res.status, body, retryAfter: res.headers && res.headers.get ? res.headers.get('retry-after') : null };
  };
}

class PushService {
  /**
   * @param {object} o
   * @param {object} o.soda       SODA client (push_tokens)
   * @param {object} [o.hub]      ws Hub (only for the "connected" check of onSocketEvent callers)
   * @param {Function} [o.flagsOf] () => FeatureFlags (switch `pushNotifications`)
   * @param {Function|null} [o.transport] async (fcmMessage) => {status, body}; undefined = from env
   */
  constructor({ soda, hub = null, flagsOf = () => null, logger = console, transport, env = process.env, sleep, clock = Date.now,
    perUserLimit = 30, perUserWindowMs = 10 * 60000, retries = 3 } = {}) {
    this.soda = soda; this.hub = hub; this.flagsOf = flagsOf; this.logger = logger; this.clock = clock;
    this.sleep = sleep || ((ms) => new Promise((r) => { const t = setTimeout(r, ms); t.unref?.(); }));
    this.perUserLimit = perUserLimit; this.perUserWindowMs = perUserWindowMs; this.retries = retries;
    this.sentAt = new Map(); // userId -> [timestamps] (per-user throttle, memory only)
    // v3.64 (src/notification_prefs.js): per-category preferences, quiet hours and blocks; set by attachPush.
    this.prefs = null;
    this.seen = new Map();     // `${userId}|${eventId}` -> at (de-dup, 10 min, memory per node)
    this.digests = new Map();  // `${userId}|${key}` -> { until, count, last, timer } (noisy kinds)
    this.ready = null;
    this.warned = false;
    // v3.64 daily issue collection (src/push_log.js): one row per attempt, batched; set by attachPush. Optional.
    this.pushLog = null;
    // v3.57.3 (2026-11-21 field report: repeated pushes; pushes after the ride ended and after sign-out):
    //  - dedupStore: the eventId claim is also stored in the database (push_dedup, unique key), so the two nodes
    //    never both send one notice (the memory map above is per node). Fails open: a database error sends.
    //  - rideEndedOf(groupId): ride-scoped kinds are not sent once the ride has ended (late digests, timers).
    //  - sessionActiveOf(userId): no push (and the tokens are dropped) for an account with no signed-in session.
    this.dedupStore = true;
    this.rideEndedOf = null;
    this.sessionActiveOf = null;
    this._sessionSeen = new Map(); // userId -> { active, at } (2 min)
    this.dedupReady = null;
    if (transport !== undefined) this.transport = transport;
    else {
      const sa = serviceAccountFromEnv(env, logger);
      try { this.transport = sa ? fcmTransport(sa) : null; } catch (e) { logger.warn?.(`[push] FCM sender not created: ${e.message}`); this.transport = null; }
    }
  }

  get enabled() { return !!this.transport; }

  async ensureStore() {
    if (!this.ready) {
      this.ready = (async () => {
        await this.soda.ensureCollection(COLLECTION);
        const idx = (name, fields, unique = false) => this.soda.ensureIndex(COLLECTION, { name, unique, fields: fields.map((path) => ({ path })) });
        await idx('push_tokens_token_ux', ['token'], true);
        await idx('push_tokens_user_ix', ['userId']);
      })().catch((e) => { this.ready = null; throw e; });
    }
    return this.ready;
  }

  // ------------------------------------------------------------ registry
  /** Stores (or moves) a token for the rider; keeps the newest 5. Throws {status:400} on bad input. */
  async registerToken(userId, { token, platform = 'android', appVersion = '', sessionId = '' } = {}) {
    if (typeof token !== 'string' || !TOKEN_RE.test(token)) throw Object.assign(new Error('Invalid push token.'), { status: 400, code: 'BAD_TOKEN' });
    if (typeof platform !== 'string' || !PLATFORMS.has(platform)) throw Object.assign(new Error('Unsupported platform.'), { status: 400, code: 'BAD_PLATFORM' });
    const ver = appVersion == null ? '' : String(appVersion);
    if (!APP_VERSION_RE.test(ver)) throw Object.assign(new Error('Invalid app version.'), { status: 400, code: 'BAD_VERSION' });
    await this.ensureStore();
    const doc = { userId, token, platform, appVersion: ver, updatedAt: this.clock(), ...(typeof sessionId === 'string' && sessionId ? { sessionId: sessionId.slice(0, 64) } : {}) };
    await this.soda.upsertBy(COLLECTION, { token }, doc);
    const mine = (await this.soda.query(COLLECTION, { userId }, { limit: 100 })).sort((a, b) => (b.value.updatedAt || 0) - (a.value.updatedAt || 0));
    for (const old of mine.slice(MAX_TOKENS_PER_USER)) await this.soda.remove(COLLECTION, old.key).catch(() => {});
    return { ok: true, tokens: Math.min(mine.length, MAX_TOKENS_PER_USER) };
  }

  /** Removes one token of the rider (or all of them when token is empty). */
  async unregisterToken(userId, token) {
    await this.ensureStore();
    if (token == null || token === '') return { removed: await this.forgetUser(userId) };
    if (typeof token !== 'string' || !TOKEN_RE.test(token)) throw Object.assign(new Error('Invalid push token.'), { status: 400, code: 'BAD_TOKEN' });
    const row = await this.soda.findOne(COLLECTION, { token });
    if (!row || row.value.userId !== userId) return { removed: 0 };
    await this.soda.remove(COLLECTION, row.key);
    this._plog(userId, '', null, 'token_removed', { tokens: 1, reason: 'unregister' });
    return { removed: 1 };
  }

  async tokensOf(userId) {
    await this.ensureStore();
    return (await this.soda.query(COLLECTION, { userId }, { limit: 100 })).map((r) => r.value);
  }

  async forgetUser(userId) {
    await this.ensureStore();
    const rows = await this.soda.query(COLLECTION, { userId }, { limit: 100 });
    for (const r of rows) await this.soda.remove(COLLECTION, r.key).catch(() => {});
    if (rows.length) this._plog(userId, '', null, 'token_removed', { tokens: rows.length, reason: 'all_tokens' });
    return rows.length;
  }

  /**
   * v3.57.3: a session was revoked (sign-out, sign-out everywhere, admin, account hold): its phone's tokens go too, so
   * no push reaches a signed-out phone even when the app could not unregister them itself (offline, killed). Tokens
   * registered before v3.57.3 carry no session id: they go when the account has no other signed-in session left.
   * `hasLiveSession(userId)` -> boolean.
   */
  async forgetSessions(userId, sids = [], { all = false, exceptSid = null, hasLiveSession = null } = {}) {
    if (!userId) return 0;
    await this.ensureStore();
    const rows = await this.soda.query(COLLECTION, { userId }, { limit: 100 });
    const set = new Set(sids || []);
    let live = null;
    let removed = 0;
    for (const r of rows) {
      const sid = r.value.sessionId || '';
      let drop;
      if (all) drop = !(exceptSid && sid === exceptSid);
      else if (sid) drop = set.has(sid);
      else {
        if (live === null) live = typeof hasLiveSession === 'function' ? !!(await hasLiveSession(userId).catch(() => true)) : true;
        drop = !live;
      }
      if (!drop) continue;
      await this.soda.remove(COLLECTION, r.key).catch(() => {});
      removed++;
    }
    if (removed) this._plog(userId, '', null, 'token_removed', { tokens: removed, reason: all ? 'signed_out_everywhere' : 'session_revoked' });
    this._sessionSeen.delete(userId);
    return removed;
  }

  async _ensureDedup() {
    if (!this.dedupReady) {
      this.dedupReady = (async () => {
        await this.soda.ensureCollection(DEDUP_COLLECTION);
        await this.soda.ensureIndex(DEDUP_COLLECTION, { name: 'push_dedup_k_ux', unique: true, fields: [{ path: 'k' }] });
      })().catch((e) => { this.dedupReady = null; throw e; });
    }
    return this.dedupReady;
  }

  /** True when this node may send `eventId` to `userId` (first claim in DEDUP_MS, across nodes). Fails open. */
  async _claimEvent(userId, eventId) {
    if (!this.dedupStore || !eventId) return true;
    const k = crypto.createHash('sha256').update(`${userId}|${eventId}`).digest('hex').slice(0, 40);
    const at = this.clock();
    try {
      await this._ensureDedup();
      await this.soda.insert(DEDUP_COLLECTION, { k, at });
      return true;
    } catch (e) {
      const unique = !!e && (e.status === 409 || /unique|ORA-00001/i.test(`${e.message || ''} ${JSON.stringify(e.body || '')}`));
      if (!unique) return true; // database trouble: a rare duplicate beats a lost notice
      try {
        const row = await this.soda.findOne(DEDUP_COLLECTION, { k });
        if (row && at - (Number(row.value.at) || 0) >= DEDUP_MS) {
          // An old claim (older than the window): this is a new notice with a reused id.
          return await this.soda.compareAndReplace(DEDUP_COLLECTION, row.key, row.value, { k, at }).catch(() => false);
        }
      } catch { return false; }
      return false;
    }
  }

  /** Removes dedup claims older than the window (leased job). */
  async purgeDedup() {
    if (!this.dedupStore) return 0;
    await this._ensureDedup();
    return this.soda.removeWhere(DEDUP_COLLECTION, { at: { $lt: this.clock() - DEDUP_MS } }).catch(() => 0);
  }

  async _hasSession(userId) {
    if (typeof this.sessionActiveOf !== 'function') return true;
    const c = this._sessionSeen.get(userId);
    const t = this.clock();
    if (c && t - c.at < 2 * 60000) return c.active;
    let active = true;
    try { active = !!(await this.sessionActiveOf(userId)); } catch { active = true; }
    this._sessionSeen.set(userId, { active, at: t });
    if (this._sessionSeen.size > 20000) this._sessionSeen.delete(this._sessionSeen.keys().next().value);
    return active;
  }

  async pruneToken(token) {
    try {
      await this.ensureStore();
      const row = await this.soda.findOne(COLLECTION, { token });
      if (row) { await this.soda.remove(COLLECTION, row.key); this._plog(row.value.userId, '', null, 'token_removed', { tokens: 1, reason: 'fcm_unregistered' }); }
    } catch { /* next send tries again */ }
  }

  // ------------------------------------------------------------ sending
  /** Per-user throttle (memory, per node): true when this user may get one more push now. */
  _allow(userId) {
    const now = this.clock();
    const list = (this.sentAt.get(userId) || []).filter((t) => now - t < this.perUserWindowMs);
    if (list.length >= this.perUserLimit) { this.sentAt.set(userId, list); return false; }
    list.push(now);
    this.sentAt.set(userId, list);
    if (this.sentAt.size > 20000) this.sentAt.delete(this.sentAt.keys().next().value);
    return true;
  }

  _connected(userId) {
    const set = this.hub && this.hub.byUser && this.hub.byUser.get(userId);
    if (set) for (const ws of set) if (ws.allowed && ws.readyState === 1) return true;
    return this._onPeer(userId);
  }

  /** The rider has an open socket on the OTHER node of the two-node mirror (cheap: the peer's LU set). */
  _onPeer(userId) {
    const m = this.hub && this.hub.mirror;
    try { return !!(m && typeof m.userOnPeer === 'function' && m.userOnPeer(userId)); } catch { return false; }
  }

  /** One message with retries on 429 / 5xx / network errors. Returns 'sent' | 'pruned' | 'failed'. */
  async _sendOne(message) {
    for (let attempt = 0; attempt <= this.retries; attempt++) {
      let res;
      try { res = await this.transport(message); } catch (e) {
        if (attempt === this.retries) { this.logger.warn?.(`[push] send failed: ${e.code || e.message}`); return 'failed'; }
        await this.sleep(Math.min(30000, 1000 * 2 ** attempt));
        continue;
      }
      const status = res && res.status;
      if (status >= 200 && status < 300) return 'sent';
      const code = fcmErrorCode(status, res && res.body);
      if (code === 'UNREGISTERED' || code === 'INVALID_ARGUMENT' || code === 'SENDER_ID_MISMATCH') {
        await this.pruneToken(message.message.token);
        return 'pruned';
      }
      if ((status === 429 || status >= 500) && attempt < this.retries) {
        const ra = Number(res && res.retryAfter);
        await this.sleep(Math.min(30000, Number.isFinite(ra) && ra > 0 ? ra * 1000 : 1000 * 2 ** attempt));
        continue;
      }
      this.logger.warn?.(`[push] FCM refused a message: ${code}`);
      return 'failed';
    }
    return 'failed';
  }

  /** v3.64: one push-log row (never throws, never waits). */
  _plog(userId, type, opts, result, extra = {}) {
    const pl = this.pushLog;
    if (!pl || typeof pl.record !== 'function') return;
    try { pl.record(userId, { type, category: catalogue.categoryOf(type), data: opts && opts.data, result, ...extra }); } catch { /* never */ }
  }

  /** See the header. Never throws. */
  async notifyUsers(userIds, opts = {}) {
    const out = { sent: 0, skipped: 0, failed: 0 };
    try {
      const ids = [...new Set((Array.isArray(userIds) ? userIds : [userIds]).filter((x) => typeof x === 'string' && x))].slice(0, 500);
      if (!ids.length) return out;
      const type = String(opts.type || '');
      if (!TYPE_RE.test(type)) { out.skipped = ids.length; return out; }
      const urgent = opts.urgent === true && URGENT_TYPES.has(type);
      const fl = this.flagsOf && this.flagsOf();
      if (!urgent && fl && typeof fl.isOn === 'function' && !fl.isOn('pushNotifications')) { out.skipped = ids.length; out.disabled = 'switch'; return out; }
      if (!this.transport) {
        if (!this.warned) { this.warned = true; this.logger.info?.('[push] FCM is not configured (FCM_SERVICE_ACCOUNT_JSON / FCM_PROJECT_ID): push notifications are off'); }
        out.skipped = ids.length; out.disabled = 'unconfigured';
        return out;
      }
      const eventId = opts.data && typeof opts.data.eventId === 'string' ? opts.data.eventId : '';
      const groupId = opts.data && typeof opts.data.groupId === 'string' ? opts.data.groupId : '';
      for (const uid of ids) {
        if (opts.skipConnected && this._connected(uid)) { out.skipped++; this._plog(uid, type, opts, 'skipped_connected'); continue; }
        if (eventId && this._seenBefore(uid, eventId)) { out.skipped++; out.duplicate = (out.duplicate || 0) + 1; this._plog(uid, type, opts, 'dedup_skipped'); continue; }
        if (!urgent && !(await this._hasSession(uid))) {
          // Signed out on every device: no push, and the tokens left behind (an app that could not unregister) go.
          out.skipped++; this._plog(uid, type, opts, 'no_session');
          this.forgetSessions(uid, [], { all: true }).catch(() => {});
          continue;
        }
        if (!urgent && groupId && RIDE_SCOPED.has(type) && typeof this.rideEndedOf === 'function') {
          let ended = false;
          try { ended = !!(await this.rideEndedOf(groupId)); } catch { ended = false; }
          if (ended) { out.skipped++; this._plog(uid, type, opts, 'ride_ended'); continue; }
        }
        if (eventId && !(await this._claimEvent(uid, eventId))) { out.skipped++; out.duplicate = (out.duplicate || 0) + 1; this._plog(uid, type, opts, 'dedup_skipped', { err: 'other_node' }); continue; }
        // v3.64 preferences (category off, blocked sender, quiet hours = silent). Safety pushes skip it entirely.
        let msgOpts = opts;
        let silent = false;
        if (!urgent && this.prefs && typeof this.prefs.decide === 'function') {
          const d = await this.prefs.decide(uid, type, { fromUserId: opts.fromUserId || null });
          if (!d.send) { out.skipped++; out.muted = (out.muted || 0) + 1; this._plog(uid, type, opts, d.reason === 'BLOCKED' ? 'blocked' : 'pref_off', { err: d.reason || '' }); continue; }
          if (d.silent) { silent = true; msgOpts = { ...opts, priority: 'normal', data: { ...(opts.data || {}), silent: '1' } }; }
        }
        const tokens = await this.tokensOf(uid);
        if (!tokens.length) { out.skipped++; this._plog(uid, type, opts, 'no_token'); continue; }
        if (!urgent && !this._allow(uid)) { out.skipped++; this._plog(uid, type, opts, 'throttled', { tokens: tokens.length }); continue; }
        for (const t of tokens) {
          const r = await this._sendOne(buildMessage(t.token, { ...msgOpts, type }));
          if (r === 'sent') out.sent++; else { out.failed++; if (r === 'pruned') out.pruned = (out.pruned || 0) + 1; }
          this._plog(uid, type, opts, r === 'sent' ? (silent ? 'quiet_silent' : 'sent') : (r === 'pruned' ? 'pruned' : 'failed'), { tokens: tokens.length });
        }
      }
    } catch (e) {
      this.logger.warn?.(`[push] notifyUsers failed: ${e.message}`);
    }
    return out;
  }

  /** v3.64 de-dup: the same eventId reaches one rider once in 10 minutes (socket replays, retries, two nodes' callers). */
  _seenBefore(userId, eventId) {
    const now = this.clock();
    const k = `${userId}|${eventId}`;
    const at = this.seen.get(k);
    if (at && now - at < 10 * 60000) return true;
    this.seen.set(k, now);
    if (this.seen.size > 50000) { for (const [kk, v] of this.seen) { if (now - v >= 10 * 60000) this.seen.delete(kk); if (this.seen.size <= 40000) break; } }
    return false;
  }

  /**
   * v3.64 digest for noisy kinds (src/push_catalogue.js digestMs): the first push of a window goes at once; later
   * ones within the window are counted and sent as ONE summary when the window closes (summary(count, lastOpts)
   * -> {title, body}). key groups what is summed (e.g. `points` or `crewride_<rideId>`). Never throws.
   */
  notifyDigest(userId, opts, { key, windowMs, summary }) {
    try {
      const info = catalogue.infoOf(opts && opts.type);
      const win = Math.max(10, Number(windowMs) || (info && info.digestMs) || 10 * 60000);
      const k = `${userId}|${opts.type}|${key || ''}`;
      const now = this.clock();
      const cur = this.digests.get(k);
      if (cur && now < cur.until) { cur.count++; cur.last = opts; if (typeof summary === 'function') cur.summary = summary; this._plog(userId, opts.type, opts, 'digest_queued'); return Promise.resolve({ queued: true }); }
      const entry = { until: now + win, count: 0, last: opts, timer: null, summary };
      this.digests.set(k, entry);
      entry.timer = setTimeout(() => {
        this.digests.delete(k);
        if (entry.count > 0 && typeof entry.summary === 'function') {
          const sm = entry.summary(entry.count, entry.last) || {};
          this.notifyUsers([userId], { ...entry.last, title: sm.title || entry.last.title, body: sm.body || entry.last.body, data: { ...(entry.last.data || {}), eventId: undefined, digest: String(entry.count) } }).catch(() => {});
        }
      }, win);
      entry.timer.unref?.();
      if (this.digests.size > 20000) { const first = this.digests.keys().next().value; const e = this.digests.get(first); if (e && e.timer) clearTimeout(e.timer); this.digests.delete(first); }
      return this.notifyUsers([userId], opts);
    } catch (e) {
      this.logger.warn?.(`[push] digest failed: ${e.message}`);
      return Promise.resolve({ sent: 0, skipped: 1, failed: 0 });
    }
  }

  /** Clears digest timers (shutdown, tests). */
  stopDigests() { for (const e of this.digests.values()) if (e.timer) clearTimeout(e.timer); this.digests.clear(); }

  /**
   * Hook after hub.sendToUser(userId, payload): pushes the known social events. `delivered` = how many
   * live sockets got it; such events are not pushed again (RIDE_INVITE always is). Fire and forget.
   */
  onSocketEvent(userId, payload, { delivered = 0 } = {}) {
    const make = payload && SOCKET_EVENTS[payload.type];
    if (!make || !userId) return Promise.resolve(null);
    const m = make(payload);
    if (!m) return Promise.resolve(null); // v3.64: an event kind that is not pushed (e.g. CREW_UPDATED other than a role change)
    // Shown by a socket here, or by one on the peer node (the hub forwarded it there): no push.
    if (!m.always && (delivered > 0 || this._onPeer(userId))) return Promise.resolve(null);
    const eventId = stampEvent(payload).eventId;
    return this.notifyUsers([userId], { type: m.type || payload.type, title: m.title, body: m.body, data: { ...m.data, eventId }, collapseKey: m.collapse, skipConnected: false });
  }
}

/** POST / DELETE /me/push-tokens on the authenticated router. */
function registerPushRoutes({ r, push, wrap }) {
  const limiter = rateLimit({ windowMs: 60 * 1000, limit: 10, standardHeaders: 'draft-7', legacyHeaders: false,
    keyGenerator: (req) => req.user?.userId || req.ip, message: { error: 'Too many requests. Wait a minute.', code: 'RATE_LIMITED' } });
  const fail = (res, e) => {
    if (e && e.status === 400) return res.status(400).json({ error: e.message, code: e.code });
    throw e;
  };
  r.post('/me/push-tokens', limiter, wrap(async (req, res) => {
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    try {
      const sessionId = req.sessionSid || (req.authSession && req.authSession.sessionId) || '';
      const out = await push.registerToken(req.user.userId, { token: b.token, platform: b.platform || 'android', appVersion: b.appVersion || '', sessionId });
      res.set('Cache-Control', 'no-store').json({ ok: true, tokens: out.tokens, enabled: push.enabled });
    } catch (e) { fail(res, e); }
  }));
  r.delete('/me/push-tokens', limiter, wrap(async (req, res) => {
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    const token = typeof b.token === 'string' ? b.token : (typeof req.query.token === 'string' ? req.query.token : '');
    try {
      const out = await push.unregisterToken(req.user.userId, token);
      res.set('Cache-Control', 'no-store').json({ ok: true, removed: out.removed });
    } catch (e) { fail(res, e); }
  }));
}

/** Creates the service, attaches it (hub.push, convoys.push, app.locals.push) and the erase cleanup. */
function attachPush({ app = null, repo, hub = null, convoys = null, featureFlags = null, logger = console, transport } = {}) {
  const push = new PushService({ soda: repo.soda, hub, flagsOf: () => featureFlags, logger, ...(transport !== undefined ? { transport } : {}) });
  // v3.64 push log (src/push_log.js): batched rows for the daily issue report. PUSH_LOG=0 turns it off.
  if (String(process.env.PUSH_LOG || '1') !== '0') {
    const { PushLog } = require('./push_log');
    push.pushLog = new PushLog({
      soda: repo.soda, logger, node: process.env.NODE_NAME || '',
      // Live session = a stored, not revoked session (cached 5 min per user inside PushLog).
      sessionActiveOf: async (userId) => !!(await repo.soda.findOne('auth_sessions', { userId, revokedAt: 0 })),
    });
  }
  // v3.57.3: signed-in check (cached 2 min per user) and the ride-ended check for ride-scoped kinds.
  push.sessionActiveOf = async (userId) => !!(await repo.soda.findOne('auth_sessions', { userId, revokedAt: 0 }));
  push.rideEndedOf = async (groupId) => {
    const room = convoys && convoys.rooms && typeof convoys.rooms.get === 'function' ? convoys.rooms.get(groupId) : null;
    if (room && room.meta) return room.meta.tripStatus === 'ENDED';
    const meta = typeof repo.getConvoyMeta === 'function' ? await repo.getConvoyMeta(groupId) : null;
    return !meta || meta.tripStatus === 'ENDED';
  };
  if (hub) hub.push = push;
  if (convoys) convoys.push = push;
  if (app && app.locals) app.locals.push = push;
  if (!repo.__pushCascade) {
    repo.__pushCascade = true;
    const cascade = repo.deleteUserCascade.bind(repo);
    repo.deleteUserCascade = async (user, opts) => {
      const out = await cascade(user, opts);
      if (user && user.userId) await push.forgetUser(user.userId).catch(() => {});
      return out;
    };
  }
  if (!push.enabled) logger.info?.('[push] FCM not configured: push notifications are disabled (tokens are still stored)');
  return push;
}

module.exports = { URGENT_TYPES, RIDE_SCOPED, DEDUP_COLLECTION, PushService, attachPush, registerPushRoutes, buildMessage, safeData, stampEvent, fcmErrorCode, serviceAccountFromEnv, COLLECTION, MAX_TOKENS_PER_USER, SOCKET_EVENTS, HOSTS, notifyPlanChange, planNotice, PLAN_TEXT_FORBIDDEN, setPlanTextProvider, NEWS_TARGETS, IMAGE_URL_RE };
