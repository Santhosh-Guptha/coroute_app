'use strict';
/**
 * v3.62 community feed + rider feed (owner, 6 Dec 2026; canvases docs/design/v3.62_redesign/CommunityFeed_*.dc.html and
 * RiderFeed_*.dc.html; decisions DECISIONS_community_operator_6dec.md). Pure rules + storage. HTTP, pushes, jobs and the
 * club ride hooks live in src/feed_routes.js.
 *
 * Collections:
 *   community_follows   { followKey crewId|userId, crewId, userId, level ALL|TRIPS|MUTED, mutedUntil, at }
 *                       public communities only; following is not joining. New follows start at TRIPS (owner).
 *   feed_posts          { postId fp_<16 hex>, scope crew|rider, crewId?, authorId, kind, text, photoIds[], rideId?,
 *                         route? {points, km, durationMin, title}, audience crew|followers|public, notified, dupOf,
 *                         state OK|HIDDEN|REMOVED, likeCount, commentCount, reportCount, at }
 *                       crew kinds UPDATE | PHOTOS | TRIP (TRIP = made by the gateway when a public ride is listed);
 *                       rider kinds RIDE (finished ride + route) | PHOTOS | QUESTION (route / road condition question).
 *   feed_likes          { likeKey postId|userId, postId, userId, at }
 *   feed_comments       { commentId fc_<16 hex>, postId, userId, text, state OK|HIDDEN|REMOVED, reportCount, at }
 *   feed_reports        { reportKey target|userId, targetType POST|COMMENT|CREW, targetId, postId?, crewId?, userId,
 *                         reason, note, at }
 *   feed_saves          { saveKey postId|userId, postId, userId, at }   (route read live: a deleted post leaves no copy)
 *   rider_follows       { followKey followeeId|followerId, followerId, followeeId, at }
 *   feed_photos         { photoId fph_<24 hex>, userId, postId|null, mime, ext, bytes, width, height, at, store, data? }
 *   feed_notice_log     { logKey userId|crewId|day, userId, crewId, day, count }
 *   feed_notice_prefs   { userId, dailyCap 0..3 }
 *   community_past_riders { pastKey crewId|userId, crewId, userId, at }  (riders who were IN on a ride that started)
 *
 * Text: the same rules as club ride text (src/club_rides.js rideText): abusive words, links / e-mails / handles, phone
 * numbers in any disguise and money asks are refused (code FEED_TEXT + reason). No payments anywhere (owner).
 * Safety: nothing here touches SOS / crash / ride alerts; notices only ever filter community kinds (feed_routes.js).
 */
const crypto = require('crypto');
const TG = require('./text_guard');
const CR = require('./crews');

const DAY = 86400000;
const HOUR = 3600000;
const COLL = Object.freeze({
  follows: 'community_follows', posts: 'feed_posts', likes: 'feed_likes', comments: 'feed_comments', reports: 'feed_reports',
  saves: 'feed_saves', riderFollows: 'rider_follows', photos: 'feed_photos', noticeLog: 'feed_notice_log', noticePrefs: 'feed_notice_prefs',
  pastRiders: 'community_past_riders',
});
const LEVELS = Object.freeze(['ALL', 'TRIPS', 'MUTED']);
const CREW_KINDS = Object.freeze(['UPDATE', 'PHOTOS', 'TRIP']);
const RIDER_KINDS = Object.freeze(['RIDE', 'PHOTOS', 'QUESTION']);
const RIDER_AUDIENCES = Object.freeze(['followers', 'public']);
const POST_REPORT_REASONS = Object.freeze(['SPAM', 'MINOR', 'UNSAFE', 'MONEY', 'HATE', 'NOT_MINE', 'OTHER']);
const CREW_REPORT_REASONS = Object.freeze(['SPAM', 'PAID_TOUR', 'MONEY', 'UNSAFE', 'IMPERSONATION', 'HATE', 'OTHER']);
const LIMITS = Object.freeze({
  TEXT_MAX: 500, COMMENT_MAX: 300, REPORT_NOTE_MAX: 300, ROUTE_TITLE_MAX: 80, PHOTOS_MAX: 4,
  CREW_POSTS_PER_DAY: 10, CREW_NOTIFIED_PER_DAY: 3, RIDER_POSTS_PER_DAY: 10, COMMENTS_PER_DAY: 100,
  DUP_MS: DAY, REPORTS_TO_HIDE: 3, NOTICE_CAP_DEFAULT: 3, NOTICE_CAP_MAX: 3, MUTE_MS: 30 * DAY,
  FOLLOWS_MAX: 500, FOLD_AFTER: 3, PAGE: 30, ROUTE_POINTS_IN: 5000, ROUTE_POINTS_OUT: 300, ROUTE_TRIM_M: 300,
  ROUTE_MAX_KM: 3000, PREVIEW_POINTS: 120, PHOTO_DRAFT_MS: DAY,
});
const POST_RE = /^fp_[a-f0-9]{16}$/;
const COMMENT_RE = /^fc_[a-f0-9]{16}$/;
const PHOTO_RE = /^fph_[a-f0-9]{24}$/;

