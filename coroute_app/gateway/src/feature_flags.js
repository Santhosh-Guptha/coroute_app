'use strict';
/**
 * 3.55 admin feature switches ("kill switches").
 *
 * The master admin can switch a feature off for EVERY rider at once (a feature that misbehaves in the
 * field is stopped without an app release) and back on again. This is a different thing from
 * ./feature_policy (the settings a ride's lead picks for one ride) and from ./entitlements (what a
 * plan includes): a switch here only ever takes a feature away for everyone, temporarily.
 *
 * Rules:
 *  - The catalog below is the only list of switchable features; an unknown id cannot be stored.
 *  - Core safety (SOS, crash detection, emergency texts, medical ID) is `locked`: always on, can never
 *    be stored off, and the apps never gate it.
 *  - Unknown / missing state means `defaultOn`. A database outage never switches anything off: the
 *    last known state stays (and before the first read, the defaults apply).
 *  - State is one document in subscription_config (k='feature_flags') shared by both gateway VMs:
 *    each node re-reads it at least every 30 s, and a change on one node pokes the other at once over
 *    the live mirror (extension 'ff', which only triggers a re-read: the peer's payload is never
 *    trusted as state).
 *  - Lookups (isOn) are a cached map read, never a DB read, so enforcement costs nothing per message.
 */
const { EventEmitter } = require('events');
const { COLLECTIONS: C } = require('./oracle/repo');

const DOC_KEY = 'feature_flags';
const HISTORY_MAX = 50;
const REASON_MAX = 200;
const FEATURE_OFF = 'FEATURE_OFF';
const FEATURE_OFF_MESSAGE = 'This feature is turned off for now.';
const GROUPS = Object.freeze(['Safety', 'Riding', 'Group', 'Places', 'Community', 'Platform']);

