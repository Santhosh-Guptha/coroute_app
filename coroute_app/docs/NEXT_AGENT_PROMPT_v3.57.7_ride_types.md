# CoRoute v3.57.7 (+10044): ride kinds, pre-ride checklist, trips in the calendar, daily commute

The owner approved the design canvas "CoRoute Ride Types" (9 screens) on 23 Nov 2026, with these answers:
- The five kinds of ride are right.
- A meet-at-the-destination ride ends by itself 15 minutes after the last rider arrives.
- Adding accepted trips to the calendar is on by default.

Shanmuk's field notes behind it:
- "Differentiate long trip, daily commute, plan trip, meet at a point, movie (no start point)."
- "Handle every kind of ride, with its own alerts and routing."
- "Saved destination and one-click start for the commute."
- "A checklist the owner customises, riders tick, some items mandatory."
- "Accepting a trip should add it to the calendar."
- "In a movie ride, show each user the destination; no fallen-behind alerts."

Rules are unchanged:
- No secrets.
- No git commits or resets from cloud forks.
- Release only with `deploy/release.sh` (vm2 → vm1 → vm3).
- Production data is read-only.
- SOS, crash detection, emergency texts, Medical ID, ride lock and the lock-screen cockpit are never weakened.
  `src/ride_kind.js` has an `ALWAYS_ON` set (SOS, possible incident, incident check, offline, stale, battery, no reply, check-in, overspeed, follow-up) that no kind can mute. A test checks it.

## What changed

### The kinds (gateway `src/ride_kind.js`, app `lib/domain/ride/ride_kind.dart`; both use the same rules)

| Kind | Start | Group alerts* | Routing | Ends |
|---|---|---|---|---|
| together (default, every older ride) | one start | on | group route | host |
| meetup | meeting point | **off while gathering**, on after | each rider to the meeting point, then the group route | host |
| destination (movie, dinner) | **none** | **off** | each rider from where they are to the destination | **automatically 15 min after everyone arrived** (never with an alert open) |
| commute | none (solo) | off | to the saved place | rider |
| long | one start | on | group route | host |

*Group alerts = the group-shape alerts: SEPARATED, BEHIND_SWEEPER, GROUP_STOPPED, CONVOY_SPLIT(_RESOLVED), STOPPED, OFF_ROUTE, SWEEPER_DISTRESS(_RESOLVED). On the app side: missing-rider check, stretch, group break and falling behind. The silent-rider check stays on.

- **Meet-up phase 2** starts when the host taps "Everyone's here, ride" (`POST /convoys/:id/gathering {start:true}`), or by itself when every rider (2 or more) has a fresh fix within 150 m of the meeting point (`timeline._rideKindTick`).
- This also fixes a v3.60 bug: the old "meet first" switch still raised fallen-behind / separated alerts while riders were coming from their own places.

### Gateway

| File | Change |
|---|---|
| src/ride_kind.js (new) | Kinds, `groupAlertsActive`, `eventAllowed`, `meetupAllHere`, `destinationDone`, `publicKind` |
| src/convoys.js | `rideKind` stored on create. Destination and commute rides never gather. The snapshot and the GATHERING event carry `rideKind` and `groupAlerts` |
| src/timeline.js | `_open` / `_instant` skip events the kind does not allow. `_rideKindTick` runs from `tick()`: meet-up auto phase 2 and destination auto end |
| src/trip_plans.js | `rideKind` on plans (create / PATCH / summary / preview / Start); destination plans have no start or meeting point. Checklist (`cleanChecklist`, `readinessOf`), `setChecklist`, `setChecks`, `nudge`. The 1 h reminder names the required items still open |
| src/trip_plan_routes.js | PUT /trips/:id/checklist, PUT /trips/:id/checks, POST /trips/:id/nudge (all WEB; rows added to deploy/route_split.md; the Caddy matcher is unchanged because only WEB routes were added) |
| src/push_catalogue.js | TRIP_CHECKLIST (rides, normal priority) |
| docs/trip_plans_api_v364.md | v3.57.7 section |

### App

- **New ride → "What kind of ride is it?"** (`presentation/rides/ride_kind_picker_screen.dart`). Home's Start ride and My trips' plan button open it.
- **Planner** (`TripPlannerScreen(rideKind:)`):
  - destination: no start row (note: "everyone starts where they are"), no stops or round trip; Review needs a destination;
  - meetup: the start row is "Meeting point" (required) and the meet-first switch is forced on;
  - the kind is sent to the gateway.
- **Daily commute** (`presentation/commute/commute_screen.dart`, `data/services/saved_places_store.dart`, `domain/commute/saved_places.dart`):
  - saved places stay on the phone (up to 8);
  - the featured card is the place you are going to (not the one you are at; usual time, else office in the morning and home later);
  - one-tap Start creates a `commute` ride (startMode now);
  - optional weekday reminder 10 min before the usual time (local notifications, channel `coroute_commute_reminders`, ids 4820-4883);
  - offline → the offline solo ride.
- **Trip page redesign** (`trips/trip_page_screen.dart`):
  - chips for the kind and round trip;
  - a draft shows "No date yet" with a "Set a date and time" button;
  - host buttons Invite / Edit route / Chat (with an unread badge);
  - the host's readiness card;
  - checklist progress on each rider and a Nudge button;
  - the rider's own checklist card;
  - the Calendar row;
  - the Start hint names riders missing a required item (it never blocks);
  - no meeting-point heading card for destination trips.
- **Checklist** (`trips/trip_checklist_screens.dart`, `domain/trips/trip_checklist.dart`):
  - templates: Long trip / Day ride / Rain / Night;
  - add, reorder or remove items, and a Required switch on each;
  - riders tick their own copy (optimistic, rolled back on failure);
  - items marked contact / medical tick themselves when an emergency contact or Medical ID is set.
