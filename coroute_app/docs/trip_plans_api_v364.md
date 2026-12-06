# Planned trips (v3.64 round 2): API contract shared by gateway and app

Approved design: Design canvas "CoRoute Planned Trips" (13 screens). A plan is NOT a live ride.

## Rules
- A trip planned for later (startMode 'later', tripStatus PLANNING) never opens the cockpit, never occupies the
  rider's single live-ride slot (no ACTIVE_TRIP_CONFLICT, no ride lock), and has no tracking, no location sharing
  and no crash detection before Start. SOS on Home always works (contacts / 112).
- Exception: a rider who taps "Heading to the meeting point" (allowed from 60 min before scheduledAt, or any time
  on the ride day for a plan without a time) shares position with the trip's going riders every 5 s until Start
  or until they turn it off (auto-off 3 h).
- Only ONE live ride per rider. Starting or joining a live ride while in another live ride -> 409 ACTIVE_TRIP_CONFLICT.
- Host taps Start -> trip becomes the live ride (STARTED) for the host only. Going/Maybe riders get push
  TRIP_STARTED with "Join ride"; a rider enters the live ride (cockpit) only by POST /api/trips/:id/join-live.
- Limits: scheduledAt from now up to 60 days; 20 open plans (host or going/maybe) per rider; rider cap = host plan cap
  (going + host); email-confirmation gate (EMAIL_VERIFY_REQUIRED) on create and on rsvp=going.
- Plan states (API `status`): PLANNED, LIVE, ENDED, CANCELLED, NOT_STARTED (24 h past scheduledAt without a start).
- Old app builds (X-CoRoute-Build below TRIP_PLANS_MIN_BUILD): they never receive a PLANNING trip as their active
  ride; a plan they joined appears to them when it starts (they join with the code as before). Their startMode-less
  create still starts at once.

## Gateway notes (as built, v3.64 round 2)
- Server: src/trip_plans.js (service, scheduler), src/trip_plan_routes.js (routes), ws.js TRIP_POS. Collections
  trip_plans, trip_plan_members, trip_push_queue. No live room exists for a plan.
- New-build gate: the app must send `X-CoRoute-Build` >= TRIP_PLANS_MIN_BUILD (default 10037) on POST /api/convoys
  with startMode 'later'; below it the server keeps the old PLANNING ride room (build 10036 behaviour).
- tripId format: `TRP-XXXXXXXX` (8 of A-Z without I/L/O, 2-9). GET /api/trips and GET /api/trips/:tripId are shared
  with the ride records: plans need `?scope=upcoming|drafts|past`; a TRP- id is a plan; anything else = records.
- POST /api/convoys (startMode 'later', new build) answers 201 {groupId: tripId, tripId, name, joinCode,
  tripStatus:'PLANNING', plan:true, scheduledAt, riders:[], trip: TripSummary}. `plan:true` = go to Trip planned.