// Owner, 3 Dec 2026: every switch is ON by default (the 3.55-3.62 ones too); only advisoryAlertToggles stays default OFF.
const f = (id, group, label, description, extra = {}) => Object.freeze({ id, group, label, description, defaultOn: true, locked: false, ...extra });
/** Every switchable feature. Order = order in the admin console (grouped by `group`). */
const CATALOG = Object.freeze([
  // ---- Safety: the first four are locked (always on) ----
  f('sos', 'Safety', 'SOS', 'One-tap SOS to the group and emergency contacts.', { locked: true }),
  f('crashDetection', 'Safety', 'Crash detection', 'Detects a likely crash and starts the alarm countdown.', { locked: true }),
  f('emergencySms', 'Safety', 'Emergency texts', 'Texts to emergency contacts during an SOS or crash.', { locked: true }),
  f('medicalId', 'Safety', 'Medical ID', 'Medical details on the lock screen and in an SOS.', { locked: true }),
  f('assistNetwork', 'Safety', 'Nearby rider help', 'Asks riders of other groups close to an emergency to help.'),
  f('guardianLink', 'Safety', 'Ride Guardian', 'Family can follow a ride through a private web link.'),
  // 3.55 solo and guardian safety (docs/features_355/solo_guardian.md)
  f('soloCheckIn', 'Safety', 'Solo check-in timer', 'Texts the emergency contact when a solo rider is overdue at the destination and does not answer.'),
  f('noSignalAhead', 'Safety', 'No-signal ahead', 'Tells the group and guardians before a stretch that had no signal on the rider\'s earlier rides.'),
  f('arrivalMessage', 'Safety', 'Arrival message', 'Guardians get "Arrived safely" once at the end of the ride, then the link stops tracking.'),
  f('publicRiderHelp', 'Safety', 'Help from public riders', 'An SOS also asks riders of nearby public rides who agreed to help.'),
  // ('hornAlert' was removed in 3.55: horn alerts are gone; a stored value is dropped by cleanStored.)
  // v3.58.2 Calm Alerts (docs/NEXT_AGENT_PROMPT_calm_alerts.md section 8): off until the field QA passes.
  // Off always falls back to the older behaviour, never to nothing; a crash countdown is never red early either way.
  f('calmAlerts', 'Safety', 'Calm Alerts', 'Possible falls are checked quietly by the nearest riders before the group gets a red alert.'),
  f('peerCheck', 'Safety', 'Peer check', 'Asks the nearest 1-2 riders "Can you see them?" during a possible fall.'),
  // v3.62 pillion seats (owner, 6 Dec 2026; NEEDS SAFETY REVIEW before release): a crash detected on a rider's phone asks
  // the pillion seated on that bike first in the Calm Alerts peer check; never adds time (no extra wait for the pillion).
  f('pillionPeerCheck', 'Safety', 'Pillion first in the crash check', 'When a crash is detected on the phone of a rider, their pillion is asked first whether the rider is OK. The rider keeps the 10 s veto; no extra waiting time. An SOS of the pillion is always its own alert.'),
  f('lateSosPrompt', 'Safety', 'Late SOS check', 'An SOS saved in a dead zone asks the rider "Still need help?" before it goes out.'),
  f('guardedClose', 'Safety', 'Guarded SOS close', 'Only someone with the rider, nearby, the Lead or an admin can close another rider\'s SOS.'),
  f('allClearText', 'Safety', 'All-clear text', 'Contacts who got an SOS text get an "ALL CLEAR" text after a false alarm.'),
  f('sirenDetector', 'Safety', 'Siren detector', 'Listens for ambulance, police and fire engine sirens, lowers the audio and tells the rider.'),
  // 3.55 phone-only sensor safety (free on every plan, no signal needed; logic on the phone).
  f('fatigueScore', 'Safety', 'Fatigue score', 'Break reminders that adapt to ride time, time of day, short stops and steering wobble.'),
  f('riderDown', 'Safety', 'Rider-down check', '"Bike down?" alarm when the bike falls at a stop and nothing moves for a minute.'),
  f('crashLearning', 'Safety', 'Crash detection that learns', 'Each "I\'m OK" tunes low-speed fall and slide thresholds for that bike. Hard impacts always alarm.'),
  f('mountCheck', 'Safety', 'Phone-mount check', 'Tells the rider once per ride when the phone is not in a handlebar mount.'),
  f('sosBatteryReserve', 'Safety', 'SOS battery reserve', 'Below 10% battery in a ride, pauses extras and sends the last location once.'),
  f('safetyReport', 'Safety', 'Ride safety report', 'Private safety summary after the ride, kept on the phone.'),
  // 3.55 road context (phone-only, every plan)
  f('bendWarning', 'Safety', 'Sharp-bend warning', 'Warns before a sharp bend on the route line when riding too fast for it.'),
  f('speedLimits', 'Safety', 'Smart speed limits', 'Warns when over the road\'s limit, stricter near schools and hospitals.'),
  f('altitudeCare', 'Safety', 'High-altitude care', 'Acclimatisation reminders above 3,000 m and on fast climbs.'),
  f('nightCare', 'Safety', 'Night riding care', 'Earlier break prompts and stronger alerts after sunset.'),
  // Round 4 road & safety intelligence (src/intel/; warnings read anonymous k-anonymous cells, phone-side rules)
  f('hazardAhead', 'Safety', 'Hazard ahead warning', 'Gentle voice and chip 300-500 m before a spot where many riders braked hard, swerved, crashed or raised SOS.'),
  f('longRideNudges', 'Safety', 'Long ride and night nudges', 'A stronger break nudge after 4 hours and a night riding notice (23:00-05:00). The 2 h break reminder is always on.'),
  // ---- Riding ----
  f('roadHazards', 'Riding', 'Live road warnings', 'Potholes and speed breakers reported by the lead, warned to the riders behind.'),
  f('roadHistory', 'Riding', 'Saved road reports', 'Road reports from earlier rides, shown on later rides of the same road.'),
  f('offRouteGroupPrompt', 'Riding', 'Off-route group prompt', 'Asks the group what to do when a rider leaves the planned route.'),
  f('fuelAutoRoute', 'Riding', 'Fuel auto-route', 'One tap to route to the nearest fuel when fuel runs low.'),
  f('weather', 'Riding', 'Weather on the route', 'Rain and dark warnings along the planned route.'),
  f('bleRemote', 'Riding', 'Handlebar remote', 'Bluetooth handlebar buttons for talk and signals (the on-screen SOS always works).'),
  f('engineCare', 'Riding', 'Engine care', 'Service reminders and engine care tips in the garage.'),
  f('rideAnalytics', 'Riding', 'Ride analytics', 'Personal ride numbers and charts after a ride.'),
  f('riskyStretch', 'Riding', 'Risky-stretch heads-up', 'Warns of stretches where many riders brake hard (anonymous, 10 riders or more).'),
  f('roughRoadAhead', 'Riding', 'Rough road ahead', 'Low-priority heads-up before potholes and rough stretches many riders felt (at most one per 5 km).'),
  f('twistyAhead', 'Riding', 'Twisty section ahead', 'Heads-up before twisty roads and ghats on the planned route: slow down.'),
  f('speedAudio', 'Riding', 'Lower music when speeding', 'Lowers music and other audio while the rider is over the speed limit.'),
  f('callAwareAlerts', 'Riding', 'Calls: hold ride voice, let critical alerts through', 'During a phone call ride announcements wait; crash, SOS and other critical alerts still play.'),
  // Voice Commands / Phase 1 build 1 (all default off; safety / SOS never depend on them)
  f('voiceCommands', 'Riding', 'Hands-free voice commands', 'Press the headset or handlebar button (or say "Hey CoRoute") to control ride actions and settings offline.'),
  f('wakePhrase', 'Riding', '"Hey CoRoute" wake phrase', 'Listen for the wake phrase without pressing a button (uses more battery).'),
  f('spokenReports', 'Riding', 'Spoken road reports', 'Any rider can mark road hazards by voice for riders behind.'),
  f('personalAssistant', 'Riding', 'Personal riding assistant', 'Offline spoken answers for fuel range, weather, ETA, sunset, speed limits, contacts and navigation.'),
  // ---- Group ----
  f('rideRoles', 'Group', 'Riding roles', 'Lead, middle and sweeper roles, swaps and role prompts.'),
  f('autoRoles', 'Group', 'Automatic roles', 'Roles follow the riders\' order along the route.'),
  f('intercom', 'Group', 'Group talk', 'Push-to-talk voice with the group.'),
  f('groupFuel', 'Group', 'Group fuel stop', 'Shares fuel range so the group stops before anyone runs dry.'),
  f('publicRide', 'Group', 'Public ride', 'Shows the ride to nearby riders, safe contact and shared road warnings.'),
  f('discovery', 'Group', 'Nearby groups', 'Tells a group when another CoRoute group rides close by.'),
  f('voiceCleanup', 'Group', 'Intercom voice cleanup: noise, wind and breath', 'Removes engine noise, wind and breathing from group talk before it is sent.'),
  f('riderVehicleLive', 'Group', 'Live bike change', 'Changing the active garage bike in a ride updates the colour and model the group sees at once.'),
  f('vehicleSwap', 'Group', 'Bike swap', 'Two riders swap bikes mid-ride and the app follows.'),
  f('pillionSeat', 'Group', 'Pillion seat', 'A pillion confirms whose bike they sit on; the group sees one bike with two people.'),
  f('seatChangeApproval', 'Group', 'Seat and bike approvals', 'Seat changes, hand-overs, pillion sits and swaps ask before applying; parked bikes stay out of the map and stats.'),
  // 3.55 group safety (logic on the phones; the gateway relays and stores)
  f('missingRiderCheck', 'Group', 'Missing-rider check', 'Asks a rider who stopped while the group moved on if they are OK, then tells the lead.'),
  f('stretchAlert', 'Group', 'Group stretch alert', 'Tells the lead when the group spreads out more than the set distance.'),
  f('regroupSuggest', 'Group', 'Smart regroup point', 'Suggests a fuel, food or rest stop ahead where the group can gather.'),
  f('groupBreak', 'Group', 'Group break planner', 'Suggests one group break when several riders need rest (levels only).'),
  f('fallingBehind', 'Group', 'Falling-behind alert', 'Tells the lead and sweep when a rider\'s gap keeps growing, before the group stretch alert.'),
  f('buddyPairs', 'Group', 'Buddy pairs', 'In large groups each rider watches one buddy, with a one-tap check.'),
  f('rollCall', 'Group', 'Start and arrival roll call', 'Who has joined at the start and who has arrived at the end, in the ride sheet.'),
  f('voiceNotes', 'Group', 'Short voice notes', 'Send a short spoken voice note (up to 8 s) to the ride group.'),
  // Phase 1 Talk, build 2: three-way voice (all default off; SOS/safety never depend on them)
  f('threeWayVoice', 'Group', 'Three-way voice path picker', 'Automatically sends talk over close direct link, cellular data or mesh voice notes without user switching.'),
  f('directVoice', 'Group', 'Direct phone-to-phone voice', 'Uses Nearby Connections between riders within a few hundred metres for live talk with zero mobile data.'),
  f('voiceDataMeter', 'Group', 'Voice data meter & weak-signal fallback', 'Shows intercom MB used per ride/hour and falls back to voice burst clips above 40% packet loss.'),
  // Phase 1 Talk, build 3: friends channel + opt-in nearby channel (all default off)
  f('friendsChannel', 'Group', 'Friends voice channel', 'Talk with accepted riding friends who are online across any ride or solo.'),
  f('nearbyChannel', 'Group', 'Nearby riders voice channel', 'Opt-in per-ride adults-only voice and quick cards with riders within about 2 km.'),
  // Phase 2 Ride Together (all default off until review & device QA)
  f('rideTogether', 'Group', 'Ride together', 'Follow the Lead on detours, safe meeting points, calm group pace, road ahead and private fuel stops.'),
  f('followLead', 'Group', 'Follow the Lead', 'Follows Lead detours > 300 m automatically and calmly guides riders back after a missed turn.'),
  f('meetPoint', 'Group', 'Safe meeting points', 'Snaps Lead meeting points to safe fuel/food/rest stops or "Lead will wait ahead" with live arrivals.'),
  f('groupPace', 'Group', 'Calm group pace & spread', 'Shows Lead who fell behind and reassures rear riders calmly without speeds or hurry prompts.'),
  f('roadAhead', 'Group', 'Road ahead card', 'Shows one concise ahead summary for hazards, rain or steep ghats.'),
  f('groupFuelStop', 'Group', 'Group fuel stop', 'Picks one group fuel stop from lowest range and never names who is low to non-Leads.'),
  // ---- Places ----
  f('essentials', 'Places', 'Stops on the way', 'Fuel, food and rest stops along the route.'),
  f('mapPlaces', 'Places', 'Map places', 'Places layer on the ride map.'),
  f('placeReviews', 'Places', 'Place reviews', 'Rider reviews and photos of places.'),
  f('heritagePlaces', 'Places', 'Heritage places', 'Heritage and sightseeing places near the route.'),
  // ---- Community ----
  f('reviewPrompt', 'Community', 'Ride review prompt', 'Asks riders to review the ride after it ends.'),
  f('communityStatsWebsite', 'Community', 'Website community numbers', 'Rider, ride and kilometre totals on the public website.'),
  // 3.55 friends and profile pictures (docs/features_355/usernames_friends_profiles.md). Usernames are core (no switch).
  f('friends', 'Community', 'Friends', 'Add riders as friends by username or invite link and see friends\' ride totals.'),
  f('profilePhotos', 'Community', 'Profile photos', 'Riders can add a profile picture shown on their profile, to friends and to their ride group.'),
  // 3.55 crews (docs/features_355/crews_polls.md): standing circles of friends; polls only, no chat.
  f('crews', 'Community', 'Crews', 'Riders create crews and invite their friends. Off: crews and crew invites are hidden.'),
  f('crewPolls', 'Community', 'Crew polls', 'Crew admins (and members, if allowed) ask the crew a question with fixed options. No chat.'),
  f('crewRides', 'Community', 'Start a ride with this crew', 'The host of a ride invites chosen crew members; they accept or decline. Off: no crew ride invites.'),
  // v3.60 communities and chat (docs/features_355/communities_chat_v360.md)
  f('communityRides', 'Community', 'Community rides', 'Community admins plan rides; members answer Interested or Not interested. Off: rides hidden.'),
  // v3.62 club-hosted rides (owner, 5 Dec 2026; src/club_ride_routes.js): ON by default like the other v3.62 switches.
  // Needs communityRides too. Off: the club ride page, requests, Explore list and the new fields answer 404.
  f('clubRidesV2', 'Community', 'Club-hosted rides (v3.62)', 'Clubs host rides with seats, ask-then-approve, a waitlist, a road-cost estimate, conditions from verified riding and a safety plan; public rides show in Explore after a check. Nothing is collected in CoRoute.'),
  // v3.62 community rides + pillion seats (owner, 6 Dec 2026; src/crew_ride_hosting.js, src/crew_ride_pillions.js): ON by
  // default like the other v3.62 switches; both need communityRides + clubRidesV2. Off = today's behaviour.
  f('communityRidesV2', 'Community', 'Community-hosted rides (v3.62)', 'Any crew or community hosts rides like clubs; the crew picks who can host (admins, members with an admin check, or members). Only admins pick Public. Shared-cost estimates only, nothing is collected in CoRoute.'),
  f('pillionSeatsV2', 'Community', 'Pillion seats before the ride (v3.62)', 'Riders offer a free pillion seat on a community ride; pillions ask and the rider of the bike says yes; the host sees every pair; the pair is seated at Start. Kudos, ride buddies, check-in. No ID upload (18+ self-confirmation).'),
  // v3.62 community feed + rider feed (owner, 6 Dec 2026; src/feed_routes.js, canvases CommunityFeed_* / RiderFeed_*): ON by
  // default like the other v3.62 switches. Off: today's behaviour (no follow, posts, feed, Upcoming trips, interest from
  // outside the club, early join gate or community notices).
  f('communityFeed', 'Community', 'Community feed and Upcoming trips (v3.62)', 'Riders follow public communities; admins post trips and updates; Upcoming trips list and calendar, Interested, early join and community notice limits. Safety alerts are never affected.'),
  f('riderFeed', 'Community', 'Rider feed (v3.62)', 'Riders post finished rides with the route (start and end hidden), photos and route questions; likes, comments, saved routes and rider follows.'),
  // v3.62 trip planner (owner, 6 Dec 2026; src/trip_planner.js): ON by default like the other v3.62 switches. Off: the
  // planner routes answer 404, Start ignores published days (one live ride as before) and the app keeps the day plan text.
  f('tripPlanner', 'Community', 'Trip planner (v3.62)', 'Hosts plan trips of up to 14 days: stops, stays, a weather Plan B, a carry list and luggage limits; each ride day is its own live ride. Nothing is collected in CoRoute.'),
  f('friendChat', 'Community', 'Friend chat', 'One-to-one text chat between friends (no photos or videos; messages kept 90 days).'),
  f('communityChat', 'Community', 'Community chat', 'Text chat inside a community of up to the plan limit (default 50 members; kept 90 days).'),
  // 3.55 rider score (docs/features_355/rider_score.md)
  f('riderScore', 'Community', 'Rider score', 'A private 0-100 score of safe riding (speed discipline, smoothness, safety habits, regular riding) with tips.'),
  // 3.59 Explore rider routes (src/explore.js): off = sharing refused, no rider routes listed.
  f('exploreRoutes', 'Community', 'Explore rider routes', 'Riders can share the route of a finished ride (opt-in, first and last km left out) to guide others to a destination. Off: nothing is shared or shown.'),
  // v3.62 redesign (docs/design/v3.62_redesign/CONTRACT_v3.62.md): ON by default (owner, 3 Dec 2026). Speed never earns anything
  // and SOS, crashes and missing-rider checks never lower anything.
  f('roadCred', 'Community', 'Road cred', 'Road points, rider and club levels, patches, monthly club awards, challenges and unlocks from verified riding. Bragging rights only.'),
  f('ridingPrivacy', 'Community', 'Who sees my riding', 'Riders pick who sees their level, points, patches, awards and ride stats: everyone, club, friends or only them.'),
  f('clubJoinRules', 'Community', 'Club join conditions', 'Club admins can ask for a level, verified km, finished rides or a patch to join. Safety, medical details and speed are never conditions.'),
  f('reviewsV2', 'Places', 'Place reviews, new features', 'Rider chips, helpful votes, delete with undo, my reviews, a reason when reporting, and route filters for stops.'),
  f('redesignV362', 'Platform', 'New app screens (v3.62)', 'The redesigned app screens and riding voice. Off: the current screens stay.'),
  // v3.62 Home v3 (owner, 5 Dec 2026): app-only switch, the gateway enforces nothing for it (GET /me/friends/rides/feed
  // follows the friends switch). Off: the v3.62 Home stays.
  f('homeStoriesV3', 'Platform', 'Home with stories (v3.62)', 'The bold Home with Pack stories, the level dial and the rider\'s Bold / Calm layout choice. Off: the current v3.62 Home stays.'),
  f('leaderboard', 'Community', 'Public leaderboard', 'Top riders by score, distance, hours and rides, by username only. Off: the lists are empty.'),
  // ---- Platform ----
  f('offlineMesh', 'Platform', 'No-internet link', 'Phone-to-phone link for positions when there is no network.'),
  f('adminWarnings', 'Platform', 'Moderator warnings', 'Delivers a moderator\'s warning on a public-ride report to the rider as an in-app notice.'),
  // 3.55 admin-only tool (docs/features_355/marketing_studio.md): off answers 403 FEATURE_OFF on /admin/marketing/*.
  f('marketingStudio', 'Platform', 'Marketing studio', 'Admin image creator for coupon and special-offer posts (admin console only).'),
  // 3.55 push notifications (docs/features_355/push_notifications.md): off = the gateway sends no FCM pushes.
  f('pushNotifications', 'Platform', 'Push notifications', 'Friend requests, crew invites, polls and ride invites reach the phone when the app is closed.'),
  // 3.55 diagnostics logs (docs/features_355/diagnostics_logs.md): off = POST /me/diagnostics answers 403 FEATURE_OFF
  // (logs stay on the phones; admin reads of logs already sent stay available).
  f('diagnosticsUpload', 'Platform', 'App log upload', 'Riders can send their app log (no personal data) to CoRoute to help fix problems.'),
  // 3.56 operator / club console (docs/features_355/operators.md): off = applications, the operator console,
  // club pages and public ride sign-ups answer 403 FEATURE_OFF (live rides and admin review keep working).
  f('operators', 'Platform', 'Operator & club console', 'Tour operators, clubs and fleets apply, and once approved run rosters and rides from the web console.'),
  // v3.62 operators v2 (owner, 6 Dec 2026): needs operators too. Off: today's 3.56 console only (the new trip, staff, requests, live ops and operator mode routes answer FEATURE_OFF).
  f('operatorsV2', 'Platform', 'Operator trips, staff and operator mode (v3.62)', 'Verified business pages, operator trips with departures and seat requests, staff roles and trip leads, the live ops board without speed, and in-app Operator mode. Nothing is collected in CoRoute.'),
  // v3.58.4 Share Kit (all default off; SOS, emergency pages and safe-now texts are never gated).
  f('shareKit', 'Platform', 'Share Kit messages & images', 'Branded WhatsApp/SMS share messages and shareable images across rides, trips, clubs and badges.'),
  f('dynamicOgImages', 'Platform', 'Dynamic link-preview images', 'Render per-item OG preview PNGs on web nodes (off: static images; Guardian links stay generic).'),
  f('tripCardCustom', 'Platform', 'Customizable trip card', 'Let riders customize photo, layout, theme, caption and facts on ride cards (off: classic card).'),
  f('brandedEmails', 'Platform', 'Branded e-mail layout', 'Send all platform e-mails in the unified light/dark responsive CoRoute template (off: current layouts).'),
  // v3.60 U3 declutter: merged Replay, Pre-ride checklist, Trip page confirmation and Safety health flow.
  f('declutterMerge', 'Platform', 'Unified declutter flows', 'Uses the single Replay screen, unified Pre-ride checklist, Trip page confirmation banner and compact Safety health flow.'),
  // v3.60 U2 easy finding: Find anything search, Home Next steps, and grouped/searchable Settings.
  f('findAnything', 'Platform', 'Find anything search', 'Global search across settings, features, actions, trips and crews.'),
  f('homeNextSteps', 'Platform', 'Home Next steps', 'Compact unfinished setup reminders shown on Home outside a ride.'),
  f('settingsSearch', 'Platform', 'Grouped & searchable Settings', 'Live Settings search, sticky groups, Changed-by-you badges and safe section resets.'),
  // v3.60.0 review: riders may turn off advisory road warnings (rough road, twisty, bends, 4 h / night nudges, lower music). SOS, crash, check-ins, hazards and overspeed stay always on.
  f('advisoryAlertToggles', 'Safety', 'Rider switches for advisory road warnings', 'Lets riders turn off rough road, twisty road, sharp bend, long ride / night nudges and lower-music warnings. SOS, crash detection, check-ins, hazards on the route and overspeed always stay on.', { defaultOn: false }),
]);
const BY_ID = new Map(CATALOG.map((e) => [e.id, e]));
const ID_RE = /^[A-Za-z][A-Za-z0-9]{1,39}$/;