- **Calendar** (`data/services/trip_calendar_sync.dart`, `domain/trips/calendar_sync.dart`, `trips/trip_calendar_prompt.dart`, Android `CalendarChannel.kt`):
  - asked once, with an explanation, the first time I'm going to (or host) a trip with a date;
  - then every list refresh syncs: add on going / host, update when the time / name / place changes, remove on cancel / leave / draft;
  - events of rides that happened are kept;
  - a Settings switch (on by default) sits in the trip page's Calendar row;
  - "Send to another calendar app" keeps the old .ics share.
- **Cockpit "Who's on the way"** (`rider/widgets/arrival_board_card.dart`, `domain/ride/arrival_board.dart`):
  - destination rides, and meet-ups while gathering, show each rider's distance and ETA, arrivals and not-started riders;
  - the host gets "Everyone's here, ride";
  - destination rides route each rider to the destination on their own.
- `ConvoyModel.rideKind` / `groupAlertsActive`; `GroupSafetyService` checks run only while `groupAlertsActive`.
- `TripSummary.rideKind` / `meetingPointName`; `TripDetail.checklist` / `myChecks`; `TripRider.ready`; push type TRIP_CHECKLIST.

### Android (needs a build; review before release)

1. **`CalendarChannel.kt` (new)**, registered in `MainActivity.kt` (two lines: register + cleanup).
   - It writes only CoRoute's events, into the primary writable calendar.
   - It reads the calendar list only to choose where to write.
2. **AndroidManifest:** `READ_CALENDAR` and `WRITE_CALENDAR`, with a comment explaining why.
   - Play: no restricted-permission form is needed.
   - Data safety: calendar data stays on the device. Nothing is collected or shared.
   - The privacy policy needs one line ("trips you accept can be added to your phone calendar; CoRoute writes only its own events").
3. **If the keep_ride_alive patch is applied** (`docs/patches/keep_ride_alive/MainActivity.kt` replaces MainActivity), add the same two `coroute/calendar` lines to the patched file.

## Tests

- **Gateway** `test/ride_kinds_3577.test.js` (8):
  - pure rules;
  - ALWAYS_ON never muted;
  - a live destination ride opens no group events while OFFLINE still opens;
  - meet-up phase 1 has no SEPARATED, then auto phase 2;
  - destination auto-end is held while an alert is open;
  - plans: kind, destination needs a destination, PATCH, and Start carries the kind;
  - checklist: cleaning, ticks, host vs rider view, managers only edit, nudge with 30-min limit, 1 h reminder text.
- **App** `test/ride_types_3577_test.dart` (16, pure): kinds, checklist, calendar planner, commute suggestion and reminders, arrival board.
- **Cloud results:**
  - `dart analyze lib test`: no issues;
  - gateway full suite: 1843 pass, 1 fail. The failure is `business_summary_356` "sent once per week…".
    - It depends on today's date: the week window is 23-29 Nov, so the seeded alerts fall outside it.
    - It is untouched by this round. Check whether it passes on another day, or fix the test's clock.
  - Related suites: trip_plans_364, scenario_convoy, timeline, group_stop_364, route_split_356, route_policy_357, net_compat all pass.
- **Needs `flutter test` on the release machine:** the widget tests around the trip page (keys kept: trip_invite, trip_start, trip_join_live, trip_chat, trip_heading_switch, trip_time_passed), the planner (planner_meet_first, planner_round_trip, planner_save_route) and the cockpit gathering card.

## Release steps (release agent)

1. Gateway: `deploy/release.sh` (vm2 → vm1 → vm3). Then check that `GET /api/trips/<id>` returns `rideKind`, `checklist` and `myChecks`.
2. App 3.57.7+10044:
   - run `flutter analyze` and `flutter test`;
   - build;
   - check the merged manifest has both calendar permissions.

## Device QA

1. **New ride shows 5 kinds.** Destination → the planner shows no start row; Review without a destination says "Pick where everyone meets."
2. **Destination ride with 2 phones from different places:**
   - each phone is routed to the destination;
   - "Who's on the way" shows ETAs;
   - there are **no** fallen-behind / separated / group-stop alerts, while SOS and crash detection work;
   - after both arrive and 15 min pass, the ride ends by itself;
   - with an SOS open it does not end.
3. **Meet-up:**
   - phase 1 has no group alerts and shows the meeting-point board;
   - "Everyone's here, ride" starts phase 2;
   - also leave it alone with both phones at the point: phase 2 starts by itself within a few seconds;
   - group alerts work afterwards.
4. **Commute:**
   - save Office and Home;
   - the featured card switches with the time and your location;
   - Start → solo ride, no group alerts;
   - the weekday reminder arrives 10 min before the usual time.
5. **Trip page (host, draft):**
   - "Set a date and time" shows;
   - after setting a date, Chat / Invite / Edit route work;
   - the checklist template adds items, a Required switch can be turned on, and Save works;
   - a rider ticks items, and the host sees "4/6, 1 required missing" and Nudge (the rider gets the push; a second Nudge within 30 min says try later);
   - Start hint names the rider and the ride still starts.
6. **Calendar:**
   - rider taps I'm going → the one-time sheet appears → Allow → the event is in Google Calendar with a 60-min reminder;
   - the host changes the time → the event moves;
   - the host cancels → the event is removed;
   - the rider leaves → removed;
   - Not now → never asked again, and the Calendar row switch can turn it on later;
   - turning the switch off keeps existing events.
7. **Older app build (10043) joining a destination ride:** it rides normally. The gateway still mutes group alerts for everyone in that ride.