class FeedError extends Error {
  constructor(message, code, status = 400, extra = {}) { super(message); this.name = 'FeedError'; this.code = code; this.status = status; Object.assign(this, extra); }
}
const fail = (message, code, status = 400, extra = {}) => { throw new FeedError(message, code, status, extra); };
const hex = (n) => crypto.randomBytes(n).toString('hex');
const isPostId = (v) => typeof v === 'string' && POST_RE.test(v);
const isCommentId = (v) => typeof v === 'string' && COMMENT_RE.test(v);
const isPhotoId = (v) => typeof v === 'string' && PHOTO_RE.test(v);
const charLen = (s) => Array.from(String(s || '')).length;
/** India day key "YYYY-MM-DD" (daily caps reset at local midnight). */
const dayKey = (ms) => new Date(ms + 5.5 * HOUR).toISOString().slice(0, 10);

// ------------------------------------------------------------------ text
/** Text other riders see. Refused: abuse, links / e-mails / handles, phone numbers, money asks. Empty allowed unless required. */
function feedText(raw, max, label, { required = false } = {}) {
  if (raw === undefined || raw === null) raw = '';
  if (typeof raw !== 'string') fail(`${label} must be text.`, 'FEED_TEXT', 400, { reason: 'TEXT' });
  const v = CR.cleanText(raw);
  if (!v) { if (required) fail(`Write ${label.toLowerCase()} first.`, 'FEED_TEXT', 400, { reason: 'EMPTY' }); return ''; }
  if (charLen(v) > max) fail(`${label} has up to ${max} characters.`, 'FEED_TEXT', 400, { reason: 'TOO_LONG' });
  if (TG.hasAbuse(v)) fail(`${label}: please change the wording. Some words are not allowed on CoRoute.`, 'TEXT_NOT_ALLOWED', 422, { reason: 'LANGUAGE' });
  if (/(https?:\/\/|www\.|\.(com|in|net|org|io|me|ly)\b)/i.test(v) || /[^\s@]+@[^\s@]+\.[a-z]{2,}/i.test(v)) fail('Please leave out links and e-mail addresses.', 'FEED_TEXT', 400, { reason: 'LINK' });
  if (TG.hasMoneyAsk(v)) fail('Posts cannot ask for money. Nothing is collected in CoRoute.', 'FEED_TEXT', 400, { reason: 'MONEY' });
  if (TG.hasPhoneLike(v)) fail('Please leave out phone numbers.', 'FEED_TEXT', 400, { reason: 'NUMBER' });
  if (TG.hasContactHandle(v) || /(^|\s)@\S/.test(v)) fail('Please leave out contact handles.', 'FEED_TEXT', 400, { reason: 'CONTACT' });
  return v;
}
/** Same text after normalising (duplicate check). */
const sameText = (a, b) => String(a || '').toLowerCase().replace(/\s+/g, ' ').trim() === String(b || '').toLowerCase().replace(/\s+/g, ' ').trim();

// ------------------------------------------------------------------ route
/**
 * Clean route of a rider post. The phone already left out the first / last kilometre and every point near the rider's
 * private places; the gateway cuts LIMITS.ROUTE_TRIM_M more from each end (never stores the raw ends) and simplifies.
 */
