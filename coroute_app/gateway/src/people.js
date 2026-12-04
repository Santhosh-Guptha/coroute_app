'use strict';
/**
 * v3.64 "profiles everywhere" (docs/profiles_everywhere_v364.md): ONE way to describe another rider to a client.
 *
 * Person card (every API that shows another rider): { userId?, username, displayName, avatarUrl, unavailable? }
 *  - displayName: the first name only (never the full name), "Rider" when unknown.
 *  - avatarUrl: `/api/avatars/<id>` (immutable, served to signed-in riders only, never to someone the owner blocked),
 *    or null when there is none, photos are switched off, or a block exists either way.
 *  - unavailable: true for a deleted / suspended account or a block either way: no username, no picture, no way to
 *    open the profile ("Rider").
 *  - userId only where the caller already shares a context with that rider (a ride, a trip plan, a crew, a chat);
 *    public lists (place reviews, leaderboards) never carry it.
 *  - Never e-mail, phone, medical details, emergency contacts, plan or positions.
 *
 * Public profile (GET /api/users/:username/profile and GET /api/users/id/:userId/profile?group=|trip=|crew=):
 *  - Everyone signed in and not blocked (either way): username, first name, picture, COVER photo, member since
 *    (month), crews in common (names, at most 3) and mutual friends count, relation and allowed actions; trips,
 *    km and city (v3.62 "Who sees what", src/profile_share.js: always public), the bio unless the rider keeps it
 *    for friends.
 *  - Friends (and the rider): the friends items the rider left on (ride stats, ride list, last ride, garage, clubs,
 *    rider score).
 *  - A rider the viewer blocked: card with relation BLOCKED, no picture, no cover, no stats (to unblock).
 *  - A rider who blocked the viewer, or an unknown / suspended one: 404 (nothing leaks).
 *  - By id: userIds are readable (usr_<name>), so a lookup by id needs a shared context: friends or a request
 *    between us, or ?group= (both in that ride), ?trip= (both on that trip plan), ?crew= (both in that crew).
 *    Otherwise 404, so ids can not be used to map people.
 */
const A = require('./avatars');
const CV = require('./covers');

const USER_ID_RE = /^usr_[a-z0-9_]{1,64}$/;

/** First name only, letters / digits / ' . - (the same rule as social_routes.js), "Rider" when empty. */
function firstNameOf(name) {
  return String(name || '').trim().split(/\s+/)[0].replace(/[^\p{L}\p{N}' .-]/gu, '').slice(0, 20) || 'Rider';
}

const UNAVAILABLE = Object.freeze({ username: '', displayName: 'Rider', avatarUrl: null, unavailable: true });

/**
 * Card of user document `u` for a viewer. `hidden`: a block exists either way. `photosOn`: the profilePhotos switch.
 */
function personCard(u, { hidden = false, photosOn = true, withId = true } = {}) {
  if (!u || hidden || u.status === 'BLOCKED' || u.deletedAt) {
    return withId && u && u.userId && !hidden ? { userId: u.userId, ...UNAVAILABLE } : { ...UNAVAILABLE };
  }
  return {
    ...(withId ? { userId: u.userId } : {}),
    username: u.username || '',
    displayName: firstNameOf(u.name),
    avatarUrl: photosOn ? A.avatarUrlOf(u.avatarId) : null,
  };
}

/** The set of riders hidden from `viewerId` both ways (blocked by me, or who blocked me). */
async function hiddenSetFor(soda, viewerId) {
  if (!viewerId) return new Set();
  const F = require('./friends');
  const [mine, theirs] = await Promise.all([F.blockedBy(soda, viewerId).catch(() => []), F.blockersOf(soda, viewerId).catch(() => [])]);
  return new Set([...mine.map((b) => b.blocked), ...theirs]);
}

/**
 * Person cards for many user ids at once: Map userId -> card. Users without a username get one (as the rest of
 * the app does), deleted ones read as unavailable. At most 500 ids per call.
 */
async function peopleByIds(repo, ids, { viewerId = null, flagsOf = () => null, withId = true, hidden = null, publicList = false } = {}) {
  const soda = repo.soda;
  const list = [...new Set((ids || []).filter((x) => typeof x === 'string' && x))].slice(0, 500);
  const out = new Map();
  if (!list.length) return out;
  const fl = flagsOf ? flagsOf() : null;
  const photosOn = !fl || fl.isOn('profilePhotos');
  const hide = hidden || await hiddenSetFor(soda, viewerId);
  const users = new Map();
  for (let i = 0; i < list.length; i += 100) {
    const rows = await soda.query('users', { userId: { $in: list.slice(i, i + 100) } }, { limit: 100 }).catch(() => []);
    for (const row of rows) users.set(row.value.userId, { ...row.value, key: row.key });
  }
  let U = null;
  for (const id of list) {
    let u = users.get(id) || null;
    if (u && !u.username && u.status !== 'BLOCKED') {
      U = U || require('./usernames');
      u = await U.ensureUsername(repo, u).catch(() => u);
    }
    let card = u ? personCard(u, { hidden: hide.has(id), photosOn, withId }) : (withId ? { userId: id, ...UNAVAILABLE } : { ...UNAVAILABLE });
    // Public lists (place reviews): a rider who is not discoverable shows the first name only (no username, no picture).
    if (publicList && u && u.discoverable === false && !card.unavailable) card = { ...card, username: '', avatarUrl: null };
    out.set(id, card);
  }
  return out;
}

/** "Nov 2025" style month, or '' (member since). */
function monthOf(ms) {
  const t = Number(ms) || 0;
  if (!t) return '';
  const d = new Date(t);
  const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return `${mo[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}

/** Cover URL of `u`, or null (same switch as pictures). */
function coverUrlOf(u, photosOn = true) {
  return photosOn ? CV.coverUrlOf(u && u.coverId) : null;
}

/** The actions the app may offer on a profile, from the relation (the server checks each again when used). */
function actionsFor(relation, { friendsOn = true, chatOn = true } = {}) {
  if (relation === 'SELF') return ['edit'];
  if (relation === 'BLOCKED') return ['unblock'];
  const a = [];
  if (friendsOn && relation === 'NONE') a.push('add_friend');
  if (friendsOn && relation === 'PENDING_IN') a.push('accept_friend');
  if (friendsOn && relation === 'PENDING_OUT') a.push('cancel_request');
  if (relation === 'FRIENDS' && chatOn) a.push('message');
  a.push('invite_to_trip');
  if (relation === 'FRIENDS') a.push('remove_friend');
  a.push('block', 'report');
  return a;
}

module.exports = { USER_ID_RE, firstNameOf, personCard, peopleByIds, hiddenSetFor, monthOf, coverUrlOf, actionsFor, UNAVAILABLE };
