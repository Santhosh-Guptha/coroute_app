'use strict';
/**
 * v3.64 push catalogue: every push type the gateway sends, its category, delivery defaults and rules.
 * One place for the policy (src/notification_prefs.js) and the FCM defaults (src/push.js buildMessage).
 * The full table with texts, taps and owners: docs/push_catalogue_v364.md. The app mirrors the categories in
 * lib/domain/notify/notification_categories.dart (the same ids).
 *
 * Fields per type:
 *   cat           category id (CATEGORIES); the rider can turn a category off, except `safety`
 *   prio          FCM priority 'high' | 'normal'
 *   ttl           seconds an undelivered push is kept by FCM
 *   quietExempt   true = sent with sound even inside the rider's quiet hours (time-critical)
 *   lockOn        true = sent even when the rider turned its category off (security / ride-critical)
 *   ownQuiet      true = the sender already applies quiet hours itself (src/trip_plans.js queue)
 *   digestMs      noisy kinds: the first push goes at once, later ones in the window become one summary push
 * Safety pushes (GROUP_SOS*) keep their own urgent path in push.js (never throttled, never muted, never quiet).
 */

const MIN = 60;
const HOUR = 3600;
const DAY = 24 * HOUR;

const CATEGORIES = Object.freeze([
  { id: 'safety', label: 'Safety alerts', locked: true },
  { id: 'rides', label: 'Rides and trips' },
  { id: 'messages', label: 'Messages' },
  { id: 'social', label: 'Friends and crews' },
  { id: 'community', label: 'Community' },
  { id: 'reviews', label: 'Reviews and points' },
  { id: 'account', label: 'Account and security' },
  { id: 'plan', label: 'Plan' },
  { id: 'updates', label: 'Updates and news' },
]);
const CATEGORY_IDS = Object.freeze(CATEGORIES.map((c) => c.id));

const t = (cat, prio, ttl, extra = {}) => Object.freeze({ cat, prio, ttl, ...extra });