function cleanRoute(raw) {
  if (raw === undefined || raw === null) return null;
  if (typeof raw !== 'object' || Array.isArray(raw)) fail('Send the route.', 'FEED_ROUTE');
  const EX = require('./explore');
  const pts = [];
  const input = Array.isArray(raw.points) ? raw.points : [];
  if (input.length < 2) fail('The route is too short to post.', 'FEED_ROUTE', 422, { reason: 'TOO_SHORT' });
  if (input.length > LIMITS.ROUTE_POINTS_IN) fail(`At most ${LIMITS.ROUTE_POINTS_IN} points.`, 'FEED_ROUTE');
  for (const p of input) {
    const lat = Array.isArray(p) ? p[0] : p && p.lat; const lng = Array.isArray(p) ? p[1] : p && p.lng;
    if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) fail('The route has an invalid point.', 'FEED_ROUTE');
    pts.push([lat, lng]);
  }
  const fullKm = EX.pathLengthM(pts) / 1000;
  if (fullKm > LIMITS.ROUTE_MAX_KM) fail(`Routes can be at most ${LIMITS.ROUTE_MAX_KM} km.`, 'FEED_ROUTE');
  const trimmed = EX.trimEnds(pts, LIMITS.ROUTE_TRIM_M);
  if (trimmed.length < 2) fail('The ride is too short to post once its start and end are hidden.', 'FEED_ROUTE', 422, { reason: 'TOO_SHORT' });
  const r5 = (n) => Math.round(n * 1e5) / 1e5;
  const points = EX.simplify(trimmed, LIMITS.ROUTE_POINTS_OUT).map((p) => [r5(p[0]), r5(p[1])]);
  const km = Number.isFinite(Number(raw.km)) && Number(raw.km) > 0 ? Math.min(LIMITS.ROUTE_MAX_KM, Math.round(Number(raw.km) * 10) / 10) : Math.round(fullKm * 10) / 10;
  const durationMin = Number.isInteger(Number(raw.durationMin)) && Number(raw.durationMin) > 0 ? Math.min(14 * 24 * 60, Number(raw.durationMin)) : null;
  return { points, km, durationMin, title: feedText(raw.title, LIMITS.ROUTE_TITLE_MAX, 'Route name') };
}
/** At most `max` points for a card preview (first and last kept). */
function previewPoints(points, max = LIMITS.PREVIEW_POINTS) {
  if (!Array.isArray(points) || points.length <= max) return points || [];
  const step = points.length / (max - 1);
  return [...Array.from({ length: max - 1 }, (_, i) => points[Math.floor(i * step)]), points[points.length - 1]];
}

// ------------------------------------------------------------------ posts (pure)
/**
 * Clean body of a new post. scope crew: {kind UPDATE|PHOTOS, text, photoIds, rideId, notify}; scope rider:
 * {kind RIDE|PHOTOS|QUESTION, text, photoIds, route, audience}. TRIP posts are never made by a client.
 */
function validatePost(body, scope) {
  const b = body && typeof body === 'object' ? body : {};
  const kinds = scope === 'crew' ? CREW_KINDS.filter((k) => k !== 'TRIP') : RIDER_KINDS;
  const kind = kinds.includes(b.kind) ? b.kind : fail('Pick what kind of post this is.', 'FEED_FIELD', 400, { field: 'kind' });
  const photoIds = b.photoIds === undefined || b.photoIds === null ? [] : b.photoIds;
  if (!Array.isArray(photoIds) || photoIds.length > LIMITS.PHOTOS_MAX || photoIds.some((x) => !isPhotoId(x))) fail(`Up to ${LIMITS.PHOTOS_MAX} photos.`, 'FEED_FIELD', 400, { field: 'photoIds' });
  const text = feedText(b.text, LIMITS.TEXT_MAX, kind === 'QUESTION' ? 'Your question' : 'Text', { required: kind !== 'PHOTOS' && kind !== 'RIDE' });
  if (kind === 'PHOTOS' && !photoIds.length) fail('Add a photo.', 'FEED_FIELD', 400, { field: 'photoIds' });
  const out = { kind, text, photoIds: [...new Set(photoIds)] };
  if (scope === 'crew') {
    out.rideId = typeof b.rideId === 'string' && CR.isRideId(b.rideId) ? b.rideId : null;
    out.notify = b.notify !== false;
    out.force = b.force === true;
  } else {
    out.audience = RIDER_AUDIENCES.includes(b.audience) ? b.audience : 'followers';
    out.route = kind === 'RIDE' ? cleanRoute(b.route) : null;
    if (kind === 'RIDE' && !out.route) fail('Add the ride\'s route.', 'FEED_FIELD', 400, { field: 'route' });
    if (!text && !out.photoIds.length && !out.route) fail('Write something or add a photo.', 'FEED_FIELD', 400, { field: 'text' });
  }
  return out;
}

