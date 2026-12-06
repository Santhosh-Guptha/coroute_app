'use strict';
/**
 * v3.62 community feed, rider feed, follows, Upcoming trips, Interested, early join and community notices
 * (owner, 6 Dec 2026; canvases CommunityFeed_* / RiderFeed_*; decisions DECISIONS_community_operator_6dec.md).
 * Rules + storage: src/feed_store.js; EventCard + early join rules: src/event_cards.js.
 *
 *   const feed = createFeed({ repo, hub, flagsOf, clubRides });   // after createClubRides (installs its hooks)
 *   feed.register({ r, wrap, requireAdmin });                     // AFTER clubRides.register
 *   lease.run('feed', 5 min, () => feed.tick())                    // app.js (TRIP posts, early join / seats notices)
 *
 * Switches (strict: no flags object = off): `communityFeed` (follow, community posts, Upcoming trips, interest from
 * outside the club, early join, community notices) and `riderFeed` (rider posts, likes, comments, saved routes, rider
 * follows). Off = 404 FEATURE_OFF and the club ride hooks do nothing (today's behaviour).
 *
 * Routes (authenticated router):
 *   Community:  GET /feed/communities?before=           followed + joined communities' posts, newest first, folded
 *               GET /crews/:crewId/posts                 one community's posts (members; anyone for a public community)
 *               POST /crews/:crewId/posts                admins / co-admins {kind UPDATE|PHOTOS, text, photoIds, rideId, notify, force}
 *               DELETE /crews/:crewId/posts/:postId      admins / co-admins
 *               GET|PUT|DELETE /crews/:crewId/follow     {level ALL|TRIPS|MUTED}; public communities only
 *               POST /crews/:crewId/report               {reason, note?, unfollow?}
 *               GET /me/follows/communities              my follows with their levels (notice settings)
 *               GET|PUT /me/community-notices            {dailyCap 0..3}
 *   Riders:     GET /feed/riders?before=                 riders I follow + friends + me
 *               POST /feed/rider-posts                   {kind RIDE|PHOTOS|QUESTION, text, photoIds, route, audience}
 *               DELETE /feed/rider-posts/:postId
 *               GET /riders/id/:userId/posts             posts of one rider this viewer may see
 *               GET|PUT|DELETE /riders/id/:userId/follow rider follow (not a friend request; no positions)
 *   Both:       GET /feed/posts/:postId                  one post (push taps, shares)
 *               POST /feed/posts/:postId/like            {on}
 *               GET|POST /feed/posts/:postId/comments    rider and community posts {text} (same filters)
 *               DELETE /feed/posts/:postId/comments/:commentId    the writer, the post's rider or a community admin
 *               POST /feed/posts/:postId/comments/:commentId/report {reason}
 *               POST /feed/posts/:postId/report          {reason, note?}  (MINOR hides at once; 3 reports hide)
 *               GET /feed/posts/:postId/route            route of a ride post ("Ride this route")
 *               POST|DELETE /feed/posts/:postId/save     save a ride post's route
 *               GET /me/saved-routes
 *               POST /feed/photos                        raw JPEG / PNG / WebP (EXIF / GPS stripped, 2 MB)
 *               GET /feed/photos/:photoId                only to riders who may see the post
 *   Events:     GET /events?from=&to=&lat=&lng=&km=&kind=&crewId=&pillion=1&source=   EventCards (+ operator source)
 *               POST /events/:crewId/:rideId/interest    {on}
 *               GET|PUT /crews/:crewId/rides/:rideId/early-join   host / admins
 *   Admin:      GET /admin/feed/reports, POST /admin/feed/posts/:postId/review {action restore|remove},
 *               POST /admin/feed/comments/:commentId/review {action restore|remove}
 *
 * Privacy: short names only, no usernames as labels, no positions; routes are trimmed on the phone (first / last km +
 * private places) and again here; photos are cleaned (no EXIF / GPS) and served only through the checked route; blocks
 * both ways hide posts, comments, photos and follows. Safety: only community push kinds go through the notice rules;
 * SOS / crash / ride alerts never come here.
 */
const crypto = require('crypto');
const express = require('express');
const rateLimit = require('express-rate-limit');
const CR = require('./crews');
const RR = require('./club_rides');
const F = require('./friends');
const A = require('./avatars');
const FS = require('./feed_store');
const EV = require('./event_cards');
const { stampEvent } = require('./push');

const DAY = 86400000;
const HOUR = 3600000;
const FEATURE_OFF = (feature) => ({ error: 'This feature is turned off for now.', code: 'FEATURE_OFF', feature });
const NOT_FOUND = { error: 'Not found.', code: 'NOT_FOUND' };
const PHOTO_PREFIX = 'feed-photos/';

