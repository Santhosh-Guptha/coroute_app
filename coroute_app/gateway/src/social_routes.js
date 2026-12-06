'use strict';
/**
 * 3.55 usernames, profiles, friends and profile pictures: HTTP routes and wiring
 * (docs/features_355/usernames_friends_profiles.md).
 *
 * attachSocial({ app, repo, auth, hub, lease, featureFlags, logger }) — once in app.js:
 *   - auth.onUserReady: every account gets a username at registration / sign-in / GET /me; a new
 *     account registered with an invite code sends the inviter a friend request.
 *   - startup backfill of usernames (leased, idempotent) and account-erase cleanup.
 *   - the public invite page GET /join/friend/:code (opens the app, else the download).
 * registerSocialRoutes({ r, repo, auth, hub, wrap, requireAdmin, flagsOf }) — authenticated router.
 *
 * Privacy rules (enforced here, tested in test/usernames_friends_355.test.js):
 *   - Another rider's profile NEVER carries phone, e-mail, medical info, emergency contacts, home or
 *     any location, guardian info, plan or payment, or the userId. Non-friends get the username and
 *     picture only; friends also the first name and ride totals (trips, km, hours, score).
 *   - A rider who blocked me is "not found" to me (same answer as an unknown username) and never gets
 *     my picture. A friend request to a rider who blocked the requester answers exactly like any
 *     unanswered request (202 REQUESTED, shown under "Sent"), so a block is never revealed. An
 *     unknown username or invite code answers 404 (usernames are public through the availability
 *     check anyway), so a typo is never reported as "sent".
 *   - 3.55 People hub: GET /users/search?q= (username prefix, 2+ characters, 10 results, 30 a
 *     minute) and GET /friends/suggestions ("People you rode with") answer username + picture +
 *     my relationship ONLY. Riders who blocked me or whom I blocked never appear; riders who
 *     turned off "Let riders find me" (user doc `discoverable: false`, default on) appear only for
 *     their exact username (which adding by username needs anyway) and are never suggested. The
 *     search never matches e-mails, phones or names: only the username key.
 */
const express = require('express');
const rateLimit = require('express-rate-limit');
const config = require('./config');
const U = require('./usernames');
const F = require('./friends');
const P = require('./people');
const A = require('./avatars');
const CV = require('./covers'); // v3.58 profile cover photo
const PS = require('./profile_share'); // v3.62 "Who sees what"
const RF = require('./friends_ride_feed'); // v3.62 Home "Pack stories"
const { ChannelsManager } = require('./nearby_channel');
const { stampEvent } = require('./push');

const FEATURE_OFF = { error: 'This feature is turned off for now.', code: 'FEATURE_OFF' };
const DAY = 86400000;