/**
 * Community feed folding (pure): per community and India day the first FOLD_AFTER posts show, later ones fold into
 * one line { folded: true, crewId, count, postIds }; posts marked dupOf are folded too. Input newest first.
 */
function foldFeed(posts, after = LIMITS.FOLD_AFTER) {
  const seen = new Map();
  const folds = new Map();
  const out = [];
  for (const p of posts) {
    if (p.scope !== 'crew') { out.push(p); continue; }
    const k = `${p.crewId}|${dayKey(p.at)}`;
    const n = (seen.get(k) || 0);
    if (p.dupOf || n >= after) {
      let f = folds.get(k);
      if (!f) { f = { folded: true, crewId: p.crewId, day: dayKey(p.at), at: p.at, count: 0, postIds: [] }; folds.set(k, f); out.push(f); }
      f.count++; f.postIds.push(p.postId);
      continue;
    }
    seen.set(k, n + 1);
    out.push(p);
  }
  return out;
}

/** May the viewer see a rider post? rel = { self, follows, friends, blocked }. */
function canSeeRiderPost(post, rel) {
  if (!post || post.state !== 'OK') return !!rel.self && post && post.state === 'HIDDEN';
  if (rel.self) return true;
  if (rel.blocked) return false;
  if (post.audience === 'public') return true;
  return !!rel.follows || !!rel.friends;
}
/** May the viewer see a community post? rel = { member, publicCrew, blocked }. Private crews: members only. */
function canSeeCrewPost(post, rel) {
  if (!post || post.state !== 'OK') return false;
  if (rel.member) return true;
  if (rel.blocked) return false;
  return !!rel.publicCrew;
}

// ------------------------------------------------------------------ notices (pure)
/**
 * Does a community notice of `kind` reach a rider? kind: post | trip | early | seats | change.
 * follow = the rider's follow doc (or null), capLeft = notices left today for this community, now = ms.
 *   post   -> followers on "Trips and posts" (ALL);   trip -> ALL or TRIPS;
 *   early / seats -> riders this trip concerns (interested / eligible), not muted, inside the cap;
 *   change -> riders who joined or are interested: always (never capped, mutes do not hide trip changes they chose).
 * Safety alerts never come here (feed_routes only sends community kinds).
 */
function noticeAllowed({ kind, follow = null, capLeft = 0, now = Date.now(), concerned = false }) {
  if (kind === 'change') return !!concerned;
  const muted = !!follow && (follow.level === 'MUTED' && (!follow.mutedUntil || follow.mutedUntil > now));
  if (muted) return false;
  if (capLeft <= 0) return false;
  if (kind === 'post') return !!follow && follow.level === 'ALL';
  if (kind === 'trip') return !!follow && (follow.level === 'ALL' || follow.level === 'TRIPS' || follow.level === 'MUTED');
  if (kind === 'early' || kind === 'seats') return !!concerned;
  return false;
}
/** Effective follow level (an expired mute is back to TRIPS). */
function levelOf(follow, now = Date.now()) {
  if (!follow) return null;
  if (follow.level === 'MUTED' && follow.mutedUntil && follow.mutedUntil <= now) return 'TRIPS';
  return follow.level;
}