function whenLabel(ms) {
  try {
    return new Intl.DateTimeFormat('en-IN', { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata' })
      .format(new Date(ms)).replace(/\s+/g, ' ');
  } catch { return ''; }
}

function createFeed({ repo, hub = null, flagsOf = () => null, clubRides = null, clock = Date.now, logger = console, objectStore } = {}) {
  const soda = repo.soda;
  const strictOn = (id) => { const fl = flagsOf(); return !!fl && fl.isOn(id); };
  const communityOn = () => strictOn('crews') && strictOn('communityFeed');
  const riderOn = () => strictOn('riderFeed');
  const ridesOn = () => communityOn() && strictOn('communityRides') && strictOn('clubRidesV2');
  const os = objectStore !== undefined ? objectStore : (() => {
    try {
      const cfg = require('./config');
      if (String(cfg.reviewPhotoStore || '').toLowerCase() === 'par' && cfg.reviewPhotoParUrl) return require('./object_store').createParStore(cfg.reviewPhotoParUrl);
    } catch { /* scripts / tests */ }
    return null;
  })();

  const shortName = (u) => require('./social_routes').firstNameOf((u && u.name) || '') || 'A rider';
  const avatarOf = (u) => (strictOn('profilePhotos') && u && u.avatarId ? A.avatarUrlOf(u.avatarId) : null);
  const gone = (u) => !u || u.status === 'BLOCKED' || u.status === 'DELETED';
  const usersByIds = async (ids) => {
    const map = new Map();
    const list = [...new Set(ids.filter(Boolean))];
    for (let i = 0; i < list.length; i += 100) {
      const rows = await soda.query('users', { userId: { $in: list.slice(i, i + 100) } }, { limit: 100 });
      for (const row of rows) map.set(row.value.userId, { ...row.value, key: row.key });
    }
    return map;
  };
  const crewsCache = () => {
    const m = new Map();
    return async (crewId) => { if (!m.has(crewId)) m.set(crewId, await CR.getCrew(soda, crewId).catch(() => null)); return m.get(crewId); };
  };
  const crewCard = (crew) => (crew ? { crewId: crew.crewId, name: crew.name, photoUrl: crew.photoId ? A.avatarUrlOf(crew.photoId) : null, club: !!crew.club, visibility: CR.visibilityOf(crew) } : null);

  const api = { sent: [], pillionFreeOf: async () => null };

  // ---------------------------------------------------------------- pushes
  const push = (userIds, type, { title, body, data = {}, fromUserId = null }) => {
    const ids = [...new Set((userIds || []).filter(Boolean))];
    if (!ids.length) return;
    api.sent.push({ type, userIds: ids, title, body, data });
    if (api.sent.length > 300) api.sent.shift();
    const payload = stampEvent({ type: 'FEED_UPDATE', event: type, postId: data.postId, crewId: data.crewId, rideId: data.rideId });
    for (const id of ids) { try { if (hub) hub.sendToUser(id, payload); } catch { /* best effort */ } }
    try {
      const p = hub && hub.push;
      if (p && typeof p.notifyUsers === 'function') {
        Promise.resolve(p.notifyUsers(ids, { type, title: String(title || '').slice(0, 80), body: String(body || '').slice(0, 180), fromUserId, data: { ...data, eventId: `${type}:${data.postId || data.rideId || ''}:${clock()}` }, collapseKey: `feed_${data.rideId || data.postId || type}` })).catch(() => {});
      }
    } catch { /* pushes never break a write */ }
  };

  /**
   * Community notice through the follow level, mute and the daily cap (per rider per community, default 3). `concerned`
   * = riders the trip concerns (joined / interested / eligible), for early / seats / change kinds. Returns who got it.
   */
  async function communityNotice(crewId, userIds, kind, type, msg, concerned = new Set()) {
    const out = [];
    const t = clock();
    for (const uid of [...new Set(userIds)]) {
      try {
        const follow = await FS.followOf(soda, crewId, uid);
        let capLeft = 1;
        if (kind !== 'change') capLeft = (await FS.noticePrefsOf(soda, uid)).dailyCap - await FS.noticesToday(soda, uid, crewId, t);
        if (!FS.noticeAllowed({ kind, follow, capLeft, now: t, concerned: concerned.has(uid) })) continue;
        if (kind !== 'change') await FS.countNotice(soda, uid, crewId, t);
        out.push(uid);
      } catch (e) { logger.warn?.(`[feed] notice: ${e.message}`); }
    }
    if (out.length) push(out, type, msg);
    return out;
  }

  // ---------------------------------------------------------------- relations
  async function crewRel(crew, viewerId) {
    const me = await CR.memberOf(soda, crew.crewId, viewerId);
    return { me, member: !!me, manager: CR.canManage(me), publicCrew: CR.visibilityOf(crew) === 'public', blocked: !me && await F.blockedEither(soda, viewerId, crew.adminId).catch(() => true) };
  }
  async function riderRel(authorId, viewerId) {
    if (authorId === viewerId) return { self: true, follows: true, friends: true, blocked: false };
    const blocked = await F.blockedEither(soda, viewerId, authorId).catch(() => true);
    if (blocked) return { self: false, follows: false, friends: false, blocked: true };
    const follows = !!(await FS.riderFollowOf(soda, authorId, viewerId));
    const friends = (await F.relationOf(soda, viewerId, authorId).catch(() => null)) === 'FRIENDS';
    return { self: false, follows, friends, blocked: false };
  }
  /** May the viewer see this post (any scope)? */
  async function canSee(post, viewerId) {
    if (!post) return false;
    if (post.scope === 'crew') {
      if (!communityOn()) return false;
      const crew = await CR.getCrew(soda, post.crewId);
      if (!crew) return false;
      return FS.canSeeCrewPost(post, await crewRel(crew, viewerId));
    }
    if (!riderOn()) return false;
    const author = await repo.findUserById(post.authorId).catch(() => null);
    if (gone(author)) return false;
    return FS.canSeeRiderPost(post, await riderRel(post.authorId, viewerId));
  }

  // ---------------------------------------------------------------- views
  async function postViews(posts, viewerId, { folded = false } = {}) {
    const real = posts.filter((p) => !p.folded);
    const users = await usersByIds(real.map((p) => p.authorId));
    const crewOf = crewsCache();
    const ids = real.map((p) => p.postId);
    const liked = await FS.likedBy(soda, viewerId, ids);
    const saved = await FS.savedSet(soda, viewerId, ids);
    const managerOf = new Map();
    const out = [];
    for (const p of posts) {
      if (p.folded) { const c = await crewOf(p.crewId); out.push({ folded: true, crew: crewCard(c), count: p.count, at: p.at, postIds: p.postIds }); continue; }
      const u = users.get(p.authorId);
      const crew = p.scope === 'crew' ? await crewOf(p.crewId) : null;
      if (p.scope === 'crew' && !managerOf.has(p.crewId)) managerOf.set(p.crewId, CR.canManage(await CR.memberOf(soda, p.crewId, viewerId)));
      const v = {
        postId: p.postId, scope: p.scope, kind: p.kind, text: p.text, at: p.at, audience: p.audience,
        photos: (p.photoIds || []).map((id) => `/api/feed/photos/${id}`),
        likeCount: p.likeCount || 0, commentCount: p.commentCount || 0, liked: liked.has(p.postId), saved: saved.has(p.postId),
        mine: p.authorId === viewerId, canDelete: p.authorId === viewerId || (p.scope === 'crew' && managerOf.get(p.crewId) === true),
        author: p.scope === 'rider' ? { userId: p.authorId, name: shortName(u), avatarUrl: avatarOf(u) } : null,
        crew: crewCard(crew), state: p.state,
      };
      if (p.route) v.route = { km: p.route.km, durationMin: p.route.durationMin, title: p.route.title, points: FS.previewPoints(p.route.points) };
      if (p.rideId && crew) {
        const ride = await CR.getRide(soda, crew.crewId, p.rideId).catch(() => null);
        if (ride && (await rideVisible(crew, ride, viewerId))) v.event = await rideCard(ride, crew, viewerId, {});
      }
      out.push(v);
    }
    return folded ? out : out;
  }

  // ---------------------------------------------------------------- events
  async function rideVisible(crew, ride, viewerId) {
    if (!ride) return false;
    const member = !!(await CR.memberOf(soda, crew.crewId, viewerId));
    if (member) return true;
    if (!ride.club) return false;
    if (ride.club.audience !== 'public' || !RR.LISTED.has((ride.review && ride.review.state) || 'NONE')) return false;
    return !(await F.blockedEither(soda, viewerId, ride.hostId).catch(() => true));
  }
  async function eligibleEarly(crew, ride, userId) {
    const ej = ride.earlyJoin;
    if (!ej || !ej.on) return false;
    const g = new Set(ej.groups || []);
    if (g.has('members') && await CR.memberOf(soda, crew.crewId, userId)) return true;
    if (g.has('followers') && await FS.followOf(soda, crew.crewId, userId)) return true;
    if (g.has('interested') && (await CR.rsvpsOf(soda, ride.rideId)).some((x) => x.userId === userId && x.answer === 'INTERESTED')) return true;
    if (g.has('past_riders') && await FS.isPastRider(soda, crew.crewId, userId)) return true;
    return false;
  }
  const earlyTakenOf = (signups, ej) => signups.filter((s) => RR.OPEN_STATUSES.includes(s.status) && (s.at || 0) < ej.everyoneAt).length;

  async function rideCard(ride, crew, viewerId, { near = null } = {}) {
    const t = clock();
    const answers = await CR.rsvpsOf(soda, ride.rideId).catch(() => []);
    const interested = answers.filter((a) => a.answer === 'INTERESTED' && a.userId !== ride.hostId);
    const club = ride.club || null;
    const signups = club ? await RR.signupsOf(soda, ride.rideId) : [];
    const mine = signups.find((s) => s.userId === viewerId);
    const seats = club ? club.seats : null;
    const left = club ? Math.max(0, club.seats - (club.taken || 0)) : null;
    const ej = ride.earlyJoin && ride.earlyJoin.on ? ride.earlyJoin : null;
    const phase = EV.earlyPhase(ej, t);
    const where = club && (club.meetPoint || club.destPoint);
    let pillion = null;
    try { pillion = await api.pillionFreeOf(ride); } catch { pillion = null; }
    return EV.normaliseCard({
      eventId: ride.rideId, title: ride.title, startAt: ride.startAt, endAt: (club && club.endAt) || 0, kind: (club && club.rideKind) || 'together',
      orgId: crew.crewId, orgName: crew.name, orgPhotoUrl: crew.photoId ? A.avatarUrlOf(crew.photoId) : null, orgCity: crew.city || null,
      coverArt: club ? club.coverArt : null, coverUrl: crew.cover && crew.cover.coverId ? A.avatarUrlOf(crew.cover.coverId) : null,
      meetArea: ride.meetName || '', destName: ride.destName || '', aboutKm: near && where ? RR.roughKm(near, where) : null,
      seats, left, pillionSeatsFree: pillion, interestedCount: interested.length, myInterest: interested.some((a) => a.userId === viewerId),
      myStatus: mine && RR.OPEN_STATUSES.includes(mine.status) ? mine.status : null,
      opensAt: ej && phase !== 'everyone' ? ej.everyoneAt : 0,
      earlyJoin: ej ? { opensAt: ej.opensAt, everyoneAt: ej.everyoneAt, seats: ej.seats, taken: earlyTakenOf(signups, ej), groups: ej.groups, phase: phase === 'none' ? 'everyone' : phase, eligible: await eligibleEarly(crew, ride, viewerId) } : null,
      state: EV.cardState({ cancelled: ride.status === 'CANCELLED', seats, left, phase, now: t }),
      open: { type: 'clubRide', crewId: crew.crewId, rideId: ride.rideId },
    }, 'community');
  }

  /** Community rides for the Events list: public listed rides + every ride of my communities, upcoming. */
  async function communityCards(viewerId, filter) {
    const t = clock();
    const rows = new Map();
    const add = (r) => { const v = { ...r.value, key: r.key }; if (v.status === 'PLANNED' && v.startAt > t - 6 * HOUR) rows.set(v.rideId, v); };
    if (ridesOn()) for (const r of await soda.query(CR.COLLECTIONS.rides, { status: 'PLANNED', 'review.state': { $in: [...RR.LISTED] } }, { limit: 1000 })) add(r);
    const mineCrews = (await CR.membershipsOf(soda, viewerId).catch(() => [])).map((m) => m.crewId);
    for (let i = 0; i < mineCrews.length; i += 100) for (const r of await soda.query(CR.COLLECTIONS.rides, { crewId: { $in: mineCrews.slice(i, i + 100) }, status: 'PLANNED' }, { limit: 500 })) add(r);
    const crewOf = crewsCache();
    const out = [];
    for (const ride of rows.values()) {
      if (ride.startAt < filter.from || ride.startAt > filter.to) continue;
      if (filter.orgId && ride.crewId !== filter.orgId) continue;
      const crew = await crewOf(ride.crewId);
      if (!crew || !(await rideVisible(crew, ride, viewerId))) continue;
      const card = await rideCard(ride, crew, viewerId, { near: filter.near });
      if (card) out.push(card);
    }
    return out;
  }

  // ---------------------------------------------------------------- photos
  async function savePhoto(userId, buf) {
    const p = A.prepareAvatar(buf, { maxSide: A.MAX_SIDE });
    await FS.ensureStore(soda);
    const photoId = `fph_${crypto.randomBytes(12).toString('hex')}`;
    const doc = { photoId, userId, postId: null, mime: p.mime, ext: p.ext, bytes: p.data.length, width: p.width || null, height: p.height || null, at: clock(), store: os ? 'par' : 'db' };
    if (os) await os.put(`${PHOTO_PREFIX}${photoId}.${p.ext}`, p.data, p.mime); else doc.data = p.data.toString('base64');
    await soda.insert(FS.COLL.photos, doc);
    return doc;
  }
  async function photoDoc(photoId) { if (!FS.isPhotoId(photoId)) return null; await FS.ensureStore(soda); const r = await soda.findOne(FS.COLL.photos, { photoId }); return r ? { ...r.value, key: r.key } : null; }
  async function dropPhoto(photoId) {
    const d = await photoDoc(photoId);
    if (!d) return;
    if (d.store === 'par' && os) await os.del(`${PHOTO_PREFIX}${photoId}.${d.ext}`).catch(() => {});
    await soda.remove(FS.COLL.photos, d.key);
  }
  /** Attaches the author's own unattached photos to a post (anything else is refused). */
  async function attachPhotos(userId, photoIds, postId) {
    const docs = [];
    for (const id of photoIds) {
      const d = await photoDoc(id);
      if (!d || d.userId !== userId || (d.postId && d.postId !== postId)) throw new FS.FeedError('A photo was not found. Add it again.', 'PHOTO_NOT_FOUND', 400, { field: 'photoIds' });
      docs.push(d);
    }
    for (const d of docs) { const { key, ...v } = d; await soda.replace(FS.COLL.photos, key, { ...v, postId }); }
  }

  // ---------------------------------------------------------------- club ride hooks (club_ride_routes.js api.hooks)
  /** Early join gate for POST /crews/:crewId/rides/:rideId/ask. null = ask as usual. */
  api.askGate = async (crew, ride, userId) => {
    if (!communityOn() || !ride || !ride.earlyJoin || !ride.earlyJoin.on) return null;
    const ej = ride.earlyJoin;
    const phase = EV.earlyPhase(ej, clock());
    if (phase === 'none' || phase === 'everyone') return null;
    const eligible = await eligibleEarly(crew, ride, userId);
    const earlyTaken = earlyTakenOf(await RR.signupsOf(soda, ride.rideId), ej);
    return EV.earlyDecision({ ej, now: clock(), eligible, earlyTaken, whenLabel });
  };
  /** After a club ride create / edit: the TRIP post once it is listed; interested (and joined, for a route change) told. */
  api.afterSave = async (ride, { created = false, prevRide = null, byUser = null } = {}) => {
    if (!communityOn()) return;
    await api.ensureTripPost(ride).catch((e) => logger.warn?.(`[feed] trip post: ${e.message}`));
    if (created || !prevRide) return;
    await api.tellChange(prevRide, ride, byUser).catch((e) => logger.warn?.(`[feed] change: ${e.message}`));
  };
  /** Interested riders first when a seat frees up (then everyone in order). */
  api.waitFirst = async (ride) => {
    if (!communityOn()) return null;
    return new Set((await CR.rsvpsOf(soda, ride.rideId)).filter((a) => a.answer === 'INTERESTED').map((a) => a.userId));
  };

  api.ensureTripPost = async (ride) => {
    if (!ride || !ride.club || ride.feedPostId || ride.status !== 'PLANNED' || ride.startAt <= clock()) return null;
    if (ride.club.audience !== 'public' || !RR.LISTED.has((ride.review && ride.review.state) || 'NONE')) return null;
    let claimed = false;
    await RR.patchRide(soda, ride.rideId, (cur) => { if (cur.feedPostId) return cur; claimed = true; return { ...cur, feedPostId: 'pending' }; }, clock());
    if (!claimed) return null;
    const crew = await CR.getCrew(soda, ride.crewId);
    if (!crew) return null;
    const post = await FS.insertPost(soda, { scope: 'crew', crewId: crew.crewId, authorId: ride.hostId, kind: 'TRIP', text: '', photoIds: [], rideId: ride.rideId, audience: 'crew', notified: true, dupOf: null, state: 'OK', likeCount: 0, commentCount: 0, reportCount: 0, at: clock() });
    await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, feedPostId: post.postId }), clock());
    if (CR.visibilityOf(crew) === 'public') {
      const followers = (await FS.followersOf(soda, crew.crewId)).map((f) => f.userId).filter((x) => x !== ride.hostId);
      communityNotice(crew.crewId, followers, 'trip', 'COMMUNITY_TRIP', { title: crew.name, body: `New trip: ${ride.title}, ${whenLabel(ride.startAt)}.`, data: { crewId: crew.crewId, rideId: ride.rideId, postId: post.postId } }).catch(() => {});
    }
    return post;
  };

  /** Postponed / meet area / route changed: interested riders (and joined riders for a route change) are told. */
  api.tellChange = async (prev, ride, byUser) => {
    if (ride.status !== 'PLANNED') return [];
    const dateMoved = prev.startAt !== ride.startAt;
    const meetMoved = (prev.meetName || '') !== (ride.meetName || '');
    const pc = prev.club || {}; const rc = ride.club || {};
    const routeMoved = (prev.destName || '') !== (ride.destName || '') || JSON.stringify(pc.stops || []) !== JSON.stringify(rc.stops || [])
      || JSON.stringify(pc.destPoint || null) !== JSON.stringify(rc.destPoint || null) || !!pc.roundTrip !== !!rc.roundTrip;
    if (!dateMoved && !meetMoved && !routeMoved) return [];
    const interested = (await CR.rsvpsOf(soda, ride.rideId)).filter((a) => a.answer === 'INTERESTED').map((a) => a.userId);
    const open = ride.club ? (await RR.signupsOf(soda, ride.rideId)).filter((s) => RR.OPEN_STATUSES.includes(s.status)).map((s) => s.userId) : [];
    const openSet = new Set(open);
    // Riders with a seat already hear date / meet changes as CLUB_RIDE_CHANGED; a route change is new to them.
    const to = [...new Set([...interested.filter((x) => !openSet.has(x)), ...(routeMoved ? open : [])])].filter((x) => x !== ride.hostId && x !== (byUser && byUser.userId));
    const parts = [];
    if (dateMoved) parts.push(`moved to ${whenLabel(ride.startAt)}`);
    if (meetMoved) parts.push(`meet area now ${ride.meetName}`);
    if (routeMoved) parts.push('route changed');
    const change = dateMoved ? 'date' : (routeMoved ? 'route' : 'meet');
    return communityNotice(ride.crewId, to, 'change', 'COMMUNITY_TRIP_CHANGED', { title: ride.title, body: `${parts.join(', ')}.`.replace(/^./, (c) => c.toUpperCase()), data: { crewId: ride.crewId, rideId: ride.rideId, change } }, new Set(to));
  };

  if (clubRides) {
    clubRides.hooks = clubRides.hooks || {};
    clubRides.hooks.askGate = api.askGate;
    clubRides.hooks.afterSave = api.afterSave;
    clubRides.hooks.waitFirst = api.waitFirst;
  }

  // ---------------------------------------------------------------- job
  api.tick = async () => {
    const out = { tripPosts: 0, early: 0, everyone: 0, seatsLow: 0, past: 0, photos: 0 };
    if (!communityOn() && !riderOn()) return out;
    await FS.ensureStore(soda);
    const t = clock();
    if (communityOn()) {
      const rides = (await soda.query(CR.COLLECTIONS.rides, { status: 'PLANNED', startAt: { $gt: t - 2 * DAY, $lte: t + 200 * DAY } }, { limit: 1000 })).map((r) => ({ ...r.value, key: r.key }));
      for (const ride of rides) {
        try {
          if (!ride.club) continue;
          if (ride.startAt <= t) {
            // Started in the last 2 days: riders who were in become "past riders" of the community (early join group).
            if (!ride.pastMarked) {
              for (const s of (await RR.signupsOf(soda, ride.rideId)).filter((x) => x.status === RR.STATUS.IN)) { await FS.addPastRider(soda, ride.crewId, s.userId, t); out.past++; }
              await RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, pastMarked: t }), t);
            }
            continue;
          }
          if (!ride.feedPostId && await api.ensureTripPost(ride)) out.tripPosts++;
          const marks = ride.feedNotices || {};
          const mark = (k) => RR.patchRide(soda, ride.rideId, (cur) => ({ ...cur, feedNotices: { ...(cur.feedNotices || {}), [k]: t } }), t);
          const signed = new Set((await RR.signupsOf(soda, ride.rideId)).filter((s) => s.status !== RR.STATUS.LEFT).map((s) => s.userId));
          const interested = (await CR.rsvpsOf(soda, ride.rideId)).filter((a) => a.answer === 'INTERESTED' && a.userId !== ride.hostId && !signed.has(a.userId)).map((a) => a.userId);
          const ej = ride.earlyJoin && ride.earlyJoin.on ? ride.earlyJoin : null;
          const phase = EV.earlyPhase(ej, t);
          if (ej && ej.notify && phase === 'early' && !marks.earlyOpenAt) {
            const crew = await CR.getCrew(soda, ride.crewId);
            if (crew) {
              const g = new Set(ej.groups);
              const pool = new Set();
              if (g.has('interested')) interested.forEach((x) => pool.add(x));
              if (g.has('followers')) (await FS.followersOf(soda, crew.crewId)).forEach((f) => pool.add(f.userId));
              if (g.has('members')) (await CR.membersOf(soda, crew.crewId)).forEach((m) => pool.add(m.userId));
              if (g.has('past_riders')) (await soda.query(FS.COLL.pastRiders, { crewId: crew.crewId }, { limit: 5000 })).forEach((r) => pool.add(r.value.userId));
              const to = [...pool].filter((x) => x !== ride.hostId && !signed.has(x));
              out.early += (await communityNotice(crew.crewId, to, 'early', 'COMMUNITY_TRIP_EARLY', { title: ride.title, body: `Early join is open for you until ${whenLabel(ej.everyoneAt)}. The host still says yes to each rider.`, data: { crewId: crew.crewId, rideId: ride.rideId } }, new Set(to))).length;
            }
            await mark('earlyOpenAt');
          } else if (ej && phase === 'everyone' && !marks.everyoneAt) {
            out.everyone += (await communityNotice(ride.crewId, interested, 'early', 'COMMUNITY_TRIP_EARLY', { title: ride.title, body: 'Asking is open to everyone now.', data: { crewId: ride.crewId, rideId: ride.rideId } }, new Set(interested))).length;
            await mark('everyoneAt');
          }
          const seats = ride.club.seats || 0; const left = Math.max(0, seats - (ride.club.taken || 0));
          if (seats >= 6 && left > 0 && left <= Math.max(2, Math.min(5, Math.floor(seats * 0.25))) && !marks.seatsLowAt && phase !== 'before') {
            out.seatsLow += (await communityNotice(ride.crewId, interested, 'seats', 'COMMUNITY_TRIP_SEATS', { title: ride.title, body: `Only ${left} seat${left === 1 ? '' : 's'} left.`, data: { crewId: ride.crewId, rideId: ride.rideId } }, new Set(interested))).length;
            await mark('seatsLowAt');
          }
        } catch (e) { logger.warn?.(`[feed] tick ride: ${e.message}`); }
      }
    }
    // Photos uploaded but never posted go after a day.
    for (const r of await soda.query(FS.COLL.photos, { postId: null, at: { $lt: t - FS.LIMITS.PHOTO_DRAFT_MS } }, { limit: 200 })) { await dropPhoto(r.value.photoId).catch(() => {}); out.photos++; }
    return out;
  };

  // ---------------------------------------------------------------- account erase
  if (repo && typeof repo.deleteUserCascade === 'function' && !repo.__feedCascade) {
    repo.__feedCascade = true;
    const prev = repo.deleteUserCascade.bind(repo);
    repo.deleteUserCascade = async (user, opts) => {
      const res = await prev(user, opts);
      if (user && user.userId) await FS.forgetUser(soda, user.userId, dropPhoto).catch((e) => logger.warn?.(`[feed] erase: ${e.message}`));
      return res;
    };
  }
  api.forgetUser = (userId) => FS.forgetUser(soda, userId, dropPhoto);

  // ---------------------------------------------------------------- routes
  api.register = ({ r, wrap, requireAdmin }) => {
    const perUser = (req) => req.user?.userId || req.ip;
    const limiter = (windowMs, limit, message) => rateLimit({ windowMs, limit, standardHeaders: 'draft-7', legacyHeaders: false, keyGenerator: perUser, message: { error: message, code: 'RATE_LIMITED' } });
    const readLimiter = limiter(60 * 1000, 180, 'Too many requests. Wait a minute.');
    const writeLimiter = limiter(60 * 1000, 60, 'Too many changes. Wait a minute.');
    const postLimiter = limiter(DAY, 30, 'Too many posts today. Try again tomorrow.');
    const commentLimiter = limiter(60 * 60 * 1000, 60, 'Too many comments. Try again later.');
    const reportLimiter = limiter(DAY, 20, 'Too many reports today. Try again tomorrow.');
    const photoLimiter = limiter(60 * 60 * 1000, 30, 'Too many photos. Try again later.');
    const noStore = (res) => res.set('Cache-Control', 'no-store');
    const gateC = (req, res, next) => (communityOn() ? next() : noStore(res).status(404).json(FEATURE_OFF('communityFeed')));
    const gateR = (req, res, next) => (riderOn() ? next() : noStore(res).status(404).json(FEATURE_OFF('riderFeed')));
    const gateAny = (req, res, next) => (communityOn() || riderOn() ? next() : noStore(res).status(404).json(FEATURE_OFF('communityFeed')));
    const sendErr = (res, e) => {
      if (e instanceof FS.FeedError || e instanceof EV.EventError || e instanceof CR.CrewError || (e && e.name === 'ClubRideError')) {
        return res.status(e.status).json({ error: e.message, code: e.code, ...(e.reason ? { reason: e.reason } : {}), ...(e.field ? { field: e.field } : {}) });
      }
      if (e instanceof A.AvatarError) return res.status(e.status || 400).json({ error: e.message, code: e.code });
      throw e;
    };
    const crewOfReq = async (req) => { const id = String(req.params.crewId || ''); return CR.isCrewId(id) ? CR.getCrew(soda, id) : null; };
    const before = (req) => { const b = Number(req.query.before); return Number.isFinite(b) && b > 0 ? b : 0; };

    // ---- community follows
    r.get('/crews/:crewId/follow', gateC, readLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return noStore(res).status(404).json(NOT_FOUND);
      const rel = await crewRel(crew, req.user.userId);
      if (!rel.member && !rel.publicCrew) return noStore(res).status(404).json(NOT_FOUND);
      const f = await FS.followOf(soda, crew.crewId, req.user.userId);
      const since = clock() - DAY;
      const today = rel.manager ? (await FS.postsSince(soda, { scope: 'crew', crewId: crew.crewId }, since)).filter((p) => p.kind !== 'TRIP') : [];
      noStore(res).json({
        ok: true, canFollow: rel.publicCrew && !rel.blocked, following: !!f, level: FS.levelOf(f, clock()), mutedUntil: f && f.level === 'MUTED' ? f.mutedUntil : 0,
        followers: rel.publicCrew ? (await FS.followersOf(soda, crew.crewId)).length : 0, member: rel.member, canPost: rel.manager,
        notifiedToday: today.filter((p) => p.notified).length, notifiedMax: FS.LIMITS.CREW_NOTIFIED_PER_DAY,
      });
    }));
    r.put('/crews/:crewId/follow', gateC, writeLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return res.status(404).json(NOT_FOUND);
      if (CR.visibilityOf(crew) !== 'public') return res.status(409).json({ error: 'Only public communities can be followed.', code: 'NOT_FOLLOWABLE' });
      if (await F.blockedEither(soda, req.user.userId, crew.adminId).catch(() => true)) return res.status(404).json(NOT_FOUND);
      try {
        const prev = await FS.followOf(soda, crew.crewId, req.user.userId);
        const level = req.body && req.body.level ? String(req.body.level) : (prev ? prev.level : 'TRIPS');
        const f = await FS.setFollow(soda, crew.crewId, req.user.userId, level, clock());
        noStore(res).json({ ok: true, following: true, level: f.level, mutedUntil: f.mutedUntil || 0 });
      } catch (e) { sendErr(res, e); }
    }));
    r.delete('/crews/:crewId/follow', gateC, writeLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return res.status(404).json(NOT_FOUND);
      await FS.unfollow(soda, crew.crewId, req.user.userId);
      noStore(res).json({ ok: true, following: false });
    }));
    r.get('/me/follows/communities', gateC, readLimiter, wrap(async (req, res) => {
      const follows = await FS.followsBy(soda, req.user.userId);
      const crewOf = crewsCache();
      const out = [];
      for (const f of follows) {
        const c = await crewOf(f.crewId);
        if (!c || CR.visibilityOf(c) !== 'public') continue;
        out.push({ crew: crewCard(c), level: FS.levelOf(f, clock()), mutedUntil: f.level === 'MUTED' ? f.mutedUntil : 0, at: f.at });
      }
      out.sort((a, b) => a.crew.name.localeCompare(b.crew.name));
      noStore(res).json({ ok: true, follows: out, notices: await FS.noticePrefsOf(soda, req.user.userId) });
    }));
    r.get('/me/community-notices', gateC, readLimiter, wrap(async (req, res) => { noStore(res).json({ ok: true, ...(await FS.noticePrefsOf(soda, req.user.userId)), max: FS.LIMITS.NOTICE_CAP_MAX }); }));
    r.put('/me/community-notices', gateC, writeLimiter, wrap(async (req, res) => {
      try { noStore(res).json({ ok: true, ...(await FS.setNoticePrefs(soda, req.user.userId, req.body)) }); } catch (e) { sendErr(res, e); }
    }));

    // ---- community posts
    r.get('/feed/communities', gateC, readLimiter, wrap(async (req, res) => {
      const me = req.user.userId;
      const follows = await FS.followsBy(soda, me);
      const member = (await CR.membershipsOf(soda, me).catch(() => [])).map((m) => m.crewId);
      const ids = [...new Set([...follows.map((f) => f.crewId), ...member])];
      const posts = ids.length ? await FS.postsIn(soda, 'crewId', ids, { scope: 'crew', state: 'OK' }, { before: before(req), limit: FS.LIMITS.PAGE * 3 }) : [];
      const crewOf = crewsCache();
      const memberSet = new Set(member);
      const visible = [];
      for (const p of posts) {
        const c = await crewOf(p.crewId);
        if (!c) continue;
        if (!memberSet.has(p.crewId) && CR.visibilityOf(c) !== 'public') continue; // went private: gone from followers' feeds
        if (!memberSet.has(p.crewId) && await F.blockedEither(soda, me, c.adminId).catch(() => true)) continue;
        visible.push(p);
      }
      const page = visible.slice(0, FS.LIMITS.PAGE);
      noStore(res).json({ ok: true, items: await postViews(FS.foldFeed(page), me), communities: ids.length, next: page.length === FS.LIMITS.PAGE ? page[page.length - 1].at : null });
    }));
    r.get('/crews/:crewId/posts', gateC, readLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return noStore(res).status(404).json(NOT_FOUND);
      const rel = await crewRel(crew, req.user.userId);
      if (!rel.member && (!rel.publicCrew || rel.blocked)) return noStore(res).status(404).json(NOT_FOUND);
      const posts = await FS.postsWhere(soda, { scope: 'crew', crewId: crew.crewId, state: 'OK' }, { before: before(req), limit: FS.LIMITS.PAGE });
      noStore(res).json({ ok: true, items: await postViews(posts.filter((p) => !p.dupOf || rel.manager), req.user.userId), next: posts.length === FS.LIMITS.PAGE ? posts[posts.length - 1].at : null });
    }));
    r.post('/crews/:crewId/posts', gateC, postLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return res.status(404).json(NOT_FOUND);
      const rel = await crewRel(crew, req.user.userId);
      if (!rel.manager) return res.status(403).json({ error: 'Only the community admins and co-admins post here.', code: 'NOT_CREW_ADMIN' });
      try {
        const b = FS.validatePost(req.body, 'crew');
        const t = clock();
        // TRIP posts (made by the gateway when a ride is listed) do not use up the admins' 3 notified posts a day.
        const today = (await FS.postsSince(soda, { scope: 'crew', crewId: crew.crewId }, t - DAY)).filter((p) => p.kind !== 'TRIP');
        if (today.length >= FS.LIMITS.CREW_POSTS_PER_DAY) return res.status(429).json({ error: `A community can post up to ${FS.LIMITS.CREW_POSTS_PER_DAY} times a day.`, code: 'POST_LIMIT' });
        const dup = b.text ? today.find((p) => p.state === 'OK' && FS.sameText(p.text, b.text) && !p.dupOf) : null;
        if (dup && !b.force) return res.status(409).json({ error: `This looks like a post from ${whenLabel(dup.at)}. Edit that post instead, or post anyway without a notice.`, code: 'DUPLICATE_POST', postId: dup.postId });
        if (b.rideId && !(await CR.getRide(soda, crew.crewId, b.rideId))) return res.status(400).json({ error: 'That ride is not in this community.', code: 'FEED_FIELD', field: 'rideId' });
        const notifiedToday = today.filter((p) => p.notified).length;
        const notify = b.notify && !dup && notifiedToday < FS.LIMITS.CREW_NOTIFIED_PER_DAY && CR.visibilityOf(crew) === 'public';
        const post = await FS.insertPost(soda, { scope: 'crew', crewId: crew.crewId, authorId: req.user.userId, kind: b.kind, text: b.text, photoIds: b.photoIds, rideId: b.rideId, audience: 'crew', notified: notify, dupOf: dup ? dup.postId : null, state: 'OK', likeCount: 0, commentCount: 0, reportCount: 0, at: t });
        try { await attachPhotos(req.user.userId, b.photoIds, post.postId); } catch (e) { await FS.deletePost(soda, post); throw e; }
        if (notify) {
          const followers = (await FS.followersOf(soda, crew.crewId)).map((f) => f.userId).filter((x) => x !== req.user.userId);
          communityNotice(crew.crewId, followers, 'post', 'COMMUNITY_POST', { title: crew.name, body: b.text ? b.text.slice(0, 140) : 'New photos', data: { crewId: crew.crewId, postId: post.postId } }).catch(() => {});
        }
        res.status(201).json({ ok: true, post: (await postViews([post], req.user.userId))[0], notified: notify, notifiedToday: notifiedToday + (notify ? 1 : 0), notifiedMax: FS.LIMITS.CREW_NOTIFIED_PER_DAY });
      } catch (e) { sendErr(res, e); }
    }));
    r.delete('/crews/:crewId/posts/:postId', gateC, writeLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      if (!crew || !post || post.scope !== 'crew' || post.crewId !== crew.crewId) return res.status(404).json(NOT_FOUND);
      const rel = await crewRel(crew, req.user.userId);
      if (!rel.manager && post.authorId !== req.user.userId) return res.status(403).json({ error: 'Only the community admins and co-admins can do this.', code: 'NOT_CREW_ADMIN' });
      if (post.kind === 'TRIP' && post.rideId) await RR.patchRide(soda, post.rideId, (cur) => ({ ...cur, feedPostId: 'removed' }), clock()).catch(() => {});
      await FS.deletePost(soda, post, dropPhoto);
      res.json({ ok: true });
    }));
    r.post('/crews/:crewId/report', gateC, reportLimiter, wrap(async (req, res) => {
      const crew = await crewOfReq(req);
      if (!crew) return res.status(404).json(NOT_FOUND);
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      if (!FS.CREW_REPORT_REASONS.includes(b.reason)) return res.status(400).json({ error: 'Pick a reason.', code: 'BAD_REASON' });
      const note = CR.cleanText(typeof b.note === 'string' ? b.note : '').slice(0, FS.LIMITS.REPORT_NOTE_MAX);
      const n = await FS.addReport(soda, { targetType: 'CREW', targetId: crew.crewId, crewId: crew.crewId, userId: req.user.userId, reason: b.reason, note }, clock());
      if (b.unfollow === true) await FS.unfollow(soda, crew.crewId, req.user.userId);
      if (n === 3) logger.info?.(`[feed] community ${crew.crewId} has 3 reports`);
      res.status(201).json({ ok: true, unfollowed: b.unfollow === true });
    }));

    // ---- rider posts
    r.get('/feed/riders', gateR, readLimiter, wrap(async (req, res) => {
      const me = req.user.userId;
      const followees = (await FS.riderFollowees(soda, me)).map((f) => f.followeeId);
      const friends = [...(await F.relationsOf(soda, me).catch(() => new Map())).entries()].filter(([, v]) => v === 'FRIENDS').map(([k]) => k);
      const authors = [...new Set([me, ...followees, ...friends])];
      const posts = await FS.postsIn(soda, 'authorId', authors, { scope: 'rider', state: 'OK' }, { before: before(req), limit: FS.LIMITS.PAGE * 2 });
      const users = await usersByIds(authors);
      const fset = new Set(followees); const frset = new Set(friends);
      const visible = [];
      for (const p of posts) {
        if (gone(users.get(p.authorId))) continue;
        const rel = { self: p.authorId === me, follows: fset.has(p.authorId), friends: frset.has(p.authorId), blocked: p.authorId !== me && await F.blockedEither(soda, me, p.authorId).catch(() => true) };
        if (FS.canSeeRiderPost(p, rel)) visible.push(p);
        if (visible.length >= FS.LIMITS.PAGE) break;
      }
      noStore(res).json({ ok: true, items: await postViews(visible, me), following: followees.length, next: visible.length === FS.LIMITS.PAGE ? visible[visible.length - 1].at : null });
    }));
    r.post('/feed/rider-posts', gateR, postLimiter, wrap(async (req, res) => {
      try {
        const b = FS.validatePost(req.body, 'rider');
        const t = clock();
        const today = await FS.postsSince(soda, { scope: 'rider', authorId: req.user.userId }, t - DAY);
        if (today.length >= FS.LIMITS.RIDER_POSTS_PER_DAY) return res.status(429).json({ error: `You can post up to ${FS.LIMITS.RIDER_POSTS_PER_DAY} times a day.`, code: 'POST_LIMIT' });
        if (b.text && today.some((p) => FS.sameText(p.text, b.text))) return res.status(409).json({ error: 'You posted this already today.', code: 'DUPLICATE_POST' });
        const post = await FS.insertPost(soda, { scope: 'rider', crewId: null, authorId: req.user.userId, kind: b.kind, text: b.text, photoIds: b.photoIds, rideId: null, route: b.route, audience: b.audience, notified: false, dupOf: null, state: 'OK', likeCount: 0, commentCount: 0, reportCount: 0, at: t });
        try { await attachPhotos(req.user.userId, b.photoIds, post.postId); } catch (e) { await FS.deletePost(soda, post); throw e; }
        res.status(201).json({ ok: true, post: (await postViews([post], req.user.userId))[0] });
      } catch (e) { sendErr(res, e); }
    }));
    r.delete('/feed/rider-posts/:postId', gateR, writeLimiter, wrap(async (req, res) => {
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      if (!post || post.scope !== 'rider' || post.authorId !== req.user.userId) return res.status(404).json(NOT_FOUND);
      await FS.deletePost(soda, post, dropPhoto);
      res.json({ ok: true });
    }));
    const targetUser = async (req) => {
      const id = String(req.params.userId || '');
      if (!/^[A-Za-z0-9_-]{4,64}$/.test(id)) return null;
      const u = await repo.findUserById(id).catch(() => null);
      if (gone(u)) return null;
      if (id !== req.user.userId && await F.blockedEither(soda, req.user.userId, id).catch(() => true)) return null;
      return u;
    };
    r.get('/riders/id/:userId/posts', gateR, readLimiter, wrap(async (req, res) => {
      const u = await targetUser(req);
      if (!u) return noStore(res).status(404).json(NOT_FOUND);
      const rel = await riderRel(u.userId, req.user.userId);
      const posts = (await FS.postsWhere(soda, { scope: 'rider', authorId: u.userId }, { before: before(req), limit: FS.LIMITS.PAGE })).filter((p) => FS.canSeeRiderPost(p, rel));
      noStore(res).json({ ok: true, items: await postViews(posts, req.user.userId) });
    }));
    r.get('/riders/id/:userId/follow', gateR, readLimiter, wrap(async (req, res) => {
      const u = await targetUser(req);
      if (!u) return noStore(res).status(404).json(NOT_FOUND);
      const following = u.userId !== req.user.userId && !!(await FS.riderFollowOf(soda, u.userId, req.user.userId));
      noStore(res).json({ ok: true, self: u.userId === req.user.userId, following, followers: await FS.riderFollowerCount(soda, u.userId) });
    }));
    r.put('/riders/id/:userId/follow', gateR, writeLimiter, wrap(async (req, res) => {
      const u = await targetUser(req);
      if (!u) return res.status(404).json(NOT_FOUND);
      try { await FS.followRider(soda, u.userId, req.user.userId, clock()); } catch (e) { return sendErr(res, e); }
      noStore(res).json({ ok: true, following: true, followers: await FS.riderFollowerCount(soda, u.userId) });
    }));
    r.delete('/riders/id/:userId/follow', gateR, writeLimiter, wrap(async (req, res) => {
      const id = String(req.params.userId || '');
      await FS.unfollowRider(soda, id, req.user.userId);
      noStore(res).json({ ok: true, following: false });
    }));

    // ---- both scopes
    const loadPost = async (req) => {
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      return post && await canSee(post, req.user.userId) ? post : null;
    };
    r.get('/feed/posts/:postId', gateAny, readLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post) return noStore(res).status(404).json(NOT_FOUND);
      noStore(res).json({ ok: true, post: (await postViews([post], req.user.userId))[0] });
    }));
    r.post('/feed/posts/:postId/like', gateAny, writeLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post) return res.status(404).json(NOT_FOUND);
      const on = !(req.body && req.body.on === false);
      const n = await FS.setLike(soda, post, req.user.userId, on, clock());
      noStore(res).json({ ok: true, liked: on, likeCount: n });
    }));
    // v3.62 clean-up: comments on community posts too (canSee applies each scope's switch and audience).
    const canModerate = async (post, userId) => post.authorId === userId
      || (post.scope === 'crew' && CR.canManage(await CR.memberOf(soda, post.crewId, userId).catch(() => null)));
    r.get('/feed/posts/:postId/comments', gateAny, readLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post) return noStore(res).status(404).json(NOT_FOUND);
      const mod = await canModerate(post, req.user.userId);
      const list = (await FS.commentsOf(soda, post.postId)).filter((c) => c.state === 'OK' || c.userId === req.user.userId);
      const users = await usersByIds(list.map((c) => c.userId));
      const out = [];
      for (const c of list) {
        const u = users.get(c.userId);
        if (gone(u)) continue;
        if (c.userId !== req.user.userId && await F.blockedEither(soda, req.user.userId, c.userId).catch(() => true)) continue;
        out.push({ commentId: c.commentId, text: c.text, at: c.at, state: c.state, author: { userId: c.userId, name: shortName(u), avatarUrl: avatarOf(u) }, mine: c.userId === req.user.userId, canDelete: c.userId === req.user.userId || mod });
      }
      noStore(res).json({ ok: true, comments: out });
    }));
    r.post('/feed/posts/:postId/comments', gateAny, commentLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post) return res.status(404).json(NOT_FOUND);
      try {
        const text = FS.feedText(req.body && req.body.text, FS.LIMITS.COMMENT_MAX, post.kind === 'QUESTION' ? 'Your answer' : 'Comment', { required: true });
        if (await FS.commentsTodayBy(soda, req.user.userId, clock()) >= FS.LIMITS.COMMENTS_PER_DAY) return res.status(429).json({ error: 'Too many comments today.', code: 'COMMENT_LIMIT' });
        const c = await FS.addComment(soda, post, req.user.userId, text, clock());
        if (post.authorId !== req.user.userId) {
          const who = shortName(await repo.findUserById(req.user.userId).catch(() => null));
          push([post.authorId], 'FEED_COMMENT', { title: post.kind === 'QUESTION' ? `${who} answered your question` : `${who} commented on your post`, body: text.slice(0, 120), data: { postId: post.postId }, fromUserId: req.user.userId });
        }
        res.status(201).json({ ok: true, comment: { commentId: c.commentId, text: c.text, at: c.at, state: c.state, mine: true, canDelete: true } });
      } catch (e) { sendErr(res, e); }
    }));
    r.delete('/feed/posts/:postId/comments/:commentId', gateAny, writeLimiter, wrap(async (req, res) => {
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      const c = await FS.getComment(soda, String(req.params.commentId || ''));
      if (!post || !c || c.postId !== post.postId) return res.status(404).json(NOT_FOUND);
      if (c.userId !== req.user.userId && !(await canModerate(post, req.user.userId))) return res.status(403).json({ error: 'Only the writer, the post\'s rider or a community admin can delete this.', code: 'NOT_ALLOWED' });
      await FS.removeComment(soda, post, c);
      res.json({ ok: true });
    }));
    r.post('/feed/posts/:postId/comments/:commentId/report', gateAny, reportLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      const c = await FS.getComment(soda, String(req.params.commentId || ''));
      if (!post || !c || c.postId !== post.postId) return res.status(404).json(NOT_FOUND);
      const reason = FS.POST_REPORT_REASONS.includes(req.body && req.body.reason) ? req.body.reason : null;
      if (!reason) return res.status(400).json({ error: 'Pick a reason.', code: 'BAD_REASON' });
      const n = await FS.addReport(soda, { targetType: 'COMMENT', targetId: c.commentId, postId: post.postId, userId: req.user.userId, reason, note: '' }, clock());
      if (n >= FS.LIMITS.REPORTS_TO_HIDE && c.state === 'OK') {
        const { key, ...v } = c; await soda.replace(FS.COLL.comments, key, { ...v, state: 'HIDDEN', reportCount: n, hiddenAt: clock() });
        await FS.recount(soda, post, 'commentCount', FS.COLL.comments, { state: 'OK' });
      }
      res.status(201).json({ ok: true });
    }));
    r.post('/feed/posts/:postId/report', gateAny, reportLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post) return res.status(404).json(NOT_FOUND);
      if (post.authorId === req.user.userId) return res.status(409).json({ error: 'This is your own post.', code: 'OWN_POST' });
      const b = req.body && typeof req.body === 'object' ? req.body : {};
      if (!FS.POST_REPORT_REASONS.includes(b.reason)) return res.status(400).json({ error: 'Pick a reason.', code: 'BAD_REASON' });
      const note = CR.cleanText(typeof b.note === 'string' ? b.note : '').slice(0, FS.LIMITS.REPORT_NOTE_MAX);
      const n = await FS.addReport(soda, { targetType: 'POST', targetId: post.postId, postId: post.postId, crewId: post.crewId, userId: req.user.userId, reason: b.reason, note }, clock());
      // A post showing a minor is hidden at once; any post with 3 reports is hidden until the team looks.
      if (post.state === 'OK' && (b.reason === 'MINOR' || n >= FS.LIMITS.REPORTS_TO_HIDE)) await FS.savePost(soda, { ...post, state: 'HIDDEN', reportCount: n, hiddenAt: clock(), hiddenFor: b.reason === 'MINOR' ? 'MINOR' : 'REPORTS' });
      res.status(201).json({ ok: true });
    }));
    r.get('/feed/posts/:postId/route', gateR, readLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post || !post.route) return noStore(res).status(404).json(NOT_FOUND);
      const u = await repo.findUserById(post.authorId).catch(() => null);
      noStore(res).json({ ok: true, route: { ...post.route, byName: shortName(u) } });
    }));
    r.post('/feed/posts/:postId/save', gateR, writeLimiter, wrap(async (req, res) => {
      const post = await loadPost(req);
      if (!post || !post.route) return res.status(404).json(NOT_FOUND);
      if ((await FS.savesBy(soda, req.user.userId)).length >= 200) return res.status(409).json({ error: 'You saved the most routes you can. Remove one first.', code: 'SAVE_LIMIT' });
      await FS.setSave(soda, post, req.user.userId, true, clock());
      noStore(res).json({ ok: true, saved: true });
    }));
    r.delete('/feed/posts/:postId/save', gateR, writeLimiter, wrap(async (req, res) => {
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      if (post) await FS.setSave(soda, post, req.user.userId, false, clock());
      noStore(res).json({ ok: true, saved: false });
    }));
    r.get('/me/saved-routes', gateR, readLimiter, wrap(async (req, res) => {
      const saves = await FS.savesBy(soda, req.user.userId);
      const out = [];
      for (const s of saves) {
        const post = await FS.getPost(soda, s.postId);
        if (!post || !post.route || !(await canSee(post, req.user.userId))) continue; // deleted / hidden / blocked: gone
        const u = await repo.findUserById(post.authorId).catch(() => null);
        out.push({ postId: post.postId, title: post.route.title || post.text.slice(0, 60), km: post.route.km, durationMin: post.route.durationMin, byName: shortName(u), points: FS.previewPoints(post.route.points), savedAt: s.at });
      }
      noStore(res).json({ ok: true, routes: out });
    }));

    // ---- photos
    const rawPhoto = express.raw({ type: () => true, limit: A.MAX_BYTES });
    r.post('/feed/photos', gateAny, photoLimiter, (req, res, next) => {
      if (req.is('application/json') || req.is('multipart/form-data')) return res.status(415).json({ error: 'Send the photo bytes as image/jpeg, image/png or image/webp.', code: 'UNSUPPORTED_PHOTO' });
      rawPhoto(req, res, (err) => {
        if (!err) return next();
        if (err.type === 'entity.too.large') return res.status(413).json({ error: 'This photo is too large (up to 2 MB).', code: 'PHOTO_TOO_LARGE' });
        return res.status(400).json({ error: 'The photo did not arrive complete. Please try again.', code: 'NO_PHOTO' });
      });
    }, wrap(async (req, res) => {
      try {
        const d = await savePhoto(req.user.userId, req.body);
        noStore(res).status(201).json({ ok: true, photoId: d.photoId, url: `/api/feed/photos/${d.photoId}`, width: d.width, height: d.height });
      } catch (e) { sendErr(res, e); }
    }));
    r.get('/feed/photos/:photoId', gateAny, readLimiter, wrap(async (req, res) => {
      const d = await photoDoc(String(req.params.photoId || ''));
      if (!d) return noStore(res).status(404).json(NOT_FOUND);
      const admin = req.user.role === 'MASTER_ADMIN';
      let ok = admin || d.userId === req.user.userId;
      if (!ok && d.postId) ok = await canSee(await FS.getPost(soda, d.postId), req.user.userId);
      if (!ok) return noStore(res).status(404).json(NOT_FOUND);
      let data = null;
      if (d.store === 'par' && os) data = await os.get(`${PHOTO_PREFIX}${d.photoId}.${d.ext}`).catch(() => null);
      else if (d.data) data = Buffer.from(d.data, 'base64');
      if (!data) return noStore(res).status(404).json(NOT_FOUND);
      res.set('Cache-Control', 'private, max-age=3600').set('Content-Type', d.mime).set('Content-Disposition', 'inline').set('X-Content-Type-Options', 'nosniff').set('X-Robots-Tag', 'noindex').send(data);
    }));

    // ---- events
    r.get('/events', gateC, readLimiter, wrap(async (req, res) => {
      const t = clock();
      const filter = EV.parseFilter(req.query || {}, t);
      const community = filter.source === 'operator' ? [] : await communityCards(req.user.userId, filter);
      const others = filter.source === 'community' ? [] : await EV.cardsFromSources({ viewerId: req.user.userId, filter, now: t });
      noStore(res).json({ ok: true, events: EV.filterCards([...community, ...others], filter), sources: ['community', ...EV.sourceNames()] });
    }));
    const loadRide = async (req) => {
      const crew = await crewOfReq(req);
      if (!crew) return null;
      const ride = await CR.getRide(soda, crew.crewId, String(req.params.rideId || ''));
      if (!ride || !(await rideVisible(crew, ride, req.user.userId))) return null;
      return { crew, ride };
    };
    r.post('/events/:crewId/:rideId/interest', gateC, writeLimiter, wrap(async (req, res) => {
      const found = await loadRide(req);
      if (!found) return res.status(404).json(NOT_FOUND);
      const { ride } = found;
      if (ride.hostId === req.user.userId) return res.status(409).json({ error: 'You host this ride.', code: 'HOST_RIDE' });
      const on = !(req.body && req.body.on === false);
      try {
        if (on) await CR.answerRide(soda, ride, req.user.userId, 'INTERESTED', clock());
        else await soda.removeWhere(CR.COLLECTIONS.rsvps, { rsvpKey: `${ride.rideId}|${req.user.userId}` });
      } catch (e) { return sendErr(res, e); }
      const n = (await CR.rsvpsOf(soda, ride.rideId)).filter((a) => a.answer === 'INTERESTED' && a.userId !== ride.hostId).length;
      noStore(res).json({ ok: true, interested: on, interestedCount: n });
    }));
    const manageRide = async (req) => {
      const found = await loadRide(req);
      if (!found || !found.ride.club) return null;
      const rel = await crewRel(found.crew, req.user.userId);
      return found.ride.hostId === req.user.userId || rel.manager ? found : false;
    };
    r.get('/crews/:crewId/rides/:rideId/early-join', gateC, readLimiter, wrap(async (req, res) => {
      const found = await manageRide(req);
      if (found === null) return noStore(res).status(404).json(NOT_FOUND);
      if (found === false) return noStore(res).status(403).json({ error: 'Only the host and the club admins can do this.', code: 'NOT_RIDE_HOST' });
      const ej = found.ride.earlyJoin || { on: false };
      const signups = await RR.signupsOf(soda, found.ride.rideId);
      noStore(res).json({ ok: true, earlyJoin: ej, maxSeats: EV.maxEarlySeats(found.ride.club.seats), seats: found.ride.club.seats, taken: ej.on ? earlyTakenOf(signups, ej) : 0, phase: EV.earlyPhase(ej, clock()), windowMaxHours: 48 });
    }));
    r.put('/crews/:crewId/rides/:rideId/early-join', gateC, writeLimiter, wrap(async (req, res) => {
      const found = await manageRide(req);
      if (found === null) return res.status(404).json(NOT_FOUND);
      if (found === false) return res.status(403).json({ error: 'Only the host and the club admins can do this.', code: 'NOT_RIDE_HOST' });
      if (found.ride.status !== 'PLANNED') return res.status(409).json({ error: 'This ride was cancelled.', code: 'RIDE_CANCELLED' });
      try {
        const ej = EV.validateEarlyJoin(req.body, { seatsTotal: found.ride.club.seats, startAt: found.ride.startAt, now: clock(), prev: found.ride.earlyJoin || null });
        const fresh = await RR.patchRide(soda, found.ride.rideId, (cur) => ({ ...cur, earlyJoin: ej, feedNotices: { ...(cur.feedNotices || {}), earlyOpenAt: 0, everyoneAt: 0 } }), clock());
        noStore(res).json({ ok: true, earlyJoin: fresh.earlyJoin, phase: EV.earlyPhase(fresh.earlyJoin, clock()) });
      } catch (e) { sendErr(res, e); }
    }));

    // ---- web admin
    r.get('/admin/feed/reports', requireAdmin, wrap(async (req, res) => {
      const hidden = (await soda.query(FS.COLL.posts, { state: 'HIDDEN' }, { limit: 200 })).map((x) => x.value);
      const crewReports = await FS.reportsWhere(soda, { targetType: 'CREW' }, 300);
      const byCrew = new Map();
      for (const rep of crewReports) { const e = byCrew.get(rep.crewId) || { crewId: rep.crewId, count: 0, reasons: {} }; e.count++; e.reasons[rep.reason] = (e.reasons[rep.reason] || 0) + 1; byCrew.set(rep.crewId, e); }
      const crewOf = crewsCache();
      const crews = [];
      for (const e of byCrew.values()) { const c = await crewOf(e.crewId); crews.push({ ...e, name: c ? c.name : '(removed)' }); }
      // v3.62: comments hidden after 3 reports. Text, report count, reasons (counts), dates and the post id only:
      // never the writer, the reporters or their notes.
      const hiddenComments = (await soda.query(FS.COLL.comments, { state: 'HIDDEN' }, { limit: 200 })).map((x) => x.value);
      const comments = [];
      for (const c of hiddenComments.sort((a, b) => (b.hiddenAt || b.at || 0) - (a.hiddenAt || a.at || 0))) {
        const reasons = {};
        for (const rep of await FS.reportsWhere(soda, { targetId: c.commentId }, 100)) reasons[rep.reason] = (reasons[rep.reason] || 0) + 1;
        comments.push({ commentId: c.commentId, postId: c.postId, text: c.text, reportCount: c.reportCount || 0, reasons, at: c.at, hiddenAt: c.hiddenAt || 0 });
      }
      noStore(res).json({
        ok: true,
        comments,
        posts: hidden.map((p) => ({ postId: p.postId, scope: p.scope, kind: p.kind, text: p.text, photos: (p.photoIds || []).map((id) => `/api/feed/photos/${id}`), reportCount: p.reportCount || 0, hiddenFor: p.hiddenFor || null, at: p.at })),
        communities: crews.sort((a, b) => b.count - a.count),
      });
    }));
    r.post('/admin/feed/posts/:postId/review', requireAdmin, wrap(async (req, res) => {
      const post = await FS.getPost(soda, String(req.params.postId || ''));
      if (!post) return res.status(404).json(NOT_FOUND);
      const action = req.body && req.body.action;
      if (action === 'restore') { await FS.savePost(soda, { ...post, state: 'OK', reviewedAt: clock() }); await soda.removeWhere(FS.COLL.reports, { targetId: post.postId }); }
      else if (action === 'remove') await FS.deletePost(soda, post, dropPhoto);
      else return res.status(400).json({ error: 'Send action restore or remove.', code: 'BAD_ACTION' });
      res.json({ ok: true });
    }));
    // v3.62: restore (reports cleared, so it is not hidden again at once) or remove a hidden comment.
    r.post('/admin/feed/comments/:commentId/review', requireAdmin, wrap(async (req, res) => {
      const c = await FS.getComment(soda, String(req.params.commentId || ''));
      if (!c) return res.status(404).json(NOT_FOUND);
      const action = req.body && req.body.action;
      if (!['restore', 'remove'].includes(action)) return res.status(400).json({ error: 'Send action restore or remove.', code: 'BAD_ACTION' });
      const post = await FS.getPost(soda, c.postId);
      if (action === 'restore') {
        const { key, ...v } = c;
        await soda.replace(FS.COLL.comments, key, { ...v, state: 'OK', reportCount: 0, hiddenAt: 0, reviewedAt: clock() });
        await soda.removeWhere(FS.COLL.reports, { targetId: c.commentId });
        if (post) await FS.recount(soda, post, 'commentCount', FS.COLL.comments, { state: 'OK' });
      } else await FS.removeComment(soda, post, c);
      res.json({ ok: true });
    }));
  };

  return api;
}

module.exports = { createFeed, whenLabel };