- TripSummary also has `groupId` (the live ride's id while status LIVE, else null).
- TripDetail also has `headingWindowOpen` (true from 60 min before the start until 3 h after; always for a draft).
- GET /api/trips/by-code/:code -> {trip: TripPreview}: {tripId, name, status, scheduledAt, startName, destinationName,
  meetingPointName, distanceKm, roundTrip, hostFirstName, speedLimitKmh, counts:{going}, goingFirstNames (<=5),
  riderLimit, myRsvp, full}. No join code, no rider ids, no positions. Wrong codes are rate limited.
- counts.going includes the host (the host's own answer is going).
- POST /api/trips/:tripId/start -> {convoy: <live ride snapshot, same join code when free>, trip: TripDetail}.
  Only the starter is in the live room. POST /api/trips/:tripId/join-live -> {convoy}.
- Socket (live node): client sends {type:'TRIP_POS', tripId, lat, lng} (heading on, window open, max 1 per 4 s);
  going riders and the host / co-hosts get {type:'TRIP_HEADING_POS', tripId, userId, firstName, lat, lng, at}.
- Push data: {tripId, channel:'trip_plans', actions:'<comma list or empty>', eventId}; type is the push type.
  TRIP_READY is also exempt from quiet hours (the host's own planned time). A push held by quiet hours is sent by the
  scheduler at 05:00 local (dropped after 24 h). Errors: 404 TRIP_NOT_FOUND, 403 NOT_HOST, 409 ALREADY_STARTED /
  TRIP_OVER / TRIP_FULL / TOO_MANY_PLANS / HOST_MUST_HANDOVER / PLAN_NOT_STARTED / NOT_GOING / HEADING_TOO_EARLY /
  HOST_RSVP, 422 BAD_TIME / BAD_RSVP / BAD_NOTE / BAD_MESSAGE / BAD_ETA / NO_INVITEES, 429 RATE_LIMITED.
- POST /api/convoys/join with a plan's code before Start: 409 PLAN_NOT_STARTED (older builds).

## Endpoints (all need auth; JSON; errors {error, code})
| Method | Path | Body / query | Answer |
|---|---|---|---|
| GET | /api/trips | ?scope=upcoming\|drafts\|past | {trips:[TripSummary]} |
| GET | /api/trips/:tripId | | {trip: TripDetail} (members, host or invited only; else 404) |
| POST | /api/convoys | existing + startMode:'later', scheduledAt?, roundTrip? | existing convoy answer + {trip: TripSummary}; for 'later' the app goes to Trip planned, not the cockpit |
| PATCH | /api/trips/:tripId | {name?, scheduledAt? (null = draft), meetingPoint?, start?, destination?, stops?, roundTrip?, speedLimitKmh?, polyline?, durationS?} host/co-host | {trip}; push TRIP_CHANGED (time/route/meeting point) to going+maybe+invited. Route edit (round 3): places must have real coordinates (422 BAD_START / BAD_DESTINATION / BAD_MEETING_POINT), a one-way trip needs a destination (422 DESTINATION_REQUIRED); a route change takes the planner's new polyline/durationS, or clears the old line when none is sent |
| POST | /api/trips/:tripId/invite | {usernames?:[..], crewId?} host/co-host (going riders may share link/code only) | {results:[{username,status:INVITED\|ALREADY_INVITED\|ALREADY_IN\|NOT_A_FRIEND\|FULL}]}; push TRIP_INVITE; a club ride's linked plan takes riders only through the club ride -> 409 CLUB_RIDE_PLAN |
| GET | /api/trips/by-code/:code | | {trip: TripPreview} (for invite links; no rider names beyond first names, no positions) |
| POST | /api/trips/:tripId/rsvp | {rsvp:'going'\|'maybe'\|'declined', code?} (code lets a link/code holder answer) | {trip}; push TRIP_RSVP to host (grouped); on a club ride's linked plan, a rider without a club seat -> 409 CLUB_RIDE_SEAT |
| POST | /api/trips/:tripId/leave | | {ok}; host cannot leave without cohost -> 409 HOST_MUST_HANDOVER; leaving a club ride's linked plan also frees the club seat |
| POST | /api/trips/:tripId/cohost | {userId} host | {trip} |
| POST | /api/trips/:tripId/cancel | {note?<=140} host/co-host | {ok}; push TRIP_CANCELLED |
| POST | /api/trips/:tripId/start | host/co-host | {convoy} (same as POST /convoys/:id/status STARTED) ; push TRIP_STARTED |
| POST | /api/trips/:tripId/join-live | going/maybe rider, trip LIVE | {convoy} (enters the live room like /convoys/join) |
| POST | /api/trips/:tripId/heading | {on:boolean} | {ok, until}; push TRIP_HEADING to host (once) |
| POST | /api/trips/:tripId/late | {etaMin 5..180} | {ok}; push TRIP_RUNNING_LATE to host + going |
| POST | /api/trips/:tripId/message | {text<=200} host/co-host, filtered | {ok}; push TRIP_MESSAGE to going+maybe; also posted in the trip chat as an announcement |
| PUT | /api/trips/:tripId/prefs | {muted?, remindEve?, remind1h?} per rider | {prefs} |

TripSummary: {tripId, name, status, scheduledAt (ms|null), startName, destinationName, distanceKm, roundTrip,
hostId, hostFirstName, myRole:'host'|'cohost'|'rider'|'invited', myRsvp:'going'|'maybe'|'invited'|'declined'|null,
counts:{going,maybe,invited,declined}, riderLimit, joinCode (host/going only), updatedAt,
chatId (tc_..., absent for riders who declined), chatUnread, chatCanSend}
TripDetail: TripSummary + {meetingPoint, start, destination, stops, routeLine?, speedLimitKmh, note?,
riders:[{userId, firstName, rsvp, role, heading:boolean, lateEtaMin?}], prefs:{muted, remindEve, remind1h}}
(riders' positions are never in these answers; heading riders' positions flow over the live socket only.)

## Push notifications (FCM data messages; Android channel `trip_plans`, normal priority; tap opens the trip page)
type | to | when | actions
---|---|---|---
TRIP_INVITE | invitee | invited | going, declined
TRIP_RSVP | host | answers (grouped per 10 min) |
TRIP_CHANGED | going, maybe, invited | time/route/meeting point changed |
TRIP_CANCELLED | going, maybe, invited | cancelled (with note) |
TRIP_REMINDER_EVE | host + going + maybe | 20:00 local the evening before (weather + what to wear; host: counts, checklist) |
TRIP_REMINDER_HOUR | host + going | 60 min before | heading, cant_come (rider); message (host)
TRIP_MAYBE_NUDGE | maybe | 24 h before | going, declined
TRIP_READY | host | at scheduledAt | start, later10
TRIP_LATE_HOST | host | 3 h after scheduledAt, not started | start, new_time, cancel
TRIP_NOT_STARTED | host + going | 24 h after, moved to Past |
TRIP_STARTED | going + maybe | host started | join, late
TRIP_HEADING | host | a rider is heading to the meeting point (once per rider) |
TRIP_RUNNING_LATE | host + going | rider sent late ETA |
TRIP_MESSAGE | going + maybe | host message |
TRIP_CHAT | going + maybe + host/co-hosts (not the writer) | a trip chat message; 10-minute digest per trip; skipped for a muted trip, while riding, or across a block | (tap opens the trip chat)

Rules: each (trip, kind, user) sent at most once (reminders) and stored; quiet hours 22:00-05:00 local except
TRIP_REMINDER_HOUR and TRIP_STARTED; per-trip mute (except TRIP_STARTED and TRIP_CANCELLED); riders who declined get
nothing but TRIP_CANCELLED-free silence; respect the user's push opt-out; notification text never contains
positions, phone numbers or e-mails. Time zone: the rider's device profile tz, default Asia/Kolkata.

## Trip chat (round 3)
One chat thread per planned trip, kept through the live ride and after it (src/chat.js, kind `trip`, chatId
`tc_` + the trip id in lower case; the existing /api/chats routes):
- Write: host, co-hosts, riders going or maybe, while the trip is PLANNED or LIVE. Read only: invited riders
  (closedReason NOT_GOING) and everyone after CANCELLED / NOT_STARTED / ENDED (TRIP_OVER). Riders who declined or left,
  and strangers: 404.
- Text filter: the chat cleaner plus no links, e-mails, @handles or bad words (numbers are fine). 30 messages a minute.
- Blocks either way: neither rider sees the other's messages, socket and push skip them.
- Host / co-hosts delete any message (`chat.canModerate`); anyone may report someone else's message:
  POST /api/chats/:chatId/messages/:messageId/report {reason: SPAM|ABUSE|UNSAFE|OTHER} (one per rider per message,
  20 a day; admins: GET /api/admin/chat-reports).
- The host's "Message riders" text is stored in the thread with `announcement: true`.
- GET /api/chats lists trip chats (kind 'trip', tripId) of planned / live trips and of trips over within 7 days; the
  unread count joins the Messages badge.
- Push TRIP_CHAT (category messages, normal priority): data {tripId, chatId, open:'chat'}; digest per trip per
  10 minutes ("N new messages in the trip chat"); quiet hours = silent (push preferences), per-trip mute skips it.

## v3.57.7 ride kinds, pre-ride checklist, calendar (design canvas "CoRoute Ride Types", approved 23 Nov 2026)
- `rideKind` on POST /api/convoys (live rides and plans), PATCH /api/trips/:tripId, TripSummary, TripPreview and the live
  ride snapshot: `together` (default) | `meetup` | `destination` | `commute` | `long` (src/ride_kind.js).
  - destination / commute: no start, no meeting point, no stops, no round trip; a destination plan needs a destination
    with a position (422 DESTINATION_REQUIRED). meetup: gathers at the meeting point (plan `gathering: true`).
  - The live snapshot also has `groupAlerts` (false for destination / commute, and for a meet-up still gathering).
  - Bad kind on PATCH: 422 BAD_RIDE_KIND. Changing the kind pushes TRIP_CHANGED ("kind of ride changed").
- TripSummary also has `meetingPointName` (the calendar entry's place).
- Checklist (TripDetail): `checklist: [{id, text, required, auto?}]` (<= 20 items, text 2-60, no links / e-mails /
  phone numbers, `auto` = contact | medical), `myChecks: {itemId: true}`, and per rider `ready: {done, total,
  requiredOpen:[text]}` (managers see every rider's, a rider only their own; invited riders none).
| PUT | /api/trips/:tripId/checklist | {items} host/co-host | {trip} |
| PUT | /api/trips/:tripId/checks | {checks:{itemId:bool}} rider going/maybe or manager | {myChecks, ready} |
| POST | /api/trips/:tripId/nudge | {userId} host/co-host | {ok, sent}; push TRIP_CHECKLIST to that rider; 429 within 30 min |
- TRIP_REMINDER_HOUR names the required items still open ("Still to do: Helmet and riding gear.").
- A missing required item never blocks Start.
- Calendar: on the phone only (TripCalendarSync + CalendarChannel.kt); nothing on the gateway.

## v3.62 Trip planner (end-to-end multi-day planner; canvases docs/design/v3.62_redesign/TripPlanner_*.dc.html, owner decisions DECISIONS_community_operator_6dec.md)

One generic planner serves planned trips, club / community rides and operator trips. Switch `tripPlanner` (Community, default ON); off = 404 FEATURE_OFF on every route below and today's behaviour everywhere (trip page, club ride day plan text).

### Owners and storage

- An itinerary belongs to an owner `kind|ownerId|rideId`:
  - `trip`: ownerId = rideId = the TRP id. Host = trip manager; riders = going; interested = maybe / invited.
  - `club`: ownerId = crewId, rideId = the `crd_` id. Host = the ride host (or crew manager); trip lead = `club.safety.leadId` while IN; riders = IN; interested = ASKED / WAITLIST / HOLD.
  - `operator`: registered by the operator module: `tripPlanner.registerOwner('operator', { context(ownerId, rideId, viewerId) })` returning `{title, hostId, role: host|lead|rider|interested|null, canView, joined:[{userId, name}], interested:[userId], tripId?, startAt, seats, open, tz}`.
- Collections `planner_docs` (draft + published itinerary, carry list, luggage, someDays, rev, change log) and `planner_riders` (my days, my carry ticks, the last rev I saw). Pure rules: `gateway/src/itinerary.js`; templates: `gateway/src/trip_templates.json` (the app mirrors them in `lib/domain/trip_planner/trip_templates.dart`; a test keeps both equal).
- The carry list is mirrored into a TRP plan's checklist (`CHECKLIST_MAX` is now 40, items keep `category`), so the v3.57.7 checklist, nudge and TRIP_REMINDER_HOUR keep working. Ticks are written to both and read as a union.
- Club rides: the old free-text `dayPlan` stays as it is for old apps; new apps show the itinerary instead (old text under "Day plan notes").

### Itinerary shape

`{startDate: 'YYYY-MM-DD' (trip time zone), days: [{n, kind: RIDE|REST, title, start: {name, point?, at: 'HH:MM'}, stops: [{id, kind: FUEL|FOOD|SIGHT|REGROUP|STAY|OTHER, name, point?, at, waitMin, km, note}], km, polyline, durationS, stay?: {area, name, point?, checkIn, note, costEstimate}, planB?: {on, decideBy, note, stops, km, polyline}}]}`

- Up to 14 days, 12 stops a day, a carry list of up to 40 items (`{id, text, required, category: gear|docs|medical|tools|rain|pillion|other, auto?}`).
- `luggage`: `{saddleL, tankL, backpack: none|small|any, pillionBag, note}`.
- Texts refuse links, e-mails, phone numbers, contact handles, money asks and abuse (422 BAD_ITINERARY). `costEstimate` is an estimate only; nothing is collected in CoRoute.
- Privacy: the stay **area** is public; the stay's exact name / point (and STAY stop points, and a next day's start at that point) go only to riders who are in (`exactHidden: true` for everyone else). No rider positions before a ride.
- Plan B always keeps the main route's REGROUP stops.

### Endpoints (all need auth; `/api` prefix; WEB in route_split.md; errors {error, code})

| Method | Path | Body | Who | Answer |
|---|---|---|---|---|
| GET | /trip-templates | | anyone signed in | `{version, carry:{id:item}, templates:[{id, name, summary, days, carry, luggage}]}` |
| GET | /planner/mine | | host | `{trips:[{kind, ownerId, rideId, title, days, startDate, riders}]}` (Duplicate a past trip) |
| GET | /planner/:kind/:ownerId/:rideId | | anyone who may see the ride | `{planner}` (below) |
| PUT | /planner/:kind/:ownerId/:rideId | `{itinerary?, carry?, luggage?, someDays?}` | host | `{planner}`; saves the draft only |
| POST | .../publish | `{note?}` (up to 140) | host | `{planner, told}`; the first publish is silent, later ones send one TRIP_PLAN_CHANGED to joined + interested riders; a `trip` owner moves the plan's time to Day 1's start |
| POST | .../planb | `{day, on}` | host or trip lead | `{planner}`; TRIP_PLAN_B to the host and the riders of that day |
| POST | .../duplicate | `{fromKind, fromOwnerId, fromRideId}` | host of both | `{planner}`; copies days, stops, carry list and luggage (no riders, no ticks) |
| POST | .../nudge | `{userId}` | host | `{ok, sent}`; TRIP_CHECKLIST to that rider; 429 within 30 min |
| PUT | .../checks | `{checks:{itemId:bool}}` | rider who is in | `{myChecks, ready}` (queued offline, last wins) |
| PUT | .../days | `{fromDay, toDay, joinStopId, leaveStopId}` or `{all:true}` | rider who is in | `{days, daysLabel}` (queued offline); needs someDays on |
| POST | .../seen | `{rev}` | anyone who may see | `{ok}`; hides the change notice (queued offline) |

`planner` = `{ownerKind, ownerId, rideId, title, tz, tripId?, startAt, open, itinerary, published, rev, publishedRev, publishedAt, changes:[{kind, day, text, from, to}], changeNote, carry, luggage, someDays, me:{role, inRide, canEdit, canPlanB, days, checks, ready, seenRev}, limits, servedAt}`. The host gets the draft itinerary plus `pendingChanges` and `draftChanged`; everyone else gets the published one (redacted as above). Host and trip lead also get `riders:[{userId, name (short name), days, daysLabel, ready:{requiredDone, requiredTotal, suggestedDone, suggestedTotal, requiredOpen}}]`, `perDay:[count]`, `seats`, `counts:{joined, interested}`.

Codes: 403 NOT_HOST, 404 TRIP_NOT_FOUND / FEATURE_OFF, 409 ALREADY_PUBLISHED (nothing changed since the last publish), NO_DAYS, NO_PLAN_B (that day has none), SOME_DAYS_OFF (join-for-some-days is off), DAY_FULL (no seat left on one of those days), NOT_GOING, TRIP_OVER, 422 BAD_ITINERARY / BAD_CHECKS, 429 RATE_LIMITED, 503 UNAVAILABLE.

### Each ride day is its own live ride

- Trip views carry `days: {count, rideDays, currentDay, nextDay, ran:[n], ownerKind}` when a published itinerary exists. The app's Start button reads "Start Day N".
- `POST /api/trips/:tripId/start` takes an optional `{day}` (default: `nextDay`, else the first ride day). It uses that day's start, stops (Plan B's when on) and stay as the destination, names the ride "<name> · Day N", and sends TRIP_STARTED only to riders of that day. 422 BAD_DAY (a rest day or no such day), 409 DAY_DONE (already ridden).
- When a day's live ride ends and a later ride day exists, the plan goes back to PLANNED with `nextDay` and the next day's time (rest days skipped; reminders sent again). After the last day the plan is ENDED. A day that is not started moves on to the next ride day in the same way.

### Pushes (catalogue: push_catalogue.js; app: TripPush.types / plannerTypes; Android channel `trip_plans`)

| Type | To | Data |
|---|---|---|
| TRIP_PLAN_CHANGED | joined + interested riders (not the host), once per publish | `{channel:'trip_plans', ownerKind, ownerId, rideId, tripId?, crewId? (club), eventId}` |
| TRIP_PLAN_B | the host and the riders of that day | same |

A club push opens the club ride page; a trip push opens the trip page.

### App

- Domain: `lib/domain/trip_planner/` (models, rules incl. the daylight check and diff, templates). Service: `TripPlannerService.of(api)` (`lib/data/services/trip_planner_service.dart`).
- Screens: `TripPlannerScreen.open(context, ownerKind:, ownerId:, rideId:)` (host planner; riders get the itinerary), `MultiDayPlannerScreen`, `DayEditorScreen`, `ItineraryView` (embedded in a ride page or full screen; ride-day view), `CarryListSheet.show`, `SomeDaysSheet.show` (`lib/presentation/trip_planner/planner/`).
- Offline: `GET /planner/...` and `/trip-templates` are in the OfflineSync read cache; checks, days and seen are in the write queue.