// ------------------------------------------------------------------ storage
let ready = new WeakSet();
async function ensureStore(soda) {
  if (ready.has(soda)) return;
  for (const c of Object.values(COLL)) await soda.ensureCollection(c);
  const idx = (coll, name, fields, unique = false) => soda.ensureIndex(coll, { name, unique, fields: fields.map((path) => ({ path })) }).catch(() => {});
  await idx(COLL.follows, 'community_follows_ux', ['followKey'], true);
  await idx(COLL.follows, 'community_follows_user_ix', ['userId']);
  await idx(COLL.follows, 'community_follows_crew_ix', ['crewId']);
  await idx(COLL.posts, 'feed_posts_id_ux', ['postId'], true);
  await idx(COLL.posts, 'feed_posts_crew_ix', ['crewId']);
  await idx(COLL.posts, 'feed_posts_author_ix', ['authorId']);
  await idx(COLL.likes, 'feed_likes_ux', ['likeKey'], true);
  await idx(COLL.likes, 'feed_likes_post_ix', ['postId']);
  await idx(COLL.likes, 'feed_likes_user_ix', ['userId']);
  await idx(COLL.comments, 'feed_comments_id_ux', ['commentId'], true);
  await idx(COLL.comments, 'feed_comments_post_ix', ['postId']);
  await idx(COLL.comments, 'feed_comments_user_ix', ['userId']);
  await idx(COLL.reports, 'feed_reports_ux', ['reportKey'], true);
  await idx(COLL.reports, 'feed_reports_target_ix', ['targetId']);
  await idx(COLL.reports, 'feed_reports_user_ix', ['userId']);
  await idx(COLL.saves, 'feed_saves_ux', ['saveKey'], true);
  await idx(COLL.saves, 'feed_saves_user_ix', ['userId']);
  await idx(COLL.saves, 'feed_saves_post_ix', ['postId']);
  await idx(COLL.riderFollows, 'rider_follows_ux', ['followKey'], true);
  await idx(COLL.riderFollows, 'rider_follows_follower_ix', ['followerId']);
  await idx(COLL.riderFollows, 'rider_follows_followee_ix', ['followeeId']);
  await idx(COLL.photos, 'feed_photos_ux', ['photoId'], true);
  await idx(COLL.photos, 'feed_photos_user_ix', ['userId']);
  await idx(COLL.noticeLog, 'feed_notice_log_ux', ['logKey'], true);
  await idx(COLL.noticeLog, 'feed_notice_log_user_ix', ['userId']);
  await idx(COLL.noticePrefs, 'feed_notice_prefs_ux', ['userId'], true);
  await idx(COLL.pastRiders, 'community_past_riders_ux', ['pastKey'], true);
  await idx(COLL.pastRiders, 'community_past_riders_user_ix', ['userId']);
  ready.add(soda);
}
const withKey = (r) => (r ? { ...r.value, key: r.key } : null);
const strip = ({ key, ...v }) => v; // eslint-disable-line no-unused-vars
async function upsert(soda, coll, filter, doc) {
  const prev = await soda.findOne(coll, filter);
  if (prev) { await soda.replace(coll, prev.key, strip(doc)); return { ...strip(doc), key: prev.key }; }
  const key = await soda.insert(coll, strip(doc));
  return { ...strip(doc), key };
}
async function queryIn(soda, coll, field, ids, extra = {}, limitEach = 500) {
  const out = [];
  const list = [...new Set(ids.filter(Boolean))];
  for (let i = 0; i < list.length; i += 100) {
    const rows = await soda.query(coll, { ...extra, [field]: { $in: list.slice(i, i + 100) } }, { limit: limitEach });
    for (const r of rows) out.push(withKey(r));
  }
  return out;
}

// ---- community follows
async function followOf(soda, crewId, userId) { await ensureStore(soda); return withKey(await soda.findOne(COLL.follows, { followKey: `${crewId}|${userId}` })); }
async function followsBy(soda, userId) { await ensureStore(soda); return (await soda.query(COLL.follows, { userId }, { limit: LIMITS.FOLLOWS_MAX + 10 })).map(withKey); }
async function followersOf(soda, crewId) { await ensureStore(soda); return (await soda.query(COLL.follows, { crewId }, { limit: 20000 })).map(withKey); }
async function setFollow(soda, crewId, userId, level, now = Date.now()) {
  await ensureStore(soda);
  if (!LEVELS.includes(level)) fail('Pick Trips and posts, Trips only or Mute.', 'FEED_FIELD', 400, { field: 'level' });
  const prev = await followOf(soda, crewId, userId);
  if (!prev && (await followsBy(soda, userId)).length >= LIMITS.FOLLOWS_MAX) fail(`You can follow up to ${LIMITS.FOLLOWS_MAX} communities.`, 'FOLLOW_LIMIT', 409);
  const doc = { followKey: `${crewId}|${userId}`, crewId, userId, level, mutedUntil: level === 'MUTED' ? now + LIMITS.MUTE_MS : 0, at: prev ? prev.at : now, updatedAt: now };
  return upsert(soda, COLL.follows, { followKey: doc.followKey }, doc);
}
async function unfollow(soda, crewId, userId) { await ensureStore(soda); return soda.removeWhere(COLL.follows, { followKey: `${crewId}|${userId}` }); }