/** Effective map {id: bool} for every catalog feature from a stored {id: bool} (anything else ignored). */
function effectiveFlags(stored) {
  const out = {};
  for (const e of CATALOG) {
    const v = stored && Object.hasOwn(stored, e.id) ? stored[e.id] : undefined;
    out[e.id] = e.locked ? true : (typeof v === 'boolean' ? v : e.defaultOn);
  }
  return out;
}

/** Only catalog ids with boolean values, never a locked feature stored off. */
function cleanStored(stored) {
  const out = {};
  if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return out;
  for (const [id, v] of Object.entries(stored)) {
    const e = BY_ID.get(id);
    if (!e || typeof v !== 'boolean') continue;
    if (e.locked) continue;
    out[id] = v;
  }
  return out;
}

class FeatureFlagError extends Error {
  constructor(message, status = 400, code = 'BAD_FEATURE') { super(message); this.statusCode = status; this.code = code; }
}

class FeatureFlags extends EventEmitter {
  /**
   * @param {{repo?: any, soda?: any, logger?: any, refreshMs?: number, clock?: () => number}} opts
   */
  constructor({ repo = null, soda = null, logger = console, refreshMs = 30000, clock = Date.now } = {}) {
    super();
    this.soda = soda || repo?.soda || null;
    this.log = logger;
    this.refreshMs = Math.max(1000, Math.min(refreshMs, 30000));
    this.clock = clock;
    this.stored = {};
    this.flags = effectiveFlags({});
    this.updatedAt = 0;
    this.updatedBy = null;
    this.history = [];
    this.timer = null;
    this.mirror = null; // set by Mirror.register('ff', this)
    this._refreshing = null;
  }