const CATALOGUE = Object.freeze({
  // ---- safety (urgent path; listed for the app channel and the docs)
  GROUP_SOS: t('safety', 'high', HOUR, { quietExempt: true, lockOn: true }),
  GROUP_SOS_RESOLVED: t('safety', 'high', HOUR, { quietExempt: true, lockOn: true }),
  SOS_CHECK_ASK: t('safety', 'high', HOUR, { quietExempt: true, lockOn: true }),
  SOS_CLEAR: t('safety', 'high', HOUR, { quietExempt: true, lockOn: true }),

  // ---- rides and trips
  RIDE_INVITE: t('rides', 'high', 30 * MIN),
  RIDE_JOIN_REQUEST: t('rides', 'high', 30 * MIN, { quietExempt: true }),
  RIDE_REGROUP: t('rides', 'high', 30 * MIN, { quietExempt: true, lockOn: true }),
  RIDE_LEAD_CHANGED: t('rides', 'high', HOUR, { quietExempt: true }),
  RIDE_ROLE_CHANGED: t('rides', 'normal', HOUR),
  RIDE_ROUTE_CHANGED: t('rides', 'normal', HOUR, { digestMs: 10 * MIN }),
  RIDE_PAUSED: t('rides', 'normal', HOUR),
  RIDE_RESUMED: t('rides', 'normal', HOUR),
  RIDE_ENDED: t('rides', 'normal', DAY),
  RIDE_WEATHER: t('rides', 'high', HOUR, { quietExempt: true }),
  TRIP_INVITE: t('rides', 'normal', 3 * DAY, { ownQuiet: true }),
  TRIP_RSVP: t('rides', 'normal', DAY, { ownQuiet: true }),
  TRIP_CHANGED: t('rides', 'normal', 3 * DAY, { ownQuiet: true }),
  TRIP_CANCELLED: t('rides', 'normal', 3 * DAY, { ownQuiet: true, lockOn: true }),
  TRIP_REMINDER_EVE: t('rides', 'normal', 12 * HOUR, { ownQuiet: true }),
  TRIP_REMINDER_HOUR: t('rides', 'high', HOUR, { ownQuiet: true }),
  TRIP_MAYBE_NUDGE: t('rides', 'normal', DAY, { ownQuiet: true }),
  TRIP_READY: t('rides', 'high', HOUR, { ownQuiet: true }),
  TRIP_LATE_HOST: t('rides', 'normal', 6 * HOUR, { ownQuiet: true }),
  TRIP_NOT_STARTED: t('rides', 'normal', DAY, { ownQuiet: true }),
  TRIP_STARTED: t('rides', 'high', 2 * HOUR, { ownQuiet: true, lockOn: true }),
  TRIP_HEADING: t('rides', 'normal', HOUR, { ownQuiet: true }),
  TRIP_RUNNING_LATE: t('rides', 'normal', HOUR, { ownQuiet: true }),
  TRIP_MESSAGE: t('rides', 'normal', DAY, { ownQuiet: true }),
  TRIP_CHECKLIST: t('rides', 'normal', 6 * HOUR, { ownQuiet: true }), // v3.57.7 the host's checklist nudge
  // v3.62 trip planner (src/trip_planner.js): ids only in the data (ownerKind, ownerId, rideId, tripId?, crewId?).
  TRIP_PLAN_CHANGED: t('rides', 'normal', 3 * DAY), // one change notice per publish to joined + interested riders
  TRIP_PLAN_B: t('rides', 'high', 12 * HOUR), // the host or trip lead switched a day's Plan B; every rider of that day
  RIDE_ARRIVAL_NUDGE: t('rides', 'normal', 15 * MIN, { ownQuiet: true }), // v3.58 live arrival board nudge
  GATHERING_DELAY: t('rides', 'normal', 10 * MIN, { ownQuiet: true }), // v3.58 meet-up delayed by host

  // ---- messages
  CHAT_MESSAGE: t('messages', 'high', DAY),
  // v3.64 trip chat: one summary push per trip per 10 minutes; skipped for a muted trip or while riding (src/chat.js).
  TRIP_CHAT: t('messages', 'normal', DAY, { digestMs: 10 * MIN }),

  // ---- friends and crews
  FRIEND_REQUEST: t('social', 'normal', 3 * DAY),
  FRIEND_ACCEPTED: t('social', 'normal', 3 * DAY),
  CREW_INVITE: t('social', 'normal', 3 * DAY),
  CREW_JOIN_REQUEST: t('social', 'normal', 3 * DAY),
  CREW_JOIN_APPROVED: t('social', 'normal', 3 * DAY),
  CREW_ROLE_CHANGED: t('social', 'normal', 3 * DAY),
  CREW_REMOVED: t('social', 'normal', 3 * DAY),
  CREW_DELETED: t('social', 'normal', 3 * DAY),
  CLUB_ELIGIBLE: t('social', 'normal', 7 * DAY), // v3.62 "remind me when I qualify" for a club's join conditions

  // ---- community (crew rides, polls, club broadcasts)
  POLL_CREATED: t('community', 'normal', DAY),
  CREW_RIDE_NEW: t('community', 'normal', 3 * DAY),
  CREW_RIDE_ANSWER: t('community', 'normal', DAY, { digestMs: 30 * MIN }),
  CREW_RIDE_CANCELLED: t('community', 'normal', 3 * DAY),
  // v3.62 club-hosted rides (src/club_ride_routes.js): ids and names only, never the meet point.
  CLUB_RIDE_REQUEST: t('community', 'normal', DAY, { digestMs: 30 * MIN }), // the host: someone asked / joined / left
  CLUB_RIDE_DECIDED: t('community', 'normal', 3 * DAY), // the rider: let in, or "Not this time" (never who decided)
  CLUB_RIDE_WAITLIST_SEAT: t('community', 'high', 2 * HOUR, { quietExempt: true }), // a seat is held for 2 hours
  CLUB_RIDE_CHANGED: t('community', 'normal', 3 * DAY), // new date / meet point; review result to the host
  CLUB_RIDE_CANCELLED: t('community', 'normal', 3 * DAY, { lockOn: true }),
  CLUB_RIDE_MESSAGE: t('community', 'normal', DAY),
  // v3.62 operator trips (src/operator_trip_routes.js): ids and names only, never the meet point or a rider's details.
  OPERATOR_NEW_TRIP: t('community', 'normal', 3 * DAY), // followers: a verified operator posted a trip
  OPERATOR_EARLY_JOIN: t('community', 'normal', 2 * DAY), // followers / past riders: early join opened
  OPERATOR_SEAT_REQUEST: t('community', 'normal', DAY, { digestMs: 30 * MIN }), // staff: someone asked / asked to move
  OPERATOR_SEAT_DECIDED: t('rides', 'normal', 3 * DAY), // the rider: confirmed, or "Not this time"
  OPERATOR_SEAT_OFFERED: t('rides', 'high', 2 * HOUR, { quietExempt: true }), // a seat is held (2 h; 24 h after a weather cancel)
  OPERATOR_MOVE_DECIDED: t('rides', 'normal', 3 * DAY),
  OPERATOR_TRIP_CHANGED: t('rides', 'normal', 3 * DAY), // plan / lead change, trips paused, a message from the trip
  OPERATOR_TRIP_CANCELLED: t('rides', 'normal', 3 * DAY, { lockOn: true }),
  OPERATOR_LEAD_HANDOVER: t('rides', 'high', HOUR, { lockOn: true }), // riders in the live ride: who leads now
  // Additive to the SOS paths (the rider's own contacts and 112 first): the trip lead, backup lead and operator ops.
  OPERATOR_OPS_ALERT: t('rides', 'high', 30 * MIN, { quietExempt: true, lockOn: true }),
  // v3.62 community rides (src/crew_ride_hosting.js): a member's ride waits for a crew admin.
  CREW_RIDE_TO_CHECK: t('community', 'normal', 3 * DAY),
  // v3.62 pillion seats (src/crew_ride_pillions.js): ids and short names only, never a pickup spot or phone number.
  PILLION_ASK: t('community', 'normal', 2 * DAY), // someone asks for my seat / a rider offers me one
  PILLION_ANSWER: t('community', 'normal', 2 * DAY), // yes / no thanks / running late
  PILLION_CANCELLED: t('community', 'high', DAY, { quietExempt: true }), // told at once, with other free seats
  PILLION_LOOKING: t('community', 'normal', DAY, { digestMs: 30 * MIN }), // a rider on my ride looks for a seat
  PILLION_REMINDER: t('community', 'normal', DAY), // night-before confirm (2 no-shows in 90 days; never a ban)
  RIDE_BUDDY: t('community', 'normal', 2 * DAY), // a beginner asks for a ride buddy / the answer
  // v3.62 community feed / rider feed / Upcoming trips (src/feed_routes.js). Follow level, per-community mutes and the
  // daily cap (default 3 a day per community) are applied by the sender before this; quiet hours = silent (prefs).
  COMMUNITY_POST: t('community', 'normal', DAY), // a followed community posted (followers on "Trips and posts")
  COMMUNITY_TRIP: t('community', 'normal', 2 * DAY), // a followed community published a public trip
  COMMUNITY_TRIP_EARLY: t('community', 'normal', DAY), // early join opened for you (follower / interested / past rider)
  COMMUNITY_TRIP_SEATS: t('community', 'normal', DAY), // a trip you are interested in has few seats left (once)
  COMMUNITY_TRIP_CHANGED: t('community', 'normal', 3 * DAY), // postponed / route or meet area changed (joined + interested; never capped)
  FEED_COMMENT: t('community', 'normal', DAY, { digestMs: 30 * MIN }), // a comment or an answer on my post

  // ---- reviews and points
  REVIEW_MODERATED: t('reviews', 'normal', 3 * DAY),
  // v3.62 road cred (src/road_cred.js): bragging rights only, never money or prizes.
  PATCH_EARNED: t('reviews', 'normal', 3 * DAY),
  LEVEL_UP: t('reviews', 'normal', 3 * DAY),
  AWARD_WON: t('reviews', 'normal', 3 * DAY),

  // ---- account and security
  SECURITY_NEW_DEVICE: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  SECURITY_PASSWORD_CHANGED: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  SECURITY_EMAIL_CHANGED: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  SECURITY_MFA_CHANGED: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  SECURITY_RECOVERY_USED: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  SECURITY_ACCOUNT_LOCKED: t('account', 'high', DAY, { quietExempt: true, lockOn: true }),
  EMAIL_CONFIRM_REMINDER: t('account', 'normal', DAY),
  DIAG_LOG_REQUEST: t('account', 'normal', 7 * DAY),

  // ---- plan notices (neutral texts only, push.js planNotice)
  SUBSCRIPTION_ACTIVATED: t('plan', 'normal', 3 * DAY),
  SUBSCRIPTION_EXPIRING: t('plan', 'normal', DAY),
  SUBSCRIPTION_EXPIRED: t('plan', 'normal', 3 * DAY),
  SUBSCRIPTION_REVOKED: t('plan', 'normal', 3 * DAY),

  // ---- updates and news
  APP_UPDATE: t('updates', 'normal', 7 * DAY),
  NEWS: t('updates', 'normal', 2 * DAY),
});

function infoOf(type) { return CATALOGUE[type] || null; }
function categoryOf(type) { const i = CATALOGUE[type]; return i ? i.cat : 'updates'; }

module.exports = { CATEGORIES, CATEGORY_IDS, CATALOGUE, infoOf, categoryOf };