// ---- rider follows
async function riderFollowOf(soda, followeeId, followerId) { await ensureStore(soda); return withKey(await soda.findOne(COLL.riderFollows, { followKey: `${followeeId}|${followerId}` })); }
async function riderFollowees(soda, followerId) { await ensureStore(soda); return (await soda.query(COLL.riderFollows, { followerId }, { limit: 2000 })).map(withKey); }
async function riderFollowerCount(soda, followeeId) { await ensureStore(soda); return (await soda.query(COLL.riderFollows, { followeeId }, { limit: 50000, fields: 'id' })).length; }
async function followRider(soda, followeeId, followerId, now = Date.now()) {
  await ensureStore(soda);
  if (followeeId === followerId) fail('You cannot follow yourself.', 'FOLLOW_SELF', 409);
  const prev = await riderFollowOf(soda, followeeId, followerId);
  if (prev) return prev;
  if ((await riderFollowees(soda, followerId)).length >= 2000) fail('You follow the most riders you can.', 'FOLLOW_LIMIT', 409);
  return upsert(soda, COLL.riderFollows, { followKey: `${followeeId}|${followerId}` }, { followKey: `${followeeId}|${followerId}`, followerId, followeeId, at: now });
}
async function unfollowRider(soda, followeeId, followerId) { await ensureStore(soda); return soda.removeWhere(COLL.riderFollows, { followKey: `${followeeId}|${followerId}` }); }

// ---- posts
async function getPost(soda, postId) { if (!isPostId(postId)) return null; await ensureStore(soda); return withKey(await soda.findOne(COLL.posts, { postId })); }
async function insertPost(soda, doc) { await ensureStore(soda); const d = { ...doc, postId: doc.postId || `fp_${hex(8)}` }; d.key = await soda.insert(COLL.posts, strip(d)); return d; }
async function savePost(soda, post) { await ensureStore(soda); await soda.replace(COLL.posts, post.key, strip(post)); return post; }
/** Posts newest first matching filter, optionally before a time. */
async function postsWhere(soda, filter, { before = 0, limit = LIMITS.PAGE * 3 } = {}) {
  await ensureStore(soda);
  const f = before ? { ...filter, at: { $lt: before } } : filter;
  return (await soda.query(COLL.posts, f, { limit, orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }] })).map(withKey);
}
async function postsIn(soda, field, ids, extra, { before = 0, limit = LIMITS.PAGE * 3 } = {}) {
  const out = [];
  const list = [...new Set(ids.filter(Boolean))];
  for (let i = 0; i < list.length; i += 100) out.push(...await postsWhere(soda, { ...extra, [field]: { $in: list.slice(i, i + 100) } }, { before, limit }));
  return out.sort((a, b) => b.at - a.at).slice(0, limit);
}
/** Posts today by a community / rider (daily limits, duplicate check). */
async function postsSince(soda, filter, since) { await ensureStore(soda); return (await soda.query(COLL.posts, { ...filter, at: { $gte: since } }, { limit: 200 })).map(withKey); }

/** Removes a post with its likes, comments, saves, reports and photos (photos through `dropPhoto`). */
async function deletePost(soda, post, dropPhoto = async () => {}) {
  await ensureStore(soda);
  for (const id of post.photoIds || []) await dropPhoto(id).catch(() => {});
  await soda.removeWhere(COLL.likes, { postId: post.postId });
  await soda.removeWhere(COLL.comments, { postId: post.postId });
  await soda.removeWhere(COLL.saves, { postId: post.postId });
  await soda.removeWhere(COLL.reports, { postId: post.postId });
  await soda.remove(COLL.posts, post.key);
}

// ---- likes
async function setLike(soda, post, userId, on, now = Date.now()) {
  await ensureStore(soda);
  const likeKey = `${post.postId}|${userId}`;
  const prev = await soda.findOne(COLL.likes, { likeKey });
  if (on && !prev) await soda.insert(COLL.likes, { likeKey, postId: post.postId, userId, at: now });
  if (!on && prev) await soda.remove(COLL.likes, prev.key);
  return recount(soda, post, 'likeCount', COLL.likes);
}
async function likedBy(soda, userId, postIds) { if (!postIds.length) return new Set(); return new Set((await queryIn(soda, COLL.likes, 'postId', postIds, { userId })).map((x) => x.postId)); }
/** Re-counts a counter on the fresh post (compare-and-replace so two nodes never lose a count). */
async function recount(soda, post, field, coll, extra = {}) {
  const n = (await soda.query(coll, { postId: post.postId, ...extra }, { limit: 50000, fields: 'id' })).length;
  for (let i = 0; i < 6; i++) {
    const row = await soda.findOne(COLL.posts, { postId: post.postId });
    if (!row) return n;
    if (row.value[field] === n) return n;
    if (await soda.compareAndReplace(COLL.posts, row.key, row.value, { ...row.value, [field]: n })) return n;
  }
  return n;
}