  static catalog() { return CATALOG; }

  /** True unless the admin switched `id` off. Unknown ids and locked features are always on. */
  isOn(id) {
    const e = BY_ID.get(id);
    if (!e || e.locked) return true;
    return this.flags[id] !== false;
  }

  /** True when any switch differs from its default (v3.58.2: some features now ship off by default). */
  anyOff() { return CATALOG.some((e) => !e.locked && this.flags[e.id] !== (e.defaultOn !== false)); }

  /** What riders get (GET /api/features, the FEATURE_FLAGS push). */
  snapshot() { return { flags: { ...this.flags }, updatedAt: this.updatedAt }; }

  /** Applies a stored document; emits 'change' with the snapshot when the effective state moved. */
  _apply(doc) {
    const stored = cleanStored(doc?.flags);
    const next = effectiveFlags(stored);
    const at = Number(doc?.updatedAt) || 0;
    const changed = CATALOG.some((e) => next[e.id] !== this.flags[e.id]);
    this.stored = stored;
    this.flags = next;
    this.history = Array.isArray(doc?.history) ? doc.history.slice(-HISTORY_MAX) : [];
    this.updatedBy = doc?.updatedBy || null;
    const newer = at !== this.updatedAt;
    this.updatedAt = at;
    if (changed || newer) this.emit('change', this.snapshot(), { changed });
    return changed;
  }

