# CoRoute 3.57.0+10037 release: handoff for the release agent

Paste everything inside the block below into the release agent.

```markdown
Release CoRoute 3.57.0+10037 (app) / gateway 3.57.0. The cloud work is synced into the working tree (round r34,
md5-verified; zip in _incoming/). Version numbers are already bumped (pubspec 3.57.0+10037, gateway/package.json 3.57.0;
also bump gateway/package-lock.json "version" fields to 3.57.0 with `npm install --package-lock-only` if your process needs it).
Same rules as before: no secrets/IPs/OCIDs/e-mails in commits or chat; production data read-only; never weaken SOS,
crash detection, emergency texts, Medical ID, ride lock or lock-screen cockpit; release only through gateway/deploy/release.sh
(vm2, health, vm1, then vm3); never hot-copy files; never sign tokens or write production collections by hand.

## What is in it
1. Planned trips (approved design canvas "CoRoute Planned Trips"; contract docs/trip_plans_api_v364.md)
   - "Plan for later" saves a plan (trip_plans / trip_plan_members / trip_push_queue collections), shows Trip planned,
     and never opens the cockpit. A plan never takes the live-ride slot, ride lock, tracking or crash detection.
   - My trips (Upcoming / Drafts / Past), Home "Your trips" + invitations, trip page (host and rider), invites (friends,
     crews, link /join/<code>, code), RSVP, co-host, edit time/meeting point, cancel with note, message riders, reminders
     prefs, mute, add to calendar (.ics), Heading to the meeting point (5 s positions to going riders, 60 min window),
     Start (host cockpit) and Join ride (rider cockpit only after join-live), running late, time-passed prompts.
   - Pushes: TRIP_INVITE, TRIP_RSVP (10 min digest), TRIP_CHANGED, TRIP_CANCELLED, TRIP_REMINDER_EVE (20:00 local),
     TRIP_REMINDER_HOUR, TRIP_MAYBE_NUDGE, TRIP_READY, TRIP_LATE_HOST (+3 h), TRIP_NOT_STARTED (+24 h), TRIP_STARTED,
     TRIP_HEADING, TRIP_RUNNING_LATE, TRIP_MESSAGE. Leased job `trip-plans` (WEB node, every minute).
   - Compat: only builds >= TRIP_PLANS_MIN_BUILD (10037) use plans; older builds keep the old planned ride room.
     Join with a plan's code before start: 409 PLAN_NOT_STARTED. Plans made by 10036 as PLANNING rooms are not migrated.
2. Profiles everywhere (docs/profiles_everywhere_v364.md)
   - One person card {username, displayName, avatarUrl} in people APIs (src/people.js), block/deleted aware, never PII.
   - Public profile for any signed-in, non-blocked rider: cover, picture, first name, rider since, crews in common,
     mutual friends, trips/km (switch "Show my ride totals to everyone"), friends see more. GET /users/id/:userId/profile
     only with a shared relation. POST /users/:username/report (admin: GET /admin/user-reports).
   - App: PersonAvatar / PersonTile / PersonChip open the rider profile (as a sheet over a live ride); pictures in ride
     cards, cockpit lists, map name pills (bike marker and SOS cues unchanged), trip pages, chat, reviews, leaderboard, report.
3. Push notifications for everything (docs/push_catalogue_v364.md): 54 types (23 new), 9 categories with per-user
   settings (GET/PUT /api/me/notification-prefs), Safety locked on, quiet hours 22:00-05:00 (silent channel), block-aware,
   10 min de-dup, digests. App: Settings > Notifications, Android channels per category (SOS channels unchanged),
   routing for every type, Accept / Not now buttons for friend requests and community invites, Android 13+ permission card.
   Push types use only A-Z, 0-9 and _ (TRIP_REMINDER_HOUR, not _1H).
4. Route weather on the trip page: planner sends polyline/durationS with a plan.

## Checks already run in the cloud copy
- Gateway full suite 1784 / 1784. dart analyze lib test: no issues. Play payments scan: 0 hits.
- Pure tests: trip_plan_364, person_ref_364, push_routing_355, notification_categories_364 and earlier *_364: pass.
- NOT run (needs Flutter SDK): flutter test, incl. trip_widgets_364_test and existing widget tests touched
  (leaderboard reformatted, profile/chat/cockpit sheets). Run `flutter test` and fix red before building.

## Deploy
1. Commit on a branch; `cd gateway && npm test` (background); `node deploy/gen_caddy_routes.js --check`
   (Caddyfile.vm1 regenerated: new /api/trips*, /api/me/notification-prefs, /users/... routes).
2. New env vars (optional, documented in .env.example): TRIP_PLANS_MIN_BUILD=10037, TRIP_PLANS_TZ=Asia/Kolkata
   (+ any push/notification ones listed there). Check the new collections are created on first use (SODA auto-create);
   the trip_plans index on status+scheduledAt is created by the module.
3. Deploy vm2 -> health -> vm1 -> vm3. Smoke: /api/health; GET /api/trips?scope=upcoming with a test rider (200, []);
   GET /api/me/notification-prefs (200).
4. Build AAB + APKs, internal testing. Update the privacy policy / Data safety if needed: profile pictures and covers
   visible to signed-in riders (already declared as user content?), "Show my ride totals" switch, notification categories.

## Device QA (two phones A host, B rider; tick each)
Planned trips: A plans for Sat -> Trip planned, Done -> Home, no cockpit, no foreground notification. A invites B (friend)
-> B push with I'm going / Can't go -> B going -> A gets RSVP digest. B opens /join/<code> link signed out -> sign in ->
invitation. My trips tabs. A edits time -> B TRIP_CHANGED. A messages riders. Reminders (use a plan 70 min ahead):
1 h push with Heading there; B heading -> A start sheet shows B on the way. A Start -> A cockpit; B TRIP_STARTED -> Join ride
-> B cockpit. A ride while another plan exists: no conflict. A on a live ride tries to start a plan -> "You are on another ride".
Plan 3 h past -> Start / New time / Cancel. Cancel with note -> B push. Old build (10036) joining a started plan by code works.
Profiles: tap pictures on ride card, cockpit list (opens as sheet, ride keeps running), trip page, chat, review, leaderboard
-> profile with cover; blocked user shows "not available"; totals switch; report.
Push: Settings > Notifications toggles (Community off -> no community push); quiet hours (friend request 23:00 silent,
regroup still rings); friend request Accept from the notification; app closed during ride: join request, regroup,
pause/resume, weather warning, ride ended; password change push; Android 13 permission card.
SOS (regression): SOS, crash, rider down, emergency texts all work as before on a live ride.

## Owner decisions still open
- Approve admin console screenshots; Play Data safety text; the 2 alert data repairs; promote internal testing.
- Not built yet: trip chat (design shows Chat; uses Message riders for now), route editing after saving a plan,
  "My trips" in the + sheet, foreground system notifications with buttons (foreground uses an in-app banner).
```