// ---- comments
async function commentsOf(soda, postId) { await ensureStore(soda); return (await soda.query(COLL.comments, { postId }, { limit: 500 })).map(withKey).sort((a, b) => a.at - b.at); }
async function getComment(soda, commentId) { if (!isCommentId(commentId)) return null; await ensureStore(soda); return withKey(await soda.findOne(COLL.comments, { commentId })); }
async function addComment(soda, post, userId, text, now = Date.now()) {
  await ensureStore(soda);
  const doc = { commentId: `fc_${hex(8)}`, postId: post.postId, userId, text, state: 'OK', reportCount: 0, at: now };
  doc.key = await soda.insert(COLL.comments, strip(doc));
  await recount(soda, post, 'commentCount', COLL.comments, { state: 'OK' });
  return doc;
}
async function removeComment(soda, post, comment) {
  await ensureStore(soda);
  await soda.remove(COLL.comments, comment.key);
  await soda.removeWhere(COLL.reports, { targetId: comment.commentId });
  if (post) await recount(soda, post, 'commentCount', COLL.comments, { state: 'OK' });
}
async function commentsTodayBy(soda, userId, now = Date.now()) { await ensureStore(soda); return (await soda.query(COLL.comments, { userId, at: { $gte: now - DAY } }, { limit: 500, fields: 'id' })).length; }

// ---- reports
/** Adds (or replaces) a report; returns the number of reports on that target. */
async function addReport(soda, { targetType, targetId, postId = null, crewId = null, userId, reason, note }, now = Date.now()) {
  await ensureStore(soda);
  const reportKey = `${targetId}|${userId}`;
  await upsert(soda, COLL.reports, { reportKey }, { reportKey, targetType, targetId, postId, crewId, userId, reason, note, at: now });
  return (await soda.query(COLL.reports, { targetId }, { limit: 1000, fields: 'id' })).length;
}
async function reportsWhere(soda, filter, limit = 500) { await ensureStore(soda); return (await soda.query(COLL.reports, filter, { limit, orderBy: [{ path: 'at', datatype: 'number', order: 'desc' }] })).map(withKey); }

// ---- saves
async function setSave(soda, post, userId, on, now = Date.now()) {
  await ensureStore(soda);
  const saveKey = `${post.postId}|${userId}`;
  const prev = await soda.findOne(COLL.saves, { saveKey });
  if (on && !prev) await soda.insert(COLL.saves, { saveKey, postId: post.postId, userId, at: now });
  if (!on && prev) await soda.remove(COLL.saves, prev.key);
  return on;
}
async function savesBy(soda, userId) { await ensureStore(soda); return (await soda.query(COLL.saves, { userId }, { limit: 500 })).map(withKey).sort((a, b) => b.at - a.at); }
async function savedSet(soda, userId, postIds) { if (!postIds.length) return new Set(); return new Set((await queryIn(soda, COLL.saves, 'postId', postIds, { userId })).map((x) => x.postId)); }

// ---- notice cap
async function noticePrefsOf(soda, userId) {
  await ensureStore(soda);
  const row = withKey(await soda.findOne(COLL.noticePrefs, { userId }));
  const cap = row && Number.isInteger(row.dailyCap) ? row.dailyCap : LIMITS.NOTICE_CAP_DEFAULT;
  return { dailyCap: Math.max(0, Math.min(LIMITS.NOTICE_CAP_MAX, cap)) };
}
async function setNoticePrefs(soda, userId, body) {
  const cap = Number(body && body.dailyCap);
  if (!Number.isInteger(cap) || cap < 0 || cap > LIMITS.NOTICE_CAP_MAX) fail(`Pick 0 to ${LIMITS.NOTICE_CAP_MAX} notices a day.`, 'FEED_FIELD', 400, { field: 'dailyCap' });
  await ensureStore(soda);
  await upsert(soda, COLL.noticePrefs, { userId }, { userId, dailyCap: cap, updatedAt: Date.now() });
  return { dailyCap: cap };
}
async function noticesToday(soda, userId, crewId, now = Date.now()) {
  await ensureStore(soda);
  const row = await soda.findOne(COLL.noticeLog, { logKey: `${userId}|${crewId}|${dayKey(now)}` });
  return row ? Number(row.value.count) || 0 : 0;
}
async function countNotice(soda, userId, crewId, now = Date.now()) {
  await ensureStore(soda);
  const day = dayKey(now);
  const logKey = `${userId}|${crewId}|${day}`;
  const row = await soda.findOne(COLL.noticeLog, { logKey });
  if (row) await soda.replace(COLL.noticeLog, row.key, { ...row.value, count: (Number(row.value.count) || 0) + 1 });
  else await soda.insert(COLL.noticeLog, { logKey, userId, crewId, day, count: 1, at: now });
}