  async _read() {
    if (!this.soda) return null;
    const r = await this.soda.findOne(C.subscriptionConfig, { k: DOC_KEY });
    return r ? r.value : null;
  }

  /** Re-reads the document. On a read error the last known state stays (never switches features off). */
  refresh() {
    if (this._refreshing) return this._refreshing;
    this._refreshing = (async () => {
      try {
        const doc = await this._read();
        if (doc) this._apply(doc);
        else if (this.updatedAt) this._apply({ flags: {}, updatedAt: 0 }); // document removed: defaults
      } catch (e) {
        this.log.warn?.(`[features] refresh failed, keeping last known state: ${e.message}`);
      } finally {
        this._refreshing = null;
      }
    })();
    return this._refreshing;
  }

  start() {
    if (this.timer) return this;
    this.timer = setInterval(() => { this.refresh(); }, this.refreshMs);
    if (this.timer.unref) this.timer.unref();
    return this;
  }

  stop() { if (this.timer) clearInterval(this.timer); this.timer = null; }

  /**
   * Admin switch. Validated here (never trust the client): a catalog id, a boolean, a locked feature
   * is never switched off, and a reason (1..200 chars) is required to switch a feature off.
   * Read-modify-write on the freshest document so a change made on the other node is kept.
   */
  async set(id, enabled, { by = 'admin', byUserId = null, reason = '' } = {}) {
    if (typeof id !== 'string' || !ID_RE.test(id) || !BY_ID.has(id)) throw new FeatureFlagError('Unknown feature.', 400, 'UNKNOWN_FEATURE');
    const e = BY_ID.get(id);
    if (typeof enabled !== 'boolean') throw new FeatureFlagError('enabled must be true or false.', 400, 'BAD_FEATURE');
    if (e.locked) throw new FeatureFlagError(`${e.label} is a core safety feature and is always on.`, 400, 'FEATURE_LOCKED');
    const why = typeof reason === 'string' ? reason.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim() : '';
    if (why.length > REASON_MAX) throw new FeatureFlagError(`Reason must be at most ${REASON_MAX} characters.`, 400, 'BAD_REASON');
    if (!enabled && !why) throw new FeatureFlagError('Say why the feature is being turned off.', 400, 'REASON_REQUIRED');
    if (!this.soda) throw new FeatureFlagError('Feature switches are not available.', 503, 'UNAVAILABLE');

    const doc = (await this._read()) || {};
    const stored = cleanStored(doc.flags);
    const previous = effectiveFlags(stored)[id];
    stored[id] = enabled;
    const at = Math.max(this.clock(), (Number(doc.updatedAt) || 0) + 1);
    const history = Array.isArray(doc.history) ? doc.history.slice(-(HISTORY_MAX - 1)) : [];
    history.push({ id, enabled, previous, by: String(by).slice(0, 120), reason: why, at });
    const next = { k: DOC_KEY, flags: stored, updatedAt: at, updatedBy: String(by).slice(0, 120), updatedByUserId: byUserId, history };
    await this.soda.upsertBy(C.subscriptionConfig, { k: DOC_KEY }, next);
    this._apply(next);
    // The other gateway re-reads the document now instead of within 30 s.
    try { if (this.mirror) this.mirror.ext('ff', { op: 'REFRESH', at }); } catch { /* the 30 s re-read still converges */ }
    return { entry: history[history.length - 1], previous };
  }

