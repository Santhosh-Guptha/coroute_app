# Speed, response, latency and background (scenario list section B) — v3.64 audit and changes

Status: exists = already in the code before this round; partial = some of it existed, gap closed or noted;
new = added this round. Evidence = file (and what to look at). No device was available: the numbers below are
code measurements; phone targets and how to measure them are at the end.

| # | Item | Status | Evidence / change |
|---|------|--------|-------------------|
| B1 | Cold start < 1.5 s | partial -> fixed | `main.dart` already ran start-up reads in parallel (round 7) and warms later screens after first frame (`startup_warmup.dart`). **Found two real costs before the first frame:** (1) `TileCache.open` scanned the whole saved-tile folder (one `stat` per tile, ~20k files with a full 300-500 MB cache = seconds on a slow phone) before `runApp`; now `syncScan: false` (background index; `lookup()` already checks the file itself until indexed; scan skips tiles stored meanwhile). (2) `tz_data.initializeTimeZones()` (decodes the whole time-zone database) ran before the first frame although only `AlarmNotifier` uses it and it initialises it itself; removed from `main`. |
| B2 | Cockpit open < 1 s with last known position | exists | `convoy_service._getCurrentPosition` uses a last-known fix under 2 min; cockpit `lastKnown:` provider. New timer `cockpit_open` measures it. |
| B3 | Map 60 fps: throttled markers/track/route | done (r38) | Before: one rebuild per ConvoyService notify (~1-2 Hz) rebuilt every map layer, and `appTileLayer()` made a NEW tile provider on every rebuild. Now `LayerMemo` (`lib/presentation/rider/cockpit/layer_memo.dart`) hands back the same layer widget while its inputs are unchanged, so Flutter skips those subtrees: tile layer (one provider; inputs data saver, theme, cache), ridden track, route line, route essentials, stops/destination layer. The bike plan is worked out once per build (was twice). Never memoized (rebuild every time, as before): rider markers, safety markers (SOS, crash, rider down, incidents, responders), the way to an emergency, places near me, public rides, weather badges, rider stops. The rest of the cockpit (HUD, banners, rider list) still rebuilds with the ride; a full Selector split is left for a profiler session on a phone. |
| B4 | Tap reacts < 100 ms | exists | Design-system buttons give pressed state + haptics; nothing awaits the network before the visual response in the main actions. |
| B5 | Optimistic updates with rollback | partial -> new | RSVP (trip_plans_service), chat (pending bubble + clientId) already optimistic. **New:** Pause / Resume (`convoy_service.updateTripStatus`) show at once and roll back on refusal. Start-from-plan and End stay confirmed-only (End can be refused by an open SOS; the cockpit must never look ended while help is coming). |
| B6 | Position < 1 s; slow-link mode | partial -> new | Adaptive rate (1 s fast .. 30 s parked), compact binary `pos2` frames, server coalescing exist. **New:** `SlowLinkDetector` (`domain/net/slow_link.dart`): RTT from app PING/PONG (one 60-byte PING a minute in a ride when the link is busy; keep-alive pings when quiet); smoothed RTT > 1.2 s for 3 samples -> slow, < 0.6 s -> normal; an unanswered PING counts as 20 s. While slow the position rate uses its data-saver profile (`convoy_service` rateCtx `lowData`). SOS / group alert are never slowed (adaptive_position_rate ignores lowData when critical or own SOS). |
| B7 | Reconnect ~10 s, backoff, ordered queue | exists | `RealtimeService` backoff policy, `retryNow` on server reached / app resume, 50 s dead-link detection (v3.64), outbox flushed in order after re-JOIN. New timer `reconnect` (loss -> HELLO). |
| B8 | Screen off positions | exists | v3.64 earlier: keep-alive PING, GPS watchdog, foreground service, battery exemption prompt. |
| B9 | OEM app killers | partial -> new | Brand guide existed (`oem_battery_guide.dart`, shown from pre-ride checks). **New:** detection: `RideHeartbeatService` writes a heartbeat every 30 s while a ride is live; on the next start a gap of 2 min-12 h means the app was closed mid-ride -> one-time Home card "Your phone closed CoRoute" with "Fix battery settings" (brand steps) and a `closed_during_ride` diagnostics entry (`ride_kill_detector.dart`, `closed_during_ride_card.dart`). |
| B10 | Doze / battery saver tip; safety high-priority path | done (r38) | In-ride: when Android battery saver turns on during a live ride (`battery_plus` isInBatterySaveMode, checked every 60 s), the cockpit shows one quiet notice per ride, "Battery saver is on: location may pause..." with Open settings (new native `openBatterySaverSettings` in SafetyChannel.kt, falls back to the app battery page). Below every safety card, never while an emergency is open, never spoken (`lib/domain/perf/power_save_tip.dart`). Pre-ride check and device profile as before. |
| B11 | Battery < 8 %/h riding | exists | Adaptive GPS cadence by speed band, parked/idle profile, no GPS without a live ride (planned trips do not track). |
| B12 | Hot phone / low battery adaptation | done (r38) | The thermal status was already read natively (RideWindowChannel.kt `thermalStatus` / `onThermalChanged`, for the lock-screen cockpit). `HeatPolicy` (`lib/domain/tracking/heat_policy.dart`): SEVERE (3)+, or MODERATE (2) with battery < 15 % not charging -> one step gentler GPS for the position stream (the existing low-battery cadence), no background tile downloads, relaxed camera frame rate; back to normal after 60 s at LIGHT (1) or cooler. Never the mesh, SOS, crash detection, rider down, emergency texts or alert rates, and off at once while an emergency is open (SOS raise and incoming ALERT re-check it). Wired in main.dart (LockScreenCockpitService thermal -> ConvoyService.setThermalStatus). |
| B13 | Capped caches, no leaks | partial -> fixed | Tile cache has a byte budget + LRU prune; track cap 1,500; diag ring 500; chat 90 days. **Found:** tile prune was quadratic (`List.contains` inside the LRU pass): 20k tiles = 340 ms on this server CPU (~1-1.7 s on a mid phone, on the UI isolate, also mid-ride when a store crosses the budget) -> 7 ms with a Set. |
| B14 | Small cached images, initials first | exists | `AppNetworkImage` decodes at display size (`ResizeImage.resizeIfNeeded`), person widgets show initials until loaded. |
| B15 | First-run map in background | DONE (v3.64 round 2) | `MapAroundMe` (lib/domain/map/map_around_me.dart, pure) + `MapAroundMeService` + `TilePrefetcher.downloadArea`: ~25 km around the last known position (z9-12 25 km, z13 15 km, z14 8 km, z15 4 km, cap 3500 tiles), first sign-in then monthly or after moving >40 km; Wi-Fi (mobile only if allowed), battery >30 % or charging, never in a ride/SOS (stops at once), no permission prompt, normal cache cap; Settings > Ride > Offline map. |
| B16 | Push priority | exists | `push_catalogue.js`: high priority only for safety and ride-started; tap routing `push_routing.dart`. |
| B17 | Background jobs batched, never during SOS | partial -> new | Prefetch already skips low battery. **New:** `BackgroundJobGate` + automatic diagnostics uploads wait while a ride/SOS is busy or the phone is offline / on mobile data with low battery, retry in 15 min (rider-asked uploads go at once). |
| B18 | Speed timers in diagnostics | new | `PerfStats` (`domain/perf/perf_stats.dart`): `cold_start` (main -> first frame rasterized), `cockpit_open`, `link_rtt`, `reconnect`; p50/p95/max of the last 50; written to the diagnostics log every 10 min when new (`perf` entry, numbers only) and before every diagnostics upload (`perf_diag_flusher.dart`). |