// ---- past riders
async function addPastRider(soda, crewId, userId, now = Date.now()) {
  await ensureStore(soda);
  const pastKey = `${crewId}|${userId}`;
  if (await soda.findOne(COLL.pastRiders, { pastKey })) return;
  await soda.insert(COLL.pastRiders, { pastKey, crewId, userId, at: now });
}
async function isPastRider(soda, crewId, userId) { await ensureStore(soda); return !!(await soda.findOne(COLL.pastRiders, { pastKey: `${crewId}|${userId}` })); }

// ---- account erase / crew removed
/** Every row of the rider goes: follows both ways, posts (with their comments, likes, saves, photos), comments, likes,
 * saves, reports, photos, notice log and prefs, past-rider marks. Counters on others' posts are re-counted. */
async function forgetUser(soda, userId, dropPhoto = async () => {}) {
  await ensureStore(soda);
  for (const p of (await soda.query(COLL.posts, { authorId: userId }, { limit: 5000 })).map(withKey)) await deletePost(soda, p, dropPhoto);
  const touched = new Set();
  for (const c of (await soda.query(COLL.comments, { userId }, { limit: 5000 })).map(withKey)) { touched.add(c.postId); await soda.remove(COLL.comments, c.key); }
  for (const l of (await soda.query(COLL.likes, { userId }, { limit: 5000 })).map(withKey)) { touched.add(l.postId); await soda.remove(COLL.likes, l.key); }
  await soda.removeWhere(COLL.saves, { userId });
  await soda.removeWhere(COLL.reports, { userId });
  await soda.removeWhere(COLL.follows, { userId });
  await soda.removeWhere(COLL.riderFollows, { followerId: userId });
  await soda.removeWhere(COLL.riderFollows, { followeeId: userId });
  await soda.removeWhere(COLL.noticeLog, { userId });
  await soda.removeWhere(COLL.noticePrefs, { userId });
  await soda.removeWhere(COLL.pastRiders, { userId });
  for (const ph of (await soda.query(COLL.photos, { userId }, { limit: 5000 })).map(withKey)) await dropPhoto(ph.photoId).catch(() => {});
  for (const postId of touched) {
    const p = await getPost(soda, postId);
    if (p) { await recount(soda, p, 'likeCount', COLL.likes); await recount(soda, p, 'commentCount', COLL.comments, { state: 'OK' }); }
  }
}

module.exports = {
  COLL, LEVELS, CREW_KINDS, RIDER_KINDS, RIDER_AUDIENCES, POST_REPORT_REASONS, CREW_REPORT_REASONS, LIMITS, FeedError,
  isPostId, isCommentId, isPhotoId, dayKey, feedText, sameText, cleanRoute, previewPoints, validatePost, foldFeed,
  canSeeRiderPost, canSeeCrewPost, noticeAllowed, levelOf,
  ensureStore, queryIn, followOf, followsBy, followersOf, setFollow, unfollow,
  riderFollowOf, riderFollowees, riderFollowerCount, followRider, unfollowRider,
  getPost, insertPost, savePost, postsWhere, postsIn, postsSince, deletePost,
  setLike, likedBy, recount, commentsOf, getComment, addComment, removeComment, commentsTodayBy,
  addReport, reportsWhere, setSave, savesBy, savedSet,
  noticePrefsOf, setNoticePrefs, noticesToday, countNotice, addPastRider, isPastRider, forgetUser,
  _resetForTests: () => { ready = new WeakSet(); },
};