  /** The admin view: catalog + state + the last changes (newest first). */
  adminView() {
    const lastBy = new Map();
    for (const h of this.history) if (h && typeof h.id === 'string') lastBy.set(h.id, h);
    return {
      ok: true,
      groups: GROUPS,
      updatedAt: this.updatedAt,
      updatedBy: this.updatedBy,
      features: CATALOG.map((e) => ({
        id: e.id, label: e.label, description: e.description, group: e.group,
        defaultOn: e.defaultOn, locked: e.locked, enabled: this.isOn(e.id),
        lastChange: lastBy.get(e.id) || null,
      })),
      history: [...this.history].reverse(),
    };
  }

  // ---- mirror extension 'ff': a poke only, the database is the truth ----
  exportState() { return { at: this.updatedAt }; }
  importState() { this.refresh(); }
  applyRemote() { this.refresh(); }
}

// ------------------------------------------------------------------ enforcement helpers
/** PR_* / road warning messages that start something new (closing, blocking and reporting stay allowed). */
const PR_NEW = new Set(['PR_CONTACT', 'PR_REPLY', 'PR_SAY', 'PR_SHARE_LOC', 'PR_SHARE_CONTACT', 'ROAD_WARN', 'ROAD_WARN_VOTE']);
const WS_FEATURE = Object.freeze({
  ROAD_HAZARD: ['roadHazards'],
  ROLE_SWAP: ['rideRoles'],
  SWAP_REQUEST: ['vehicleSwap'],
  SWAP_ANSWER: ['vehicleSwap'],
  BUDDY_ASSIGN: ['buddyPairs'],
  BUDDY_PING: ['buddyPairs'],
  WAVE: ['discovery'],
  SIGNAL_AHEAD: ['noSignalAhead'],
  RIDER_VEHICLE: ['riderVehicleLive'],
  PILLION_SEAT: ['pillionSeat'],
  SEAT_CHANGE_ASK: ['seatChangeApproval'],
  SEAT_CHANGE_ANSWER: ['seatChangeApproval'],
  ROAD_HAZARD_GONE: ['spokenReports'],
  VOICE_NOTE: ['voiceNotes'],
  NEARBY_ADULT_CONFIRM: ['nearbyChannel'],
  NEARBY_QUICK_CARD: ['nearbyChannel'],
  NEARBY_REPORT: ['nearbyChannel'],
  MEET_POINT: ['rideTogether', 'meetPoint'],
  ROUTE_FOLLOW: ['rideTogether', 'followLead'],
});
/**
 * Feature ids a socket message needs ([] = none). Turning something OFF is always allowed (automatic
 * roles off, public ride visibility off), and nothing on the SOS / safety lanes is ever listed.
 */
