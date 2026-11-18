# CoRoute v3.64 release: handoff for the release agent

Paste everything inside the block below into the release agent.

```markdown
You are releasing CoRoute v3.64 (next build after 3.55.0+10035, e.g. 3.56.0+10036 by your usual convention).
Repo: coroute_app (Flutter app + gateway). The cloud work is synced into the working tree (rounds r30 + r31, md5-verified; zips in _incoming/).
Your earlier local edits of convoys.js and user_dossier.js are backed up in _incoming/backup_r30 (the dossier fix is kept;
the convoys S1 diff is superseded, see section 0). Do not commit _incoming/.
Rules (unchanged): never commit or print secrets (.env, key.properties, keystores, FCM JSON, SMTP/SMS/Razorpay keys,
DATA_ENC_KEY, BLIND_INDEX_KEY, MESH_KEY_SECRET, CLUSTER_CREDENTIALS.md); no real IPs/OCIDs/e-mails in tracked files;
production data is read-only (repairs need the owner's written OK); support/out/ is never committed; never weaken
SOS, crash detection, emergency texts, Medical ID, ride lock or lock-screen cockpit.

## 0. Supersedes
- The earlier uncommitted "S1" diff in gateway/src/convoys.js (auto-resolving SOS when a ride ends) is REPLACED.
  New rule: a host cannot end a ride while an SOS is open (409 OPEN_EMERGENCY, app shows "SOS still open");
  a system end (everyone left / stale ride) or an admin force end closes open alerts with resolveReason RIDE_ENDED
  and audits SOS_CLOSED_RIDE_END. Do not re-apply the old diff.
- The 2 alert data repairs proposed in the diagnostics handoff are NOT done. They need the owner's written OK.

## 1. What is in this release
| # | Item | Where |
|---|------|-------|
| 40 | Music ducks to ~30% for normal alerts, pauses only for SOS / crash / rider down / very-near siren | lib/domain/audio/alert_audio_policy.dart, audio_priority_manager, voice_service, TtsChannel.kt |
| 41 | Focus mode (manual): DND priority-only, calls ring, alarms/media and our SOS still sound; auto-off at ride end, sign-out, app exit; restores the rider's previous DND, also after a crash | FocusModeChannel.kt, MainActivity.kt, lib/domain/focus, focus_mode_service.dart, cockpit_quick_toggles.dart, glove quick settings |
| 42 | Spoken turn-by-turn (new) with a small voice button on the cockpit map pill; safety alerts never muted by it | turn_voice_gate.dart, turn_voice_service.dart, hud_controls extras |
| 43 | Instant provisional route line, reroute replaces the line, live ridden track from local GPS; gateway retries straight-line fallbacks at 20/60/180 s | provisional_route.dart, live_trail.dart, convoys.js, cockpit |
| 44 | Screen-off positions: app PING keep-alive (dead link found in 50 s, not 100-140 s), GPS watchdog, 5 s cadence before start | link_keepalive.dart, gps_watchdog.dart, location_cadence.dart, realtime_service, convoy_service |
| 46 | Mandatory e-mail confirmation: new sign-ups already verify first; older accounts get 7 days (EMAIL_VERIFY_GRACE_DAYS), then only NEW rides need it (403 EMAIL_VERIFY_REQUIRED). Sign-in, a ride in progress and SOS are never blocked. Google and admins exempt | auth.js, routes.js, email_verify_banner.dart |
| 47 | Device profile sent by default (maker, model, OS, build, locale, tz, screen, permission levels, battery exemption), no identifiers; never shown in the app; visible in admin rider detail and the dossier tool | device_profile.js, POST /api/me/device-profile, device_profile_reporter.dart |
| 48 | Admin console: 41 menu entries -> 17 in 6 groups, tabs, no duplicates, all controls kept, old #/ links still work | gateway/public/admin/*, docs/admin_console_inventory_v364.md. OWNER MUST APPROVE the after screenshots first |
| 50 | One ride type: one rider = solo, anyone joins = group. Old builds' solo flags still work | convoys.js, app home/+ sheet |
| 51 | Plan / schedule / start any time; PLANNING -> STARTED <-> PAUSED -> ENDED; "Have you started riding?" prompt; round trip; POST /api/convoys/:id/schedule. Old builds without startMode start at once | convoys.js, ride_lifecycle, trip planner, cockpit |
| 52 | Stops: food (15-60 min) / ask why (60-120) / stay (2 h+), reviews, review points ledger with anti-abuse, place suggestions on the trip planner, moderation | stop_intel.js, road_and_places.js, stop_dwell.dart, stop_reason_sheet.dart, review_points_card.dart |
| 53 | Route weather: weather strip + gear advice + departure hint while planning; live WEATHER_UPDATE badges and banner during rides (MET Norway default, credit shown) | route_weather.js, POST /api/geo/weather/route, GET /api/convoys/:id/weather, route_weather*.dart |
| 6 | Sudden logout: website idle 7 days (SESSION_WEB_IDLE_MIN), admin console keeps 30 min; app never signs out for inactivity; app retries refresh before giving up, records the cause, uploads diagnostics (auto_signout); server replaces stale sessions of the same phone (ride lock carried over) | api_client, auth_service, sessions.js, security_routes.js |
| 7 | Admin website sign-in: ONE sign-in, 2-step code asked once, goes straight to /admin | auth.js, signin.js |
| 8 | 2-step on/off for admins (code required to turn off; audited) | security_routes.js, admin My account page, AdminMfaCard |
| 52b | Admin Feedback -> Place reviews tab (flagged/reported/hidden, Publish/Hide audited as MODERATION); cockpit liked-place chip (silent, 300 m-5 km ahead, meal/stay times, never with an alert, 1 per 20 min) | place_reviews.js, ride_suggestion_picker.dart |
| 54 | Intelligence export pipeline, OFF by default: pseudonymised raw export (intel_export.js), nightly worker (tool/intel_worker, deploy/intel_worker systemd), read-only curated layers (intel_curated.js, GET /api/intel/curated/:layer) | docs/intel_worker_runbook_v364.md. Enable only after the owner approves the plan |
| 10 | Admin/operator/live maps 403: tiles now via our /tiles/ proxy (cache, identifying UA) | tiles.js, CSPs |

## 2. Checks already run in the cloud copy
- Gateway full suite: 1757 / 1757 pass (r31).
- dart analyze lib test: no issues. Play payments policy scan: 0 hits.
- Pure Dart tests (all *_364 plus speed_audio_policy, location_cadence): all pass.
- NOT run here (needs Flutter SDK): flutter test widget tests, incl. turn_voice_gate_364_test, audio_and_calls_355_test,
  stop_reviews_service_364_test, road_places_355, after_ride_reviews_persist, ui10_shell_nav_test,
  minimized_cockpit_sheet_test, fit_row_widget_364_test. Run `flutter test` and fix anything red before building.

## 3. Deploy
1. Commit on a branch; `cd gateway && npm test` (run in background, >10 min); `node tool/gen_caddy_routes.js --check`
   (Caddyfile.vm1 was regenerated for the new routes).
2. New env vars (all optional, defaults shown; documented in gateway/deploy/.env.example):
   SESSION_WEB_IDLE_MIN=10080, EMAIL_VERIFY_GRACE_DAYS=7, TILE_UPSTREAM, TILE_CACHE_MAX=4000, ROUTE_WEATHER_EVERY_MIN=30.
   Intelligence (leave unset = off): INTEL_EXPORT_ENABLED, INTEL_PSEUDO_KEY, INTEL_RAW_PAR_URL, INTEL_CURATED_ENABLED and friends
   (see .env.example and docs/intel_worker_runbook_v364.md). Secrets go in the server env / Vault only.
   Keep WEATHER_PROVIDER as MET Norway unless a paid Open-Meteo plan exists (its free tier is non-commercial).
3. Deploy gateway to vm2 (web) and vm1 (live), reload Caddy, smoke: /healthz, /tiles/3/4/2.png (200 image),
   admin sign-in on the website (one screen, code once), /api/geo/weather/route with a test token.
4. Build the app (bump version), install on 2 phones, run section 4, then Play internal testing.
5. Privacy policy and Play Data safety BEFORE the Play upload:
   - Device info: text in docs/privacy_device_info_v364.md ("App info and performance -> Diagnostics"; Device or other IDs: NO).
   - Stops: "stops you make (rounded to ~80 m), kept 90 days, used for reviews, review points and suggestions" (Location -> Approximate, App functionality / Analytics).
   - Weather credit line: MET Norway (CC BY 4.0) is shown under the weather strip.

## 4. Device QA (real phones; tick each)
Music/Focus/Voice: Spotify + hazard/regroup/over-speed/fatigue -> ducks and comes back; SOS/crash/rider-down/near siren -> pauses then resumes;
Focus on -> a call rings, WhatsApp silent, our SOS sounds; Focus restores after ride end / sign-out / swipe away / force stop / crash;
turn voice says "in 400 m" then "in 100 m", voice button off stops turns only, survives restart.
Routing/background: screen off 20 min, second phone sees updates every 1-2 s, no gap > 50 s, ridden track continuous;
wrong turn -> new line within ~8 s, old line gone; change destination -> dashed line at once then solid; airplane mode 2 min -> reconnects ~10 s.
Lifecycle: plan -> not started; ride off -> "Have you started riding?", Not yet snoozes 10 min; start/pause/resume/end seen by members;
SOS while paused alerts and blocks ending until closed; schedule + change time; round trip returns to start; solo -> friend joins -> group;
old build against new gateway still starts at once; before start positions every 5 s.
Stops/reviews: 20 min unmapped dhaba -> food question -> +20 points; 90 min -> "why"; 2 h -> stay question; no question while moving or with SOS open;
same place twice a day -> no extra points; suggestion strip on the planner; admin hides a review -> points drop.
Weather: rain route -> rain icon + rain-suit advice (+ maybe "leave 1 h later"); cold dawn -> jacket/gloves; live badges ~30 s after start;
SOS -> badges hidden, nothing spoken; data saver -> no weather calls.
Accounts: older unverified account -> banner with date, link works; after 7 days new ride -> dialog, ride in progress + SOS fine;
re-sign-in mid-ride same phone then second phone -> still 423; host end with SOS open -> "SOS still open";
admin website sign-in -> one screen; 2-step off needs a code; admin console maps load (no 403); website stays signed in after 2 h idle.
Device info: admin rider detail shows phone info; the app shows none.
Place reviews: admin Feedback -> Place reviews lists a reported review, Hide/Publish works and shows MODERATION in the audit;
lunch-time ride toward a liked place -> silent chip 3-5 km before it (no buttons while moving), never with an SOS open, not again within 20 min.
Intelligence: with INTEL_* unset, nothing is exported (admin intel overview shows export off).

## 5. Owner decisions pending
- Approve the admin console after screenshots (admin_console_v364/after_*.png).
- Written OK (or not) for the 2 alert data repairs from the diagnostics handoff.
- Routing service concurrency (now one request at a time across all users) depends on the routing server's usage policy.
- Intelligence platform plan decisions: docs/CoRoute_intelligence_platform_plan_v364.md (worker VM, database slot, home region, Pay As You Go, retention).
- Privacy policy / Data safety text above.
- Intelligence: deleting an erased rider's raw files from the bucket is a documented monthly manual step (needs a delete-capable credential).
```