// v3.62 QA: "QA Captain" and "QA Rookie" both showed as "QA".
// v3.62 review (privacy): never a surname. The same rule as convoys.js shortNameOf and the app's StatusText: a first
// word without letters gives the next word ("" when none); an initial ("K", "K.") gives the next word
// ("K. Srinivas Rao" -> "Srinivas"); a first word of 1-2 letters with a next word takes that word's initial
// ("Jo Smith" -> "Jo S.", "QA Rookie" -> "QA R."); else the first word. At most 20 characters, "Rider" when empty.
const lettersOf = (w) => w.replace(/[^\p{L}\p{N}]/gu, '');
const firstNameOf = (name) => {
  const words = String(name || '').trim().split(/\s+/).filter(Boolean).map((w) => w.replace(/[^\p{L}\p{N}' .-]/gu, ''));
  if (!words.length) return 'Rider';
  const first = words[0];
  const next = words.length > 1 && lettersOf(words[1]) ? words[1] : null;
  const letters = Array.from(lettersOf(first)).length;
  let out = first;
  if (letters === 0) out = next || '';
  else if ((letters === 1 || first.endsWith('.')) && next) out = next;
  else if (letters <= 2 && next) out = `${first} ${Array.from(lettersOf(next))[0]}.`;
  return out.slice(0, 20).trim() || 'Rider';
};
const round1 = (n) => Math.round(n * 10) / 10;

// ------------------------------------------------------------------ ride totals
const statsCache = new Map(); // userId -> { at, stats }
const STATS_TTL_MS = 2 * 60000;
// v3.62 Home "Pack stories": GET /me/friends/rides/feed per caller (userId -> { at, items }).
const feedCache = new Map();
const FEED_TTL_MS = 60000;

/**
 * Ride totals from the stored trips (summary records are kept forever): one ride per group (the
 * server-built trip wins over a phone's copy of the same ride), solo trips as they are.
 */
function rideTotals(trips) {
  const byGroup = new Map();
  const solo = [];
  for (const t of trips || []) {
    if (!t || typeof t !== 'object') continue;
    if (!t.groupId) { solo.push(t); continue; }
    const cur = byGroup.get(t.groupId);
    const better = !cur || (t.source === 'server' && cur.source !== 'server')
      || (t.source === cur.source && (Number(t.totalDistanceKm) || 0) > (Number(cur.totalDistanceKm) || 0));
    if (better) byGroup.set(t.groupId, t);
  }
  const rides = [...byGroup.values(), ...solo];
  let km = 0, ms = 0, longest = 0, largest = 0;
  for (const t of rides) {
    const d = Math.max(0, Math.min(5000, Number(t.totalDistanceKm) || 0));
    km += d;
    longest = Math.max(longest, d);
    const moving = Number(t.movingMs) || 0;
    const span = Math.max(0, (Number(t.endTimeEpochMs) || 0) - (Number(t.startTimeEpochMs) || 0));
    ms += Math.min(48 * 3600000, moving > 0 ? moving : span);
    largest = Math.max(largest, Math.min(1000, Math.round(Number(t.riderCount) || (t.groupId ? 0 : 1))));
  }
  return {
    trips: rides.length, totalKm: round1(km), ridingHours: round1(ms / 3600000),
    longestTripKm: round1(longest), largestGroup: largest,
  };
}

/**
 * v3.62 QA: one source of truth for a rider's ride count and km. The profile counted only the stored trip records
 * while Road cred counts its own ride records (verified km, finished rides): the own header said 60 rides / 6,313 km,
 * Home "Your miles" 1 ride / 3 km and the public profile 3 rides / 3 km for the same rider. Both count the same rides,
 * so each total is the larger of the two (never their sum). Pure.
 */
function withRoadCredTotals(stats, counters) {
  if (!counters || typeof counters !== 'object') return stats;
  const rides = Math.max(0, Math.floor(Number(counters.rides) || 0));
  const km = Math.max(0, Number(counters.km) || 0);
  // v3.62 QA6: `partial` = the Road cred counters know more rides / km than the stored trips, so the details built from
  // the stored trips (longest ride, hours, average) would mislead ("3 km longest, 0 h" beside 60 rides / 6,314 km).
  const partial = rides > stats.trips || km > stats.totalKm + 1;
  return { ...stats, trips: Math.max(stats.trips, rides), totalKm: round1(Math.max(stats.totalKm, km)), ...(partial ? { partial: true } : {}) };
}

/** The Road cred counters kept on the rider's doc (null when none or unreadable; never builds or writes one). */
async function roadCredCountersOf(repo, userId) {
  const soda = repo && repo.soda;
  if (!soda || typeof soda.findOne !== 'function') return null;
  try {
    const row = await soda.findOne(require('./road_cred').COLL.riders, { userId: String(userId) });
    return row && row.value && row.value.counters ? row.value.counters : null;
  } catch {
    return null;
  }
}

/** v3.62 QA6: the stats as the rider's own screens get them: the internal `partial` flag left out. */
function ownStats(stats) {
  const { partial, ...rest } = stats || {}; // eslint-disable-line no-unused-vars
  return rest;
}

async function rideStatsOf(repo, userId, { fresh = false } = {}) {
  const c = statsCache.get(userId);
  if (!fresh && c && Date.now() - c.at < STATS_TTL_MS) return c.stats;
  const trips = await repo.listTripsForUser(userId, 1000).catch(() => []);
  const stats = withRoadCredTotals(rideTotals(trips), await roadCredCountersOf(repo, userId));
  statsCache.set(userId, { at: Date.now(), stats });
  if (statsCache.size > 5000) statsCache.delete(statsCache.keys().next().value);
  return stats;
}

const IST_MS = 5.5 * 3600000;
const monthKeyOf = (ms) => new Date(ms + IST_MS).toISOString().slice(0, 7);

/**
 * v3.62 ride details a FRIEND may see (each behind the rider's own switch): the ride list (name, km, date: never a
 * place, a track, a shape or a speed; commutes are left out, they would show home and work), the last ride, the
 * average ride and km per month for the last 6 months. Same one-ride-per-group rule as rideTotals.
 */
function rideDetail(trips, now = Date.now()) {
  const byGroup = new Map();
  const solo = [];
  for (const t of trips || []) {
    if (!t || typeof t !== 'object') continue;
    if (!t.groupId) { solo.push(t); continue; }
    const cur = byGroup.get(t.groupId);
    if (!cur || (Number(t.totalDistanceKm) || 0) > (Number(cur.totalDistanceKm) || 0)) byGroup.set(t.groupId, t);
  }
  const rides = [...byGroup.values(), ...solo]
    .map((t) => ({
      name: String(t.tripName || '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 40),
      km: round1(Math.max(0, Math.min(5000, Number(t.totalDistanceKm) || 0))),
      endedAt: Number(t.endTimeEpochMs) || Number(t.startTimeEpochMs) || 0,
      commute: String(t.rideKind || '') === 'commute',
    }))
    .sort((a, b) => b.endedAt - a.endedAt);
  const shown = rides.filter((r) => !r.commute).map(({ commute, ...r }) => r); // eslint-disable-line no-unused-vars
  const months = [];
  const d = new Date(now + IST_MS);
  for (let i = 5; i >= 0; i--) months.push(new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() - i, 1)).toISOString().slice(0, 7));
  const kmBy = new Map(months.map((m) => [m, 0]));
  for (const r of rides) {
    if (!r.endedAt) continue;
    const m = monthKeyOf(r.endedAt);
    if (kmBy.has(m)) kmBy.set(m, kmBy.get(m) + r.km);
  }
  const total = rides.reduce((a, r) => a + r.km, 0);
  return {
    recent: shown.slice(0, 9),
    last: shown.length ? { km: shown[0].km, endedAt: shown[0].endedAt } : null,
    avgTripKm: rides.length ? round1(total / rides.length) : 0,
    monthly: months.map((m) => ({ month: m, km: round1(kmBy.get(m)) })),
  };
}

/** The stored rider score (scoring module's collection), or null. Read-only. */
async function storedScoreOf(repo, userId) {
  try {
    const coll = (() => { try { return require('./rider_score').COLLECTION; } catch { return 'rider_scores'; } })();
    const r = await repo.soda.findOne(coll, { userId });
    const v = r && r.value;
    if (!v || typeof v.score !== 'number' || v.eligible === false) return null;
    return { score: Math.round(v.score), level: typeof v.level === 'string' ? v.level : null };
  } catch { return null; }
}

// ------------------------------------------------------------------ views
function avatarOf(u, flagsOf) {
  const fl = flagsOf ? flagsOf() : null;
  if (fl && !fl.isOn('profilePhotos')) return null;
  return A.avatarUrlOf(u && u.avatarId);
}

/** v3.58: the public cover photo URL (same switch as profile pictures), or null. */
function coverOf(u, flagsOf) {
  const fl = flagsOf ? flagsOf() : null;
  if (fl && !fl.isOn('profilePhotos')) return null;
  return CV.coverUrlOf(u && u.coverId);
}

/** Small public card (lists, non-friends): username + picture only. */
function cardOf(u, flagsOf) {
  return { username: u.username || '', avatarUrl: avatarOf(u, flagsOf) };
}

function inviteLinkOf(code) {
  const origin = config.publicOrigin || config.linkOrigin;
  return `${origin.replace(/\/+$/, '')}/join/friend/${code}`;
}
/**
 * The username prefix a search box sent (GET /users/search?q=), as the stored lowercase key, or
 * null when it cannot match a username (fewer than 2 characters after a leading "@", or characters
 * a username never has, such as "@" inside an e-mail, "+" or spaces in a phone number).
 */
function searchKeyOf(raw) {
  const k = String(raw == null ? '' : raw).trim().replace(/^@+/, '').trim().toLowerCase();
  return /^[a-z0-9_]{2,20}$/.test(k) ? k : null;
}
const SEARCH_MAX = 10;
const SUGGEST_MAX = 10;
const SUGGEST_WINDOW_MS = 180 * DAY;

const shareTextOf = (username, code) =>
  `Ride with me on CoRoute! Add me as a friend: ${username} (invite code ${code}). ${inviteLinkOf(code)}`;

// ------------------------------------------------------------------ wiring
function attachSocial({ app, repo, auth, hub = null, lease = null, featureFlags = null, logger = console, site = null, pageVars = null }) {
  const soda = repo.soda;
  const flagOn = (id) => !featureFlags || featureFlags.isOn(id);

  auth.onUserReady = async (user, ctx = {}) => {
    const u = await U.ensureUsername(repo, user);
    if (ctx.created && ctx.inviteCode && flagOn('friends')) {
      try {
        const inviterId = await F.userIdByInviteCode(soda, ctx.inviteCode);
        if (inviterId && inviterId !== u.userId) {
          const out = await F.sendRequest(soda, u.userId, inviterId, { via: 'invite' });
          if (out.created && !out.edge.shadow && hub) {
            const ev = stampEvent({ type: 'FRIEND_REQUEST', requestId: out.edge.requestId, username: u.username, via: 'invite' });
            const delivered = hub.sendToUser(inviterId, ev) || 0;
            if (hub.push) hub.push.onSocketEvent(inviterId, ev, { delivered }).catch(() => {});
          }
        }
      } catch (e) { logger.warn?.(`[friends] invite request not sent: ${e.message}`); }
    }
    return u;
  };

  // Account erase: usernames, friend edges, blocks, invite codes and pictures go with the account.
  const cascade = repo.deleteUserCascade.bind(repo);
  repo.deleteUserCascade = async (user, opts) => {
    const out = await cascade(user, opts);
    const uid = user && user.userId;
    if (uid) {
      await U.forgetUsernames(repo, uid).catch(() => {});
      await F.forgetFriends(soda, uid).catch(() => {});
      await A.forgetAvatars(soda, uid).catch(() => {});
      await CV.forgetCovers(soda, uid).catch(() => {});
      // v3.64 rider reports made by or about the erased account.
      await soda.removeWhere('user_reports', { reporterId: uid }).catch(() => {});
      await soda.removeWhere('user_reports', { targetId: uid }).catch(() => {});
      statsCache.delete(uid);
    }
    return out;
  };

  // Usernames for every older account (idempotent; leased so two nodes do not both scan).
  const run = () => U.backfillUsernames(repo, { logger });
  const started = lease && typeof lease.once === 'function' ? lease.once('username-backfill', run) : run();
  Promise.resolve(started).catch((e) => logger.warn?.(`[usernames] backfill failed: ${e.message}`));

  // Invite link: https://<site>/join/friend/<CODE> (Android App Links cover /join/). Opens the app
  // (coroute://join/friend/<CODE>), else offers the download. Never says whose code it is.
  const pageLimiter = rateLimit({ windowMs: 60 * 1000, limit: 60, standardHeaders: 'draft-7', legacyHeaders: false });
  if (app) {
    app.get('/join/friend/:code', pageLimiter, (req, res) => {
      const code = F.normaliseInvite(req.params.code);
      if (!F.isInviteCode(code)) return res.redirect(302, '/');
      res.type('html').set('Cache-Control', 'no-store').set('X-Robots-Tag', 'noindex').set('Referrer-Policy', 'no-referrer')
        // The website design (shared header / footer partials, site.css) when the page is loaded; the
        // built-in plain page otherwise.
        .send(site && site.has('join_friend.html')
          ? site.render('join_friend.html', (() => {
            // v3.63 rich invite card: a generic friend card (never says whose code it is).
            const v = { ...(pageVars ? pageVars(req) : {}), __CODE__: code };
            const IC = require('./invite_cards');
            v.__OG_TAGS__ = IC.ogTags(IC.inviteMeta('friend', null, v.__ORIGIN__ || require('./domains').requestOrigin(require('./config'), req), `/join/friend/${code}`, {
              assetHash: site.assetHash,
              dynamic: !!(featureFlags && featureFlags.isOn('dynamicOgImages')),
            }));
            return v;
          })())
          : friendInvitePage(code));
    });
  }
}

function friendInvitePage(code) {
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
    + '<meta name="robots" content="noindex"><title>Friend invite | CoRoute</title><link rel="stylesheet" href="/assets/site.css">'
    + '<style>main{max-width:34rem;margin:0 auto;padding:32px 16px;text-align:center;font-family:system-ui,sans-serif}'
    + '.code{font-size:2.4rem;font-weight:700;letter-spacing:.14em;margin:16px 0;overflow-wrap:anywhere}'
    + '.btn{display:block;margin:12px auto;max-width:320px;padding:14px 20px;border:2px solid currentColor;border-radius:12px;text-decoration:none;font-weight:700}</style>'
    + '</head><body><main><h1>You have a friend invite</h1>'
    + '<p>Open CoRoute to add your riding friend. New to CoRoute? Install it and enter this invite code when you sign up.</p>'
    + `<p class="code" aria-label="Invite code">${code}</p>`
    + `<a class="btn" href="coroute://join/friend/${code}">Open in CoRoute</a>`
    + '<a class="btn" href="/download">Get CoRoute</a></main></body></html>';
}

// ------------------------------------------------------------------ routes
function registerSocialRoutes({ r, repo, auth, hub = null, wrap, requireAdmin, flagsOf = () => null }) {
  const soda = repo.soda;
  const perUser = (req) => req.user?.userId || req.ip;
  const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
  const availabilityLimiter = limiter(60 * 1000, 30, 'Too many checks. Wait a minute.');
  const usernameWriteLimiter = limiter(60 * 60 * 1000, 10, 'Too many attempts. Try again later.');
  const requestLimiter = limiter(DAY, 20, 'You can send up to 20 friend requests a day.');
  const friendWriteLimiter = limiter(60 * 1000, 60, 'Too many changes. Wait a minute.');
  const profileLimiter = limiter(60 * 1000, 60, 'Too many requests. Wait a minute.');
  const avatarUploadLimiter = limiter(60 * 60 * 1000, 10, 'Too many picture uploads. Try again later.');
  const avatarReadLimiter = limiter(60 * 1000, 300, 'Too many requests.');
  const searchLimiter = limiter(60 * 1000, 30, 'Too many searches. Wait a minute.');
  const isOn = (id) => { const fl = flagsOf(); return !fl || fl.isOn(id); };
  let fallbackChannels = null;
  const channelsOf = () => (hub && hub.channels) || fallbackChannels || (fallbackChannels = new ChannelsManager({
    hub,
    repo,
    soda,
    featureFlags: { isOn },
  }));
  const feature = (id) => (req, res, next) => (isOn(id) ? next() : res.status(403).set('Cache-Control', 'no-store').json({ ...FEATURE_OFF, feature: id }));
  const sendErr = (res, e) => {
    if (e instanceof U.UsernameError || e instanceof F.FriendError || e instanceof A.AvatarError) {
      return res.status(e.status).json({ error: e.message, code: e.code, ...(e.nextChangeAt ? { nextChangeAt: e.nextChangeAt } : {}) });
    }
    throw e;
  };
  const me = async (req) => {
    // Always the stored document (the session gate's cached copy may predate a change).
    const u = await repo.findUserById(req.user.userId);
    if (!u) throw Object.assign(new Error('This account no longer exists.'), { statusCode: 404 });
    return U.ensureUsername(repo, u);
  };
  const notify = (userId, payload) => {
    let delivered = 0;
    // One eventId for the socket message and the push (the app shows one notice per id).
    stampEvent(payload);
    try { if (hub) delivered = hub.sendToUser(userId, payload) || 0; } catch { /* best effort */ }
    // 3.55 push (src/push.js): a phone with the app closed still hears about it.
    try { if (hub && hub.push) hub.push.onSocketEvent(userId, payload, { delivered }).catch(() => {}); } catch { /* best effort */ }
  };

  // ---- own profile ----
  r.get('/me/profile', profileLimiter, wrap(async (req, res) => {
    const u = await me(req);
    const code = isOn('friends') ? await F.inviteCodeOf(soda, u.userId) : null;
    const last = Number(u.usernameChangedAt) || 0;
    res.set('Cache-Control', 'no-store').json({
      ok: true,
      profile: {
        username: u.username, name: u.name || '', avatarUrl: avatarOf(u, flagsOf),
        // 3.56 "Adjust picture": is the private original kept, and how it is cropped now.
        // avatarOriginalTag changes when another original is stored (a phone drops its cached copy);
        // it is the tail of the id only and gives no access to anything.
        avatarAdjustable: !!(u.avatarId && A.isOriginalId(u.avatarOriginalId)), avatarCrop: (u.avatarId && u.avatarCrop) || null,
        avatarOriginalTag: u.avatarId && A.isOriginalId(u.avatarOriginalId) ? u.avatarOriginalId.slice(-8) : null,
        // v3.58 cover photo: public URL, and whether the private original is kept (re-frame without picking again).
        coverUrl: coverOf(u, flagsOf), coverAdjustable: !!(u.coverId && CV.isOriginalId(u.coverOriginalId)), coverCrop: (u.coverId && u.coverCrop) || null,
        publicLeaderboard: u.publicLeaderboard !== false,
        discoverable: u.discoverable !== false,
        publicStats: u.publicStats !== false, // v3.64 trips / km on my public profile (older apps; v3.62: always public)
        // v3.62 profile city and bio, and "Who sees what" (src/profile_share.js): what friends see, bio to everyone.
        city: typeof u.city === 'string' ? u.city : '', bio: typeof u.bio === 'string' ? u.bio : '',
        friendsSee: PS.shareOf(u).friends, bioPublic: PS.shareOf(u).bioPublic,
        adultConfirmed: u.adultConfirmed === true,
        friendsChannelOn: u.friendsChannelOn === true,
        nearbyDisabled: u.nearbyDisabled === true,
        usernameChangedAt: last, nextUsernameChangeAt: last ? last + U.CHANGE_MS : 0,
        memberSince: Number(u.createdAt) || 0,
        inviteCode: code, inviteLink: code ? inviteLinkOf(code) : null, shareText: code ? shareTextOf(u.username, code) : null,
      },
      stats: { ...ownStats(await rideStatsOf(repo, u.userId)), memberSince: Number(u.createdAt) || 0 },
    });
  }));

  r.get('/me/stats', profileLimiter, wrap(async (req, res) => {
    const u = await me(req);
    res.set('Cache-Control', 'no-store').json({ ok: true, stats: { ...ownStats(await rideStatsOf(repo, u.userId, { fresh: req.query.fresh === '1' })), memberSince: Number(u.createdAt) || 0 } });
  }));

  r.get('/users/username-available', availabilityLimiter, wrap(async (req, res) => {
    const out = await U.usernameAvailability(repo, String(req.query.u || '').slice(0, 40), req.user.userId);
    res.set('Cache-Control', 'no-store').json({ ok: true, ...out });
  }));

  r.patch('/me/username', usernameWriteLimiter, wrap(async (req, res) => {
    const u = await me(req);
    try {
      const out = await U.changeUsername(repo, u, req.body?.username);
      auth.gate?.invalidate?.(u.userId);
      res.json({ ok: true, username: out.username, usernameChangedAt: out.usernameChangedAt || 0, nextUsernameChangeAt: out.usernameChangedAt ? out.usernameChangedAt + U.CHANGE_MS : 0 });
    } catch (e) { sendErr(res, e); }
  }));

  // publicLeaderboard (website leaderboards) and/or discoverable (search by username prefix and
  // "People you rode with"); both default on. v3.62 "Who sees what" (src/profile_share.js): friendsSee (what friends
  // see, each item on or off; a partial body is merged) and bioPublic ("Show bio to everyone").
  r.patch('/me/privacy', friendWriteLimiter, wrap(async (req, res) => {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const patch = {};
    for (const f of ['publicLeaderboard', 'discoverable', 'bioPublic']) {
      if (body[f] === undefined) continue;
      if (typeof body[f] !== 'boolean') return res.status(400).json({ error: `${f} must be on or off.`, code: 'BAD_REQUEST' });
      patch[f] = body[f];
    }
    const u = await me(req);
    if (body.friendsSee !== undefined) {
      const out = PS.cleanFriendsSee(body.friendsSee, PS.shareOf(u).friends);
      if (!out.ok) return res.status(400).json({ error: out.error, code: out.code });
      patch.friendsSee = out.friends;
    }
    if (!Object.keys(patch).length) return res.status(400).json({ error: 'publicLeaderboard must be on or off.', code: 'BAD_REQUEST' });
    await repo.updateUser(u.key, patch);
    auth.gate?.invalidate?.(u.userId);
    const share = PS.shareOf({ ...u, ...patch });
    res.json({
      ok: true, publicLeaderboard: patch.publicLeaderboard ?? u.publicLeaderboard !== false, discoverable: patch.discoverable ?? u.discoverable !== false,
      friendsSee: share.friends, bioPublic: share.bioPublic,
    });
  }));

  // ---- profile pictures ----
  const rawAvatar = express.raw({ type: () => true, limit: A.MAX_BYTES });
  r.post('/me/avatar', feature('profilePhotos'), avatarUploadLimiter, (req, res, next) => {
    if (req.is('application/json') || req.is('multipart/form-data')) {
      return res.status(415).json({ error: 'Send the picture bytes as image/jpeg, image/png or image/webp.', code: 'UNSUPPORTED_PHOTO' });
    }
    rawAvatar(req, res, (err) => {
      if (!err) return next();
      if (err.type === 'entity.too.large') return res.status(413).json({ error: 'This picture is too large (up to 2 MB).', code: 'PHOTO_TOO_LARGE' });
      return res.status(400).json({ error: 'The picture did not arrive complete. Please try again.', code: 'NO_PHOTO' });
    });
  }, wrap(async (req, res) => {
    const u = await me(req);
    try {
      const out = await A.saveAvatar(repo, u, req.body);
      auth.gate?.invalidate?.(u.userId);
      res.status(201).json({ ok: true, avatarUrl: out.avatarUrl });
    } catch (e) { sendErr(res, e); }
  }));

  // 3.56 "Adjust picture" (src/avatars.js): private original + crop numbers.
  const rawBody = (limit, mb) => {
    const parse = express.raw({ type: () => true, limit });
    return (req, res, next) => {
      if (req.is('application/json') || req.is('multipart/form-data')) {
        return res.status(415).json({ error: 'Send the picture bytes as image/jpeg, image/png or image/webp.', code: 'UNSUPPORTED_PHOTO' });
      }
      parse(req, res, (err) => {
        if (!err) return next();
        if (err.type === 'entity.too.large') return res.status(413).json({ error: `This picture is too large (up to ${mb} MB).`, code: 'PHOTO_TOO_LARGE' });
        return res.status(400).json({ error: 'The picture did not arrive complete. Please try again.', code: 'NO_PHOTO' });
      });
    };
  };
  const avatarAdjustLimiter = limiter(60 * 60 * 1000, 30, 'Too many picture changes. Try again later.');
  const noStore = (res) => res.set('Cache-Control', 'no-store');

  r.post('/me/avatar/original', feature('profilePhotos'), avatarUploadLimiter, rawBody(A.ORIGINAL_MAX_BYTES, 2), wrap(async (req, res) => {
    const u = await me(req);
    try {
      const out = await A.saveOriginal(repo, u, req.body);
      noStore(res).status(201).json({ ok: true, originalId: out.originalId, width: out.width, height: out.height });
    } catch (e) { sendErr(res, e); }
  }));

  // Body: the cropped picture. Crop numbers in ?cx=&cy=&zoom=&rot= ; ?original=<id> for a new picture.
  r.post('/me/avatar/crop', feature('profilePhotos'), avatarAdjustLimiter, rawBody(A.MAX_BYTES, 2), wrap(async (req, res) => {
    const u = await me(req);
    try {
      const q = req.query || {};
      const original = typeof q.original === 'string' && q.original ? q.original : null;
      if (original && !A.isOriginalId(original)) throw new A.AvatarError(409, 'Choose the picture again to adjust it.', 'NO_ORIGINAL');
      const out = await A.saveCrop(repo, u, req.body, { crop: { cx: q.cx, cy: q.cy, zoom: q.zoom, rot: q.rot }, originalId: original });
      auth.gate?.invalidate?.(u.userId);
      noStore(res).status(201).json({ ok: true, avatarUrl: out.avatarUrl, avatarAdjustable: true, avatarCrop: out.crop });
    } catch (e) { sendErr(res, e); }
  }));

  // Owner only: there is no id in the path, the picture is always the caller's own.
  r.get('/me/avatar/original', feature('profilePhotos'), avatarReadLimiter, wrap(async (req, res) => {
    const found = await A.readOriginal(repo, req.user.userId);
    if (!found) return noStore(res).status(404).json({ error: 'There is no original picture to adjust.', code: 'NO_ORIGINAL' });
    noStore(res).set('Content-Type', found.mime).set('Content-Disposition', 'inline').set('X-Content-Type-Options', 'nosniff')
      .set('X-Robots-Tag', 'noindex').set('X-Avatar-Crop', JSON.stringify(found.crop || null)).send(found.data);
  }));

  r.delete('/me/avatar', friendWriteLimiter, wrap(async (req, res) => {
    const removed = await A.removeAvatar(repo, req.user.userId);
    auth.gate?.invalidate?.(req.user.userId);
    res.json({ ok: true, removed });
  }));

  r.get('/avatars/:avatarId', feature('profilePhotos'), avatarReadLimiter, wrap(async (req, res) => {
    const found = await A.readAvatar(soda, String(req.params.avatarId || ''));
    const admin = req.user.role === 'MASTER_ADMIN';
    if (!found || (!admin && await F.hasBlocked(soda, found.userId, req.user.userId))) {
      return res.status(404).set('Cache-Control', 'no-store').json({ error: 'Not found' });
    }
    res.set('Cache-Control', 'private, max-age=86400, immutable').set('Content-Type', found.mime)
      .set('Content-Disposition', 'inline').set('X-Content-Type-Options', 'nosniff').set('X-Robots-Tag', 'noindex').send(found.data);
  }));

  // ---- v3.58 cover photo (src/covers.js): private original + public wide cover, same pipeline as the avatar ----
  r.post('/me/cover/original', feature('profilePhotos'), avatarUploadLimiter, rawBody(CV.MAX_BYTES, 2), wrap(async (req, res) => {
    const u = await me(req);
    try {
      const out = await CV.saveOriginal(repo, u, req.body);
      noStore(res).status(201).json({ ok: true, originalId: out.originalId, width: out.width, height: out.height });
    } catch (e) { sendErr(res, e); }
  }));
  // Body: the cropped wide cover. ?original=<id> (from /me/cover/original) keeps that original; ?cx=&cy=&zoom=&rot= its framing.
  r.post('/me/cover', feature('profilePhotos'), avatarAdjustLimiter, rawBody(CV.MAX_BYTES, 2), wrap(async (req, res) => {
    const u = await me(req);
    try {
      const q = req.query || {};
      const original = typeof q.original === 'string' && q.original ? q.original : null;
      const crop = q.cx !== undefined ? { cx: q.cx, cy: q.cy, zoom: q.zoom, rot: q.rot } : null;
      const out = await CV.saveCover(repo, u, req.body, { originalId: original, crop });
      noStore(res).status(201).json({ ok: true, coverUrl: out.coverUrl, coverAdjustable: out.hasOriginal, coverCrop: out.crop });
    } catch (e) { sendErr(res, e); }
  }));
  // Owner only: no id in the path.
  r.get('/me/cover/original', feature('profilePhotos'), avatarReadLimiter, wrap(async (req, res) => {
    const found = await CV.readOriginal(repo, req.user.userId);
    if (!found) return noStore(res).status(404).json({ error: 'There is no original cover to adjust.', code: 'NO_ORIGINAL' });
    noStore(res).set('Content-Type', found.mime).set('Content-Disposition', 'inline').set('X-Content-Type-Options', 'nosniff')
      .set('X-Robots-Tag', 'noindex').set('X-Cover-Crop', JSON.stringify(found.crop || null)).send(found.data);
  }));
  r.delete('/me/cover', friendWriteLimiter, wrap(async (req, res) => {
    const removed = await CV.removeCover(repo, req.user.userId);
    res.json({ ok: true, removed });
  }));
  r.get('/covers/:coverId', feature('profilePhotos'), avatarReadLimiter, wrap(async (req, res) => {
    const found = await CV.readCover(soda, String(req.params.coverId || ''));
    const admin = req.user.role === 'MASTER_ADMIN';
    if (!found || (!admin && await F.hasBlocked(soda, found.userId, req.user.userId))) {
      return res.status(404).set('Cache-Control', 'no-store').json({ error: 'Not found' });
    }
    res.set('Cache-Control', 'private, max-age=86400, immutable').set('Content-Type', found.mime)
      .set('Content-Disposition', 'inline').set('X-Content-Type-Options', 'nosniff').set('X-Robots-Tag', 'noindex').send(found.data);
  }));

  // ---- other riders ----
  /** Target user doc for :username, or null when unknown OR when the target blocked the viewer. */
  const visibleTarget = async (req, raw) => {
    const t = await U.findUserByUsername(repo, raw);
    if (!t || t.status === 'BLOCKED') return null;
    if (t.userId !== req.user.userId && await F.hasBlocked(soda, t.userId, req.user.userId)) return null;
    return t;
  };

  /**
   * v3.64 profiles everywhere (src/people.js): the public profile of `t` as the viewer sees it. Everyone signed in
   * and not blocked: username, first name, picture, cover, member since, crews in common, mutual friends.
   * v3.62 "Who sees what" (src/profile_share.js): trips, km and city always; the bio unless "Show bio to everyone"
   * is off (then friends); friends (and self) get each friends item the rider left on: ride stats (hours, longest,
   * average, km per month), the ride list, the last ride, garage, clubs, rider score. `visible` says which items this
   * viewer gets (a stranger: none of the friends items, whatever the switches say). Never a place, a track, a speed,
   * phone, e-mail or medical. Blocked by me: a bare card.
   */
  const publicProfile = async (req, t) => {
    const uid = req.user.userId;
    const self = t.userId === uid;
    const blockedByMe = !self && await F.hasBlocked(soda, uid, t.userId);
    const relation = self ? 'SELF' : blockedByMe ? 'BLOCKED' : await F.relationOf(soda, uid, t.userId);
    const fl = flagsOf();
    const photosOn = !fl || fl.isOn('profilePhotos');
    const profile = { ...cardOf(t, flagsOf), relation, actions: P.actionsFor(relation, { friendsOn: isOn('friends'), chatOn: isOn('friendChat') }) };
    if (blockedByMe) return { ...profile, avatarUrl: null };
    const friendsView = self || (relation === 'FRIENDS' && isOn('friends'));
    Object.assign(profile, {
      displayName: firstNameOf(t.name),
      coverUrl: P.coverUrlOf(t, photosOn),
      memberSince: P.monthOf(t.createdAt),
      publicStats: true, // v3.62: ride totals are always public (older apps read this)
      city: typeof t.city === 'string' ? t.city : '',
    });
    const vis = PS.visibleTo(t, { self, friend: friendsView });
    profile.visible = vis;
    if (vis.bio && typeof t.bio === 'string' && t.bio) profile.bio = t.bio;
    // Crews in common (names only, at most 3) and mutual friends (count), never for myself.
    if (!self) {
      try {
        const CR = require('./crews');
        const [a, b] = await Promise.all([CR.membershipsOf(soda, uid), CR.membershipsOf(soda, t.userId)]);
        const theirs = new Set(b.map((m) => m.crewId));
        const common = [...new Set(a.map((m) => m.crewId).filter((c) => theirs.has(c)))];
        const names = [];
        for (const c of common.slice(0, 3)) {
          const crew = await CR.getCrew(soda, c).catch(() => null);
          if (crew && crew.name) names.push({ crewId: crew.crewId, name: String(crew.name).slice(0, 40) });
        }
        profile.crewsInCommon = { count: common.length, crews: names };
      } catch { profile.crewsInCommon = { count: 0, crews: [] }; }
      if (isOn('friends')) {
        try {
          const [mine, theirs] = await Promise.all([F.listFor(soda, uid), F.listFor(soda, t.userId)]);
          const other = (e, me) => (e.a === me ? e.b : e.a);
          const theirSet = new Set(theirs.friends.map((e) => other(e, t.userId)));
          profile.mutualFriends = mine.friends.map((e) => other(e, uid)).filter((x) => theirSet.has(x)).length;
        } catch { profile.mutualFriends = 0; }
      }
    }
    const s = await rideStatsOf(repo, t.userId);
    profile.stats = { trips: s.trips, totalKm: s.totalKm };
    const detail = vis.rideStats || vis.rideList || vis.lastRide ? rideDetail(await repo.listTripsForUser(t.userId, 1000).catch(() => [])) : null;
    // v3.62 QA6: when the stored trips are only part of the rider's rides (s.partial), the average comes from the totals
    // and the longest ride / hours (known only from those trips) are left out instead of showing "3 km" / "0 h".
    if (vis.rideStats) {
      Object.assign(profile.stats, s.partial
        ? { avgTripKm: s.trips ? round1(s.totalKm / s.trips) : 0, monthly: detail.monthly }
        : { ridingHours: s.ridingHours, longestTripKm: s.longestTripKm, avgTripKm: detail.avgTripKm, monthly: detail.monthly });
    }
    if (vis.riderScore) {
      const score = await storedScoreOf(repo, t.userId);
      Object.assign(profile.stats, { score: score ? score.score : null, level: score ? score.level : null });
    }
    if (vis.rideList) profile.rides = detail.recent;
    if (vis.lastRide) profile.lastRide = detail.last;
    if (vis.garage) {
      // The bike summary only (model, engine size, type): never the registration number.
      const model = typeof t.bikeModel === 'string' ? t.bikeModel.trim().slice(0, 60) : '';
      profile.garage = model ? [{ model, cc: Number(t.bikeCc) || 0, type: typeof t.bikeType === 'string' ? t.bikeType : '' }] : [];
    }
    if (vis.clubs) {
      try {
        const CR = require('./crews');
        const clubs = [];
        for (const m of (await CR.membershipsOf(soda, t.userId)).slice(0, 30)) {
          const crew = await CR.getCrew(soda, m.crewId).catch(() => null);
          // Public clubs only: a private club's name is its members' business.
          if (crew && crew.name && CR.visibilityOf(crew) === 'public') clubs.push({ crewId: crew.crewId, name: String(crew.name).slice(0, 40) });
          if (clubs.length >= 12) break;
        }
        profile.clubs = clubs;
      } catch { profile.clubs = []; }
    }
    return profile;
  };

  r.get('/users/:username/profile', profileLimiter, wrap(async (req, res) => {
    const t = await visibleTarget(req, String(req.params.username || ''));
    if (!t) return res.status(404).set('Cache-Control', 'no-store').json({ error: 'Rider not found.', code: 'NOT_FOUND' });
    res.set('Cache-Control', 'private, no-store').json({ ok: true, profile: await publicProfile(req, t) });
  }));

  /**
   * v3.64: the same profile by user id, for screens that know riders by id (ride roster, trip plan, crew, chat).
   * Ids are readable, so a shared context is required: friends / a request between us, or ?group= / ?trip= / ?crew=
   * that both riders belong to. Anything else (and blocks either way) is 404.
   */
  r.get('/users/id/:userId/profile', profileLimiter, wrap(async (req, res) => {
    const nf = () => res.status(404).set('Cache-Control', 'no-store').json({ error: 'Rider not found.', code: 'NOT_FOUND' });
    const id = String(req.params.userId || '');
    const uid = req.user.userId;
    if (!P.USER_ID_RE.test(id)) return nf();
    const raw = await repo.findUserById(id);
    if (!raw || raw.status === 'BLOCKED') return nf();
    if (id !== uid && await F.hasBlocked(soda, id, uid)) return nf();
    let shared = id === uid || req.user.role === 'MASTER_ADMIN' || await F.relationOf(soda, uid, id) !== 'NONE' || await F.hasBlocked(soda, uid, id);
    const q = req.query || {};
    if (!shared && typeof q.group === 'string' && q.group) {
      const meta = await repo.getConvoyMeta(q.group).catch(() => null);
      shared = !!(meta && meta.members && meta.members[uid] && meta.members[id]);
    }
    if (!shared && typeof q.trip === 'string' && /^TRP-[A-Z0-9]{4,16}$/.test(q.trip)) {
      const [a, b] = await Promise.all([
        soda.findOne('trip_plan_members', { tripId: q.trip, userId: uid }).catch(() => null),
        soda.findOne('trip_plan_members', { tripId: q.trip, userId: id }).catch(() => null),
      ]);
      shared = !!(a && b);
    }
    if (!shared && typeof q.crew === 'string' && q.crew) {
      const CR = require('./crews');
      const [a, b] = await Promise.all([CR.memberOf(soda, q.crew, uid).catch(() => null), CR.memberOf(soda, q.crew, id).catch(() => null)]);
      shared = !!(a && b);
    }
    if (!shared) return nf();
    const t = raw.username ? raw : await U.ensureUsername(repo, raw).catch(() => raw);
    res.set('Cache-Control', 'private, no-store').json({ ok: true, profile: await publicProfile(req, t) });
  }));

  // v3.64: report a rider (abuse, fake profile, unsafe riding, spam, other). Stored for admin review; the rider is not told.
  const reportLimiter = limiter(DAY, 10, 'You can send up to 10 reports a day.');
  let reportStoreReady = false;
  const ensureReportStore = async () => {
    if (reportStoreReady) return;
    await soda.ensureCollection('user_reports');
    await soda.ensureIndex('user_reports', { name: 'user_reports_key_ix', unique: false, fields: [{ path: 'reportKey' }] }).catch(() => {});
    await soda.ensureIndex('user_reports', { name: 'user_reports_status_ix', unique: false, fields: [{ path: 'status' }] }).catch(() => {});
    reportStoreReady = true;
  };
  const REPORT_REASONS = ['abuse', 'fake_profile', 'unsafe_riding', 'spam', 'inappropriate_photo', 'other'];
  r.post('/users/:username/report', reportLimiter, wrap(async (req, res) => {
    const t = await visibleTarget(req, String(req.params.username || ''));
    if (!t || t.userId === req.user.userId) return res.status(404).json({ error: 'Rider not found.', code: 'NOT_FOUND' });
    const reason = String((req.body && req.body.reason) || '');
    if (!REPORT_REASONS.includes(reason)) return res.status(400).json({ error: 'Pick a reason.', code: 'BAD_REASON', reasons: REPORT_REASONS });
    const note = String((req.body && req.body.note) || '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 300);
    const now = Date.now();
    await ensureReportStore();
    const reportKey = `${req.user.userId}|${t.userId}|${reason}`;
    const prev = await soda.findOne('user_reports', { reportKey }).catch(() => null);
    if (prev && now - (Number(prev.value.createdAt) || 0) < DAY) return res.json({ ok: true, duplicate: true });
    await soda.insert('user_reports', { reportKey, reporterId: req.user.userId, targetId: t.userId, reason, note, status: 'OPEN', createdAt: now });
    res.status(201).json({ ok: true });
  }));
  r.get('/admin/user-reports', requireAdmin, wrap(async (req, res) => {
    await ensureReportStore();
    const rows = await soda.query('user_reports', req.query.status === 'all' ? {} : { status: 'OPEN' }, { limit: 200 }).catch(() => []);
    const list = rows.map((x) => x.value).filter((x) => req.query.status === 'all' || x.status === 'OPEN')
      .sort((a, b) => b.createdAt - a.createdAt).map(({ reportKey, ...v }) => v);
    res.set('Cache-Control', 'no-store').json({ ok: true, reports: list });
  }));

  // Phase 1 Talk build 3: Friends & Nearby channel preferences, 18+ confirmation, moderation
  r.post('/me/nearby/adult', friendWriteLimiter, feature('nearbyChannel'), wrap(async (req, res) => {
    const u = await me(req);
    const out = await channelsOf().confirmAdult(u, req.body && req.body.confirmed === true);
    if (!out.ok) return res.status(out.status || 400).json({ error: out.message, code: out.code });
    auth.gate?.invalidate?.(u.userId);
    res.set('Cache-Control', 'no-store').json(out);
  }));
  r.put('/me/friends-channel', friendWriteLimiter, wrap(async (req, res) => {
    if (typeof (req.body && req.body.enabled) !== 'boolean') {
      return res.status(400).json({ error: 'enabled must be on or off.', code: 'BAD_REQUEST' });
    }
    if (req.body.enabled && !isOn('friendsChannel')) {
      return res.status(403).set('Cache-Control', 'no-store').json({ ...FEATURE_OFF, feature: 'friendsChannel' });
    }
    const u = await me(req);
    const out = await channelsOf().setFriendsOptIn(u, req.body.enabled);
    auth.gate?.invalidate?.(u.userId);
    res.set('Cache-Control', 'no-store').json(out);
  }));
  r.post('/nearby/report', reportLimiter, feature('nearbyChannel'), wrap(async (req, res) => {
    const out = await channelsOf().reportNearbyRider({
      reporterId: req.user.userId,
      targetUserId: String((req.body && req.body.targetUserId) || ''),
      reason: req.body && req.body.reason,
      note: req.body && req.body.note,
      blockAlso: !req.body || req.body.block !== false,
    });
    if (!out.ok) return res.status(out.status || 400).json({ error: out.message, code: out.code });
    res.status(201).set('Cache-Control', 'no-store').json(out);
  }));
  r.get('/admin/nearby-disabled', requireAdmin, wrap(async (req, res) => {
    const users = await channelsOf().listDisabledNearby();
    res.set('Cache-Control', 'no-store').json({ ok: true, users });
  }));
  r.post('/admin/nearby-disabled/:userId/restore', requireAdmin, wrap(async (req, res) => {
    const out = await channelsOf().restoreNearbyAccount(String(req.params.userId || ''), {
      by: req.user?.email || req.user?.userId || 'admin',
    });
    if (!out.ok) return res.status(out.status || 400).json({ error: out.message, code: out.code });
    auth.gate?.invalidate?.(out.userId);
    res.set('Cache-Control', 'no-store').json(out);
  }));

  // v3.64: "Show my ride totals to everyone" (trips and km on my public profile; friends always see them).
  // v3.62 "Who sees what": ride totals are always public now. Older apps still save this (200); it is kept on the
  // account but no longer hides anything.
  r.patch('/me/privacy/public-stats', friendWriteLimiter, wrap(async (req, res) => {
    if (typeof (req.body && req.body.publicStats) !== 'boolean') return res.status(400).json({ error: 'publicStats must be on or off.', code: 'BAD_REQUEST' });
    const u = await me(req);
    await repo.updateUser(u.key, { publicStats: req.body.publicStats });
    auth.gate?.invalidate?.(u.userId);
    res.json({ ok: true, publicStats: req.body.publicStats });
  }));

  // v3.60: rides two friends were on together (same group ride), newest first. Friends only (and myself = none).
  r.get('/users/:username/rides-together', profileLimiter, wrap(async (req, res) => {
    const t = await visibleTarget(req, String(req.params.username || ''));
    const noStore = () => res.set('Cache-Control', 'private, no-store');
    if (!t || t.userId === req.user.userId) return noStore().status(404).json({ error: 'Rider not found.', code: 'NOT_FOUND' });
    if (!isOn('friends') || await F.relationOf(soda, req.user.userId, t.userId) !== 'FRIENDS') {
      return noStore().status(403).json({ error: 'Rides together are shown to friends.', code: 'NOT_FRIENDS' });
    }
    // v3.62 "Who sees what": the ride list is the rider's choice for friends too.
    if (!PS.shareOf(t).friends.rideList) return noStore().status(403).json({ error: 'This rider keeps their rides to themselves.', code: 'RIDES_HIDDEN' });
    const mine = (await repo.listTripsForUser(req.user.userId, 200)).filter((x) => x.groupId);
    const theirs = new Map((await repo.listTripsForUser(t.userId, 200)).filter((x) => x.groupId).map((x) => [x.groupId, x]));
    const seen = new Set();
    const rides = [];
    for (const m of mine) {
      if (seen.has(m.groupId) || !theirs.has(m.groupId)) continue;
      seen.add(m.groupId);
      rides.push({
        groupId: m.groupId, tripId: m.tripId, name: String(m.tripName || '').slice(0, 80), from: String(m.startLocationName || '').slice(0, 80),
        to: String(m.destinationName || '').slice(0, 80), endedAt: Number(m.endTimeEpochMs) || 0, myKm: Number(m.totalDistanceKm) || 0,
        riders: Number(m.riderCount) || 0,
      });
    }
    noStore().json({ ok: true, count: rides.length, rides: rides.slice(0, 30) });
  }));

  const usersByIds = async (ids) => {
    const map = new Map();
    const list = [...new Set(ids)];
    for (let i = 0; i < list.length; i += 100) {
      const rows = await soda.query('users', { userId: { $in: list.slice(i, i + 100) } }, { limit: 100 });
      for (const row of rows) map.set(row.value.userId, { ...row.value, key: row.key });
    }
    return map;
  };

  // ---- People hub: search by username prefix, "People you rode with" ----
  /** Hidden from `uid` both ways: riders I blocked and riders who blocked me. */
  const hiddenFor = async (uid) => new Set([...(await F.blockedBy(soda, uid)).map((b) => b.blocked), ...(await F.blockersOf(soda, uid))]);

  // v3.62 Home "Pack stories" (src/friends_ride_feed.js): friends' rides of the last 7 days, newest first, at most 20.
  // Only friends whose "rideList" item is on; km only with "rideStats" on; blocks either way and accounts that are not
  // active are left out; a coarse destination town only (never a place, start, route, speed or duration). Cached per
  // caller for 60 s; a block or unfriend clears both riders' copies. Friends switch off: an empty list (no error on Home).
  r.get('/me/friends/rides/feed', profileLimiter, wrap(async (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const uid = req.user.userId;
    if (!isOn('friends')) return res.json({ ok: true, items: [] });
    const hit = feedCache.get(uid);
    if (hit && Date.now() - hit.at < FEED_TTL_MS) return res.json({ ok: true, items: hit.items });
    const { friends: edges } = await F.listFor(soda, uid);
    const hidden = await hiddenFor(uid);
    const ids = [...new Set(edges.map((e) => (e.a === uid ? e.b : e.a)))].filter((id) => id && id !== uid && !hidden.has(id));
    const friends = new Map();
    if (ids.length) {
      const users = await usersByIds(ids);
      for (const id of ids) {
        const u = users.get(id);
        if (!u || (u.status && u.status !== 'ACTIVE')) continue;
        const vis = PS.visibleTo(u, { friend: true });
        if (!vis.rideList) continue;
        friends.set(id, { displayName: firstNameOf(u.name), avatarUrl: avatarOf(u, flagsOf), showKm: vis.rideStats });
      }
    }
    const now = Date.now();
    const trips = [];
    const list = [...friends.keys()];
    for (let i = 0; i < list.length; i += 100) {
      const rows = await soda.query('trips', { userId: { $in: list.slice(i, i + 100) }, endTimeEpochMs: { $gte: now - RF.WINDOW_MS } }, {
        orderBy: [{ path: 'endTimeEpochMs', datatype: 'number', order: 'desc' }], limit: 300,
      }).catch(() => []);
      for (const row of rows) trips.push(row.value);
    }
    const items = RF.feedItems(trips, friends, now);
    feedCache.set(uid, { at: now, items });
    if (feedCache.size > 5000) feedCache.delete(feedCache.keys().next().value);
    res.json({ ok: true, items });
  }));

  r.get('/users/search', feature('friends'), searchLimiter, wrap(async (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const key = searchKeyOf(req.query.q);
    if (!key) return res.status(400).json({ error: 'Type at least 2 letters of a username.', code: 'QUERY_TOO_SHORT', results: [] });
    const uid = req.user.userId;
    await U.ensureUsernameStore(soda);
    // Range on the unique lowercase key: every username starting with `key` ('~' sorts after a-z0-9_).
    const rows = await soda.query(U.COLL, { usernameKey: { $gte: key, $lt: `${key}~` } }, { limit: 60 });
    const ids = [...new Set(rows.map((r) => r.value.userId))].filter((id) => id && id !== uid);
    if (!ids.length) return res.json({ ok: true, results: [] });
    const [users, hidden, relations] = await Promise.all([usersByIds(ids), hiddenFor(uid), F.relationsOf(soda, uid)]);
    const results = [];
    for (const id of ids) {
      const u = users.get(id);
      // A stale reservation (name changed since) or a suspended / hidden rider never shows.
      if (!u || !u.username || !String(u.usernameKey || '').startsWith(key) || u.status === 'BLOCKED' || hidden.has(id)) continue;
      const relation = relations.get(id) || 'NONE';
      const exact = u.usernameKey === key;
      if (u.discoverable === false && !exact && relation === 'NONE') continue;
      results.push({ ...cardOf(u, flagsOf), relation, _k: u.usernameKey });
    }
    results.sort((x, y) => (x._k === key ? -1 : 0) - (y._k === key ? -1 : 0) || x._k.length - y._k.length || x._k.localeCompare(y._k));
    res.json({ ok: true, results: results.slice(0, SEARCH_MAX).map(({ _k, ...row }) => row) });
  }));

  r.get('/friends/suggestions', feature('friends'), profileLimiter, wrap(async (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const uid = req.user.userId;
    const since = Date.now() - SUGGEST_WINDOW_MS;
    const trips = await repo.listTripsForUser(uid, 40).catch(() => []);
    const groups = [...new Set(trips.filter((t) => t && t.groupId && (Number(t.endTimeEpochMs) || Number(t.startTimeEpochMs) || 0) >= since).map((t) => t.groupId))].slice(0, 20);
    if (!groups.length) return res.json({ ok: true, suggestions: [] });
    // Co-riders per group: the riders' own trip records of that ride, plus the ride's member list
    // while it is still stored.
    const rodeWith = new Map(); // userId -> { rides:Set, last }
    const add = (id, groupId, at) => {
      if (!id || id === uid) return;
      const cur = rodeWith.get(id) || { rides: new Set(), last: 0 };
      cur.rides.add(groupId);
      cur.last = Math.max(cur.last, Number(at) || 0);
      rodeWith.set(id, cur);
    };
    const theirTrips = await soda.query('trips', { groupId: { $in: groups } }, { limit: 1000 }).catch(() => []);
    for (const row of theirTrips) add(row.value.userId, row.value.groupId, row.value.endTimeEpochMs || row.value.startTimeEpochMs);
    for (const g of groups) {
      const meta = await repo.getConvoyMeta(g).catch(() => null);
      if (!meta || !meta.members || !meta.members[uid]) continue;
      for (const id of Object.keys(meta.members).slice(0, 200)) add(id, g, meta.updatedAt || meta.createdAtEpochMs);
    }
    if (!rodeWith.size) return res.json({ ok: true, suggestions: [] });
    const ids = [...rodeWith.keys()].slice(0, 300);
    const [users, hidden, relations] = await Promise.all([usersByIds(ids), hiddenFor(uid), F.relationsOf(soda, uid)]);
    const out = [];
    for (const id of ids) {
      const u = users.get(id);
      const relation = relations.get(id) || 'NONE';
      // Friends are already friends; a request from them is under Requests; opted-out riders and
      // blocks either way are never suggested.
      if (!u || u.status === 'BLOCKED' || u.discoverable === false || hidden.has(id) || relation === 'FRIENDS' || relation === 'PENDING_IN') continue;
      const named = u.username ? u : await U.ensureUsername(repo, u).catch(() => null);
      if (!named || !named.username) continue;
      const w = rodeWith.get(id);
      out.push({ ...cardOf(named, flagsOf), relation, rides: w.rides.size, _last: w.last });
    }
    out.sort((x, y) => y.rides - x.rides || y._last - x._last || x.username.localeCompare(y.username));
    res.json({ ok: true, suggestions: out.slice(0, SUGGEST_MAX).map(({ _last, ...row }) => row) });
  }));

  // Riders of a ride I am in: username + picture per userId (group riders already know each other's ids).
  r.get('/convoys/:groupId/usernames', profileLimiter, wrap(async (req, res) => {
    const meta = await repo.getConvoyMeta(String(req.params.groupId || ''));
    const mine = meta && meta.members && meta.members[req.user.userId];
    if (!mine && req.user.role !== 'MASTER_ADMIN') return res.status(403).json({ error: 'Not a member of this convoy.', code: 'NOT_MEMBER' });
    if (!meta) return res.status(404).json({ error: 'Ride not found.', code: 'CONVOY_GONE' });
    const ids = Object.keys(meta.members || {}).slice(0, 500);
    // v3.64 (src/people.js): username + first name + picture per rider; a block either way hides that rider's card.
    const cards = await P.peopleByIds(repo, ids, { viewerId: req.user.userId, flagsOf, withId: false });
    const out = {};
    for (const [id, c] of cards) if (c.username) out[id] = c;
    res.set('Cache-Control', 'private, max-age=60').json({ ok: true, riders: out });
  }));

  // ---- friends ----
  for (const p of ['/friends', '/friends/*']) r.use(p, feature('friends'));

  r.get('/friends', profileLimiter, wrap(async (req, res) => {
    const uid = req.user.userId;
    const { friends, incoming, outgoing } = await F.listFor(soda, uid);
    const blocks = await F.blockedBy(soda, uid);
    const other = (e) => (e.a === uid ? e.b : e.a);
    const users = await usersByIds([...friends, ...incoming, ...outgoing].map(other).concat(blocks.map((b) => b.blocked)));
    const withName = async (id) => {
      const u = users.get(id);
      if (!u) return null;
      return u.username ? u : U.ensureUsername(repo, u).catch(() => null);
    };
    const friendRows = [];
    for (const e of friends) {
      const u = await withName(other(e));
      if (!u) continue;
      const s = await rideStatsOf(repo, u.userId);
      friendRows.push({ ...cardOf(u, flagsOf), displayName: firstNameOf(u.name), since: e.respondedAt || e.createdAt, trips: s.trips, totalKm: s.totalKm });
    }
    const reqRow = async (e) => {
      const u = await withName(other(e));
      return u ? { requestId: e.requestId, ...cardOf(u, flagsOf), at: e.createdAt } : null;
    };
    const blockedRows = [];
    for (const b of blocks) {
      const u = await withName(b.blocked);
      if (u) blockedRows.push({ username: u.username, at: b.at });
    }
    const code = await F.inviteCodeOf(soda, uid);
    const meDoc = await me(req);
    res.set('Cache-Control', 'no-store').json({
      ok: true,
      friends: friendRows.sort((x, y) => x.username.localeCompare(y.username)),
      incoming: (await Promise.all(incoming.map(reqRow))).filter(Boolean).sort((x, y) => y.at - x.at),
      outgoing: (await Promise.all(outgoing.map(reqRow))).filter(Boolean).sort((x, y) => y.at - x.at),
      blocked: blockedRows,
      inviteCode: code, inviteLink: inviteLinkOf(code), shareText: shareTextOf(meDoc.username, code),
    });
  }));

  r.get('/friends/invite', profileLimiter, wrap(async (req, res) => {
    const u = await me(req);
    const code = await F.inviteCodeOf(soda, u.userId);
    res.set('Cache-Control', 'no-store').json({ ok: true, inviteCode: code, inviteLink: inviteLinkOf(code), shareText: shareTextOf(u.username, code) });
  }));

  /**
   * Add a friend by username or invite code (docs/features_355/usernames_friends_profiles.md).
   *   - unknown username / invite code: 404 NOT_FOUND with a clear message (whether a username is
   *     taken is public anyway through GET /users/username-available; an invite code cannot be
   *     guessed and requests are limited to 20 a day). A silent "sent" for a typo left the request
   *     nowhere in the app: not under the sender's "Sent", never with the other rider.
   *   - a rider who blocked me: the same 202 {status:'REQUESTED', request} as any unanswered request
   *     (a shadow edge the requester sees under "Sent" and the target never sees), so a block is
   *     never revealed.
   * The 202 carries the sender's own view of the request (`request`: the same row as GET /friends
   * `outgoing`), so the app shows it under "Sent" at once.
   */
  r.post('/friends/requests', requestLimiter, wrap(async (req, res) => {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const uid = req.user.userId;
    let target = null;
    let via = 'username';
    if (typeof body.inviteCode === 'string' && body.inviteCode.trim()) {
      via = 'invite';
      const tid = await F.userIdByInviteCode(soda, body.inviteCode);
      target = tid ? await repo.findUserById(tid) : null;
      if (!target || target.status === 'BLOCKED') {
        return res.status(404).json({ error: 'This invite code is not valid. Check it and try again.', code: 'NOT_FOUND' });
      }
    } else if (typeof body.username === 'string' && body.username.trim()) {
      // "@SwiftFalcon482" (as the app shows names) and any capitals find the same rider.
      const name = body.username.trim().replace(/^@+/, '').trim();
      const v = U.validateUsername(name);
      if (!v.ok && v.code === 'USERNAME_FORMAT') return res.status(400).json({ error: 'Enter a username.', code: 'BAD_USERNAME' });
      target = await U.findUserByUsername(repo, name);
      if (!target || target.status === 'BLOCKED') {
        return res.status(404).json({ error: 'No rider has that username. Check the spelling.', code: 'NOT_FOUND' });
      }
    } else {
      return res.status(400).json({ error: 'Enter a username or an invite code.', code: 'BAD_REQUEST' });
    }
    if (target.userId === uid) return res.status(400).json({ error: 'That is you.', code: 'SELF' });
    let out;
    try { out = await F.sendRequest(soda, uid, target.userId, { via }); } catch (e) { return sendErr(res, e); }
    const named = await U.ensureUsername(repo, target);
    const card = cardOf(named, flagsOf);
    if (out.status === 'REQUESTED') {
      if (out.created && !out.edge.shadow) {
        const mine = await me(req);
        notify(target.userId, { type: 'FRIEND_REQUEST', requestId: out.edge.requestId, username: mine.username, via });
      }
      const edge = out.edge || {};
      return res.status(202).json({ ok: true, status: 'REQUESTED', request: { requestId: edge.requestId, ...card, at: edge.createdAt || Date.now() } });
    }
    if (out.status === 'FRIENDS') {
      const mine = await me(req);
      notify(target.userId, { type: 'FRIEND_ACCEPTED', username: mine.username });
    }
    res.status(200).json({ ok: true, status: out.status, friend: card });
  }));

  const respond = (yes) => wrap(async (req, res) => {
    const e = await F.respond(soda, req.user.userId, String(req.params.requestId || ''), yes);
    if (!e) return res.status(404).json({ error: 'This request is no longer waiting.', code: 'NOT_FOUND' });
    if (yes) {
      const mine = await me(req);
      notify(e.from, { type: 'FRIEND_ACCEPTED', requestId: e.requestId, username: mine.username });
    }
    res.json({ ok: true, status: yes ? 'FRIENDS' : 'DECLINED' });
  });
  r.post('/friends/requests/:requestId/accept', friendWriteLimiter, respond(true));
  r.post('/friends/requests/:requestId/decline', friendWriteLimiter, respond(false));
  r.delete('/friends/requests/:requestId', friendWriteLimiter, wrap(async (req, res) => {
    const ok = await F.cancelRequest(soda, req.user.userId, String(req.params.requestId || ''));
    res.status(ok ? 200 : 404).json(ok ? { ok: true } : { error: 'This request is no longer waiting.', code: 'NOT_FOUND' });
  }));
  r.delete('/friends/:username', friendWriteLimiter, wrap(async (req, res) => {
    const t = await U.findUserByUsername(repo, String(req.params.username || ''));
    const ok = !!t && await F.removeFriend(soda, req.user.userId, t.userId);
    if (t) { feedCache.delete(req.user.userId); feedCache.delete(t.userId); } // v3.62 Pack stories
    res.json({ ok: true, removed: ok });
  }));

  // ---- blocks (a safety tool: available even while the friends switch is off) ----
  r.get('/blocks', profileLimiter, wrap(async (req, res) => {
    const blocks = await F.blockedBy(soda, req.user.userId);
    const users = await usersByIds(blocks.map((b) => b.blocked));
    res.set('Cache-Control', 'no-store').json({ ok: true, blocked: blocks.map((b) => users.get(b.blocked)).filter((u) => u && u.username).map((u) => ({ username: u.username })) });
  }));
  r.post('/blocks', friendWriteLimiter, wrap(async (req, res) => {
    const t = await U.findUserByUsername(repo, String(req.body?.username || ''));
    // Unknown usernames answer the same (no enumeration through the block button).
    if (!t) return res.json({ ok: true, blocked: true });
    try { await F.block(soda, req.user.userId, t.userId); } catch (e) { return sendErr(res, e); }
    feedCache.delete(req.user.userId); feedCache.delete(t.userId); // v3.62 Pack stories: a block hides rides at once
    res.json({ ok: true, blocked: true });
  }));
  r.delete('/blocks/:username', friendWriteLimiter, wrap(async (req, res) => {
    const t = await U.findUserByUsername(repo, String(req.params.username || ''));
    const ok = !!t && await F.unblock(soda, req.user.userId, t.userId);
    res.json({ ok: true, unblocked: ok });
  }));

  // ---- admin ----
  r.delete('/admin/users/:userId/avatar', requireAdmin, wrap(async (req, res) => {
    const userId = String(req.params.userId || '');
    const removed = await A.removeAvatar(repo, userId, { by: req.user.userId });
    if (removed && typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({ at: Date.now(), by: req.user.email || req.user.userId, byUserId: req.user.userId, action: 'user.avatar.remove', target: userId, details: {} }).catch(() => {});
    }
    auth.gate?.invalidate?.(userId);
    res.json({ ok: true, removed });
  }));
  // v3.58: cover photo moderation (same rules as the avatar removal).
  r.delete('/admin/users/:userId/cover', requireAdmin, wrap(async (req, res) => {
    const userId = String(req.params.userId || '');
    const removed = await CV.removeCover(repo, userId, { by: req.user.userId });
    if (removed && typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({ at: Date.now(), by: req.user.email || req.user.userId, byUserId: req.user.userId, action: 'user.cover.remove', target: userId, details: {} }).catch(() => {});
    }
    res.json({ ok: true, removed });
  }));
  r.get('/admin/users/:userId/social', requireAdmin, wrap(async (req, res) => {
    const u = await repo.findUserById(String(req.params.userId || ''));
    if (!u) return res.status(404).json({ error: 'User not found.' });
    const withName = await U.ensureUsername(repo, u);
    const { friends, incoming, outgoing } = await F.listFor(soda, u.userId);
    res.set('Cache-Control', 'no-store').json({
      ok: true, username: withName.username, avatarUrl: A.avatarUrlOf(u.avatarId), publicLeaderboard: u.publicLeaderboard !== false,
      usernameChangedAt: Number(u.usernameChangedAt) || 0, friends: friends.length, pendingIn: incoming.length, pendingOut: outgoing.length,
    });
  }));
  r.post('/admin/usernames/backfill', requireAdmin, wrap(async (req, res) => {
    res.json({ ok: true, ...(await U.backfillUsernames(repo)) });
  }));
}

module.exports = { attachSocial, registerSocialRoutes, rideTotals, withRoadCredTotals, searchKeyOf, firstNameOf, inviteLinkOf, friendInvitePage, _statsCache: statsCache, _feedCache: feedCache };