function wsFeaturesFor(msg) {
  const type = msg && typeof msg.type === 'string' ? msg.type : '';
  if (WS_FEATURE[type]) return WS_FEATURE[type];
  if (type === 'ROLE_SET') return String(msg.role || '').toUpperCase() === 'LEAD' ? ['rideRoles'] : [];
  if (type === 'ROLE_AUTO') return msg.on === true ? ['rideRoles', 'autoRoles'] : [];
  if (type === 'FRIENDS_VOICE_PREFS') return msg.enabled === true ? ['friendsChannel'] : [];
  if (type === 'NEARBY_CHANNEL_SET') return msg.enabled === true ? ['nearbyChannel'] : [];
  if (PR_NEW.has(type)) return ['publicRide'];
  if (type === 'PR_PREFS') return msg.showNearby === true || msg.roadWarnings === true ? ['publicRide'] : [];
  return [];
}

/** The first feature in `ids` that is switched off, or null. */
function firstOff(flags, ids) {
  if (!flags || !ids || !ids.length) return null;
  for (const id of ids) if (!flags.isOn(id)) return id;
  return null;
}

const offBody = (id) => ({ error: FEATURE_OFF_MESSAGE, code: FEATURE_OFF, feature: id });

/** Express guard: 403 FEATURE_OFF while `id` is switched off. `flagsOf` is read per request (no DB). */
function requireFeature(flagsOf, id) {
  return (req, res, next) => {
    const flags = typeof flagsOf === 'function' ? flagsOf() : flagsOf;
    if (flags && !flags.isOn(id)) return res.status(403).set('Cache-Control', 'no-store').json(offBody(id));
    return next();
  };
}