## Server (gateway) latency
Position fan-out was already built for speed: each position is serialised once and the same string goes to every
peer (`ws.js _fanoutPosition`), big rooms coalesce, interest management limits far riders, `pos2` binary frames.
Benchmark (scratch, this server, per 1,000 positions): build-once 1.3 / 2.6 / 0.9 ms vs a per-recipient stringify
10.7 / 66.9 / 201 ms for 8 / 50 / 200 riders. No server change was needed.

## On phones: what to measure (Settings > Diagnostics > Send log, then read the `perf` entries)
| Metric | Target (p50) | How |
|---|---|---|
| cold_start | < 1500 ms (mid phone), < 2500 ms (low-end) | kill the app, open it 5 times |
| cockpit_open | < 1000 ms | open the cockpit 5 times in a live ride |
| link_rtt | < 800 ms on 4G; slow-link turns on above ~1200 ms | ride 20 min including a weak-signal stretch |
| reconnect | < 10 s after signal returns | airplane mode 2 min during a ride |
| battery | < 8 % per hour riding, screen off | 1 h ride, note battery start/end |
| closed_during_ride | card appears after a forced kill mid-ride | Xiaomi/Oppo/Vivo/Samsung: ride, swipe the app away, wait 3 min, reopen |
Also check: no jank when the tile cache is full (300 MB+) on app start and while riding.


## Round r38 additions (B3, B10, B12)
- Files: `lib/presentation/rider/cockpit/layer_memo.dart`, `lib/domain/tracking/heat_policy.dart`, `lib/domain/perf/power_save_tip.dart`,
  `test/cockpit_heat_powersave_364_test.dart` (9 pure tests); edited `live_cockpit_map_screen.dart`, `convoy_service.dart`,
  `main.dart`, `safety_native.dart`, `android/.../SafetyChannel.kt` (one line: `openBatterySaverSettings` ->
  `Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)` through the existing `start()` helper; `Settings` already imported).
- Device QA:
  1. Flutter DevTools > Performance overlay in profile mode on a mid phone, 3-phone ride: UI and raster bars under 16 ms while
     riders move; "Track widget rebuilds": the tile, route, track and stops layers do not rebuild on position updates.
  2. Tiles do not flicker or reload while riding (one tile provider now).
  3. Battery saver: start a ride, turn Android battery saver on: within 60 s the notice appears once; Open settings opens the
     battery saver page; dismiss: not again this ride; with an SOS open: no notice.
  4. Hot phone: `adb shell cmd thermalservice override-status 3` during a ride -> diagnostics show the gentler GPS cadence,
     tile prefetch paused; raise an SOS -> full-rate GPS at once; `override-status 0`, wait 60 s -> normal; `cmd thermalservice reset`.