// ------------------------------------------------------------------ routes
/**
 * Public (before authentication): the website's community numbers answer "not shown" while
 * communityStatsWebsite is off, in the same shape as the admin's "hide numbers" setting, so the
 * website simply hides the section.
 */
function registerFeatureFlagPublicGuards({ r, flagsOf }) {
  const off = () => { const fl = flagsOf(); return !!fl && !fl.isOn('communityStatsWebsite'); };
  // One route per path (string paths keep the router introspectable by the admin-guard test).
  const usageOff = (req, res, next) => (off()
    ? res.set('Cache-Control', 'public, max-age=60').json({ ok: true, enabled: false, stats: null, code: FEATURE_OFF })
    : next());
  const communityOff = (req, res, next) => (off()
    ? res.set('Cache-Control', 'public, max-age=60').json({ enabled: false, message: FEATURE_OFF_MESSAGE, code: FEATURE_OFF })
    : next());
  for (const p of ['/public/usage-stats', '/usage-stats', '/public/impact-stats', '/impact-stats', '/public/alltime-stats', '/alltime-stats']) r.get(p, usageOff);
  for (const p of ['/public/community-stats', '/community-stats']) r.get(p, communityOff);
}

/**
 * Authenticated routes (registered after requireAuth): the riders' read, the admin console and the
 * guards in front of the REST features the server serves. Must be registered BEFORE the routes it
 * guards (road_and_places, geo).
 */
function registerFeatureFlagRoutes({ r, flagsOf, repo, wrap, requireAdmin }) {
  const rateLimit = require('express-rate-limit');
  const readLimiter = rateLimit({ windowMs: 60 * 1000, limit: 30, standardHeaders: 'draft-7', legacyHeaders: false,
    keyGenerator: (req) => req.user?.userId || req.ip, message: { error: 'Too many requests.' } });
  const writeLimiter = rateLimit({ windowMs: 60 * 1000, limit: 60, standardHeaders: 'draft-7', legacyHeaders: false,
    keyGenerator: (req) => req.user?.userId || req.ip, message: { error: 'Too many changes. Wait a minute.' } });

  // Riders: the effective switches. Short cache: the socket push is the fast path.
  r.get('/features', readLimiter, (req, res) => {
    const fl = flagsOf();
    const snap = fl ? fl.snapshot() : { flags: effectiveFlags({}), updatedAt: 0 };
    res.set('Cache-Control', 'private, max-age=30').json({ ok: true, ...snap });
  });

  r.get('/admin/features', requireAdmin, wrap(async (req, res) => {
    const fl = flagsOf();
    if (!fl) return res.status(503).json({ error: 'Feature switches are not available.' });
    await fl.refresh(); // the admin sees the database state, also a change made on the other node
    res.set('Cache-Control', 'no-store').json(fl.adminView());
  }));

  r.put('/admin/features/:id', requireAdmin, writeLimiter, wrap(async (req, res) => {
    const fl = flagsOf();
    if (!fl) return res.status(503).json({ error: 'Feature switches are not available.' });
    const body = req.body && typeof req.body === 'object' && !Array.isArray(req.body) ? req.body : {};
    if (body.reason !== undefined && typeof body.reason !== 'string') return res.status(400).json({ error: 'Reason must be text.', code: 'BAD_REASON' });
    let result;
    try {
      result = await fl.set(String(req.params.id || ''), body.enabled, {
        by: req.user?.email || req.user?.userId || 'admin', byUserId: req.user?.userId || null, reason: body.reason || '',
      });
    } catch (e) {
      if (e instanceof FeatureFlagError) return res.status(e.statusCode).json({ error: e.message, code: e.code });
      throw e;
    }
    // Audited like every admin write (subscription_config k='audit', shown in Settings > Audit log).
    if (repo && typeof repo.addAuditEntry === 'function') {
      try {
        await repo.addAuditEntry({ at: Date.now(), by: req.user?.email || req.user?.userId || 'admin', byUserId: req.user?.userId || null,
          action: body.enabled ? 'feature.on' : 'feature.off', target: result.entry.id,
          details: { enabled: body.enabled, previous: result.previous, reason: result.entry.reason } });
      } catch { /* never in the way */ }
    }
    res.set('Cache-Control', 'no-store').json({ ok: true, feature: fl.adminView().features.find((x) => x.id === result.entry.id), ...fl.snapshot() });
  }));

  // ---- server-side enforcement of REST features (admin moderation under /admin stays available) ----
  r.use('/road-hazards/near', requireFeature(flagsOf, 'roadHistory'));
  r.use('/places', requireFeature(flagsOf, 'placeReviews'));
  r.use('/geo/essentials', requireFeature(flagsOf, 'essentials'));
  r.use('/geo/weather', requireFeature(flagsOf, 'weather'));
  r.use('/geo/poi-cells', requireFeature(flagsOf, 'mapPlaces'));
}

module.exports = {
  CATALOG, GROUPS, FEATURE_OFF, FEATURE_OFF_MESSAGE, REASON_MAX, DOC_KEY,
  FeatureFlags, FeatureFlagError, effectiveFlags, cleanStored, wsFeaturesFor, firstOff, requireFeature,
  registerFeatureFlagPublicGuards, registerFeatureFlagRoutes,
};
