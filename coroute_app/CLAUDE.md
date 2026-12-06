# CLAUDE.md: CoRoute project context for AI agents

> **Every session, every agent:** read the HAND-OFF block of [AGENT_BOARD.md](AGENT_BOARD.md) first and update it before you finish; it is the only channel between agents. Finished a build: set `STATUS: READY_FOR_REVIEW` (Log entry at the top, your Status rows, Open questions). It is how Claude and the Antigravity agent hand work to each other.

> **Roles (owner, 2026-11-30):** Claude = architect and reviewer (designs, validates, writes the build prompts, reviews). Antigravity = developer (builds, tests, device QA). See `AGENT_BOARD.md`.

Read this first. Read [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md) for the long history (owner decisions up to v3.55, the documents map). Read the newest `docs/NEXT_AGENT_PROMPT_v*.md` for the work in flight. If this file disagrees with the code, the code wins: fix this file.

Last updated: 6 Dec 2026. Live: v3.61.0+10052 (gateway 3.59.0). In flight: **v3.62** on `feature/v3.62-redesign`, built and pushed. **Start here: [docs/HANDOFF_v3.62_2026-12-06.md](docs/HANDOFF_v3.62_2026-12-06.md)** (state, open items, owner rules, how to test with `tool/qa/`).

## 1. Rules (never break these)

1. **Secrets.**
   - Never print, copy, commit or paste secrets: `CLUSTER_CREDENTIALS.md`, `.env`, `android/key.properties`, keystores, FCM JSON, SMTP/SMS/Razorpay keys, `DATA_ENC_KEY`, `BLIND_INDEX_KEY`, `MESH_KEY_SECRET`, `JWT_SECRET`, DB passwords.
   - Never put real IPs, OCIDs, tenancy e-mails or key paths in tracked files. Use the `*.example` files with placeholders; the real values live in `inventory.local.env` (git-ignored) or OCI Vault.
   - The owner's e-mail address is private.
2. **Safety is never weakened.** This covers SOS, crash detection, emergency texts, Medical ID, ride lock and the lock-screen cockpit.
   - Every new rule that mutes alerts must keep these on: see `ALWAYS_ON` in `gateway/src/ride_kind.js`.
   - Offline layers never hold SOS (it has its own paths).
3. **No git commits, resets or deploys** unless the owner asks. Releases go only through `gateway/deploy/release.sh` (vm4 staging → vm2 → Pi web nodes → vm1). Never hot-copy files onto servers.
4. **Production data is read-only.** A repair needs the owner's written OK.
   - Personal data (e-mails, phones, medical, exact coordinates) stays out of reports, logs and commits.
   - `support/out/` and `audit_logs/` are never committed.
5. **No changes in the Play app that steer to payments.** No prices, coupons or buying words: `dart tool/play_policy_scan.dart` must print 0 hits. Payments happen on the website only.
6. **Competitor apps** (Trily etc.): layout ideas only, never copied.
7. **The owner's device folder disallows deletes.** Move unwanted files to `_to_delete/` instead.

## 2. What CoRoute is

A motorcycle **group and solo riding safety** platform for India (pre-launch). It has three parts:

- **Android app** (Flutter, `space.devmonks.coroute_app`, `lib/`):
  - live group map / cockpit, SOS (hold 3 s), phone crash detection with a countdown;
  - emergency texts from the rider's own SIM, lock-screen Medical ID;
  - intercom, riding roles (Lead / Middle / Sweeper), missing-rider checks, road hazards, offline maps;
  - planned trips with RSVP, chat, checklist and calendar; ride kinds; daily commute;
  - ride report and journey replay, expenses split, friends / crews / clubs, rider score.
- **Gateway** (Node.js 22, Express + ws, `gateway/src/`):
  - REST `/api/*` and WebSocket `/ws`;
  - the website, web admin `/admin`, operator console, emergency pages `/e/:token`, Ride Guardian `/watch`.
- **Database:** Oracle Autonomous DB (Always Free), reached through ORDS SODA, only from the gateway (`gateway/src/oracle/soda.js`, `repo.js`).

## 3. Architecture

### Servers (all free tier) — `gateway/deploy/inventory.example.env`

| Node | Role | Notes |
|---|---|---|
| vm1 | `GATEWAY_ROLE=live` + Caddy entrance (+ WireGuard hub for the Pis) | sockets, ride rooms, SOS. Caddy splits LIVE vs WEB routes (`deploy/route_split.md`, generated matcher in `deploy/caddy/Caddyfile.vm1`) |
| vm2 | `web` + hot mirror of live state | WEB routes first choice until a Pi takes over |
| vm3 | DR standby (`standby`), watchdog, offsite backups | `deploy/dr/promote_vm3.sh` |
| vm4 | staging / canary / intel worker | `release.sh` deploys here first |
| (any) | **v3.57.9 cluster placement**: every VM / Pi reports its specs and load; the admin (Servers → Cluster) decides which node runs which feature (web features, job groups, intercom voice node). Details: [docs/CLUSTER_PLACEMENT.md](docs/CLUSTER_PLACEMENT.md) | `src/cluster/*`, `deploy/agent/*`, `deploy/cluster/*`, `src/voice_node.js`. Live + SOS never move by click |
| pi8 / pi4 | Raspberry Pis at home behind WireGuard (plan: [docs/PI_SERVERS_PLAN.md](docs/PI_SERVERS_PLAN.md)) | pi8: web node, workers, Valhalla; pi4: monitoring, outside SOS probe, backup copy. Never the live primary |

- OCI NLB → vm1 (health `/api/health/live`).
- Every route must be classified LIVE or WEB in `route_split.md`; `test/route_split_356.test.js` enforces it.
- After adding routes, run `node deploy/gen_caddy_routes.js`.

### Gateway modules you will touch most

| Module | What |
|---|---|
| `app.js` | wiring, middleware, leased jobs |
| `routes.js` | main router |
| `config.js` | env (every variable must be documented in `deploy/.env.example`; a test checks) |
| `convoys.js` | ride rooms (create/join/status, snapshot, gathering, arrivals) |
| `ws.js` | socket protocol |
| `timeline.js` | ride events and alerts (STOPPED, SEPARATED, OFF_ROUTE, OFFLINE, incidents; `_open` / `_instant`) |
| `group_stop.js` | group-stop rule |
| `ride_kind.js` | v3.57.7: together / meetup / destination / commute / long; which group alerts apply; meet-up auto phase 2; destination auto end |
| `trip_plans.js`, `trip_plan_routes.js` | planned trips (TRP- ids), RSVP, reminders, checklist, nudge. API: [docs/trip_plans_api_v364.md](docs/trip_plans_api_v364.md) |
| `chat.js` | DMs, crew and trip chats |
| `push.js`, `push_catalogue.js`, `push_log.js` | FCM; every push type must be in the catalogue |
| `sos_*`, `emergency_sms_gateway.js`, `sos_receipts.js` | SOS fan-out, SMS, delivery receipts |
| `report.js` | ride report and journey data |
| `cluster/` | v3.57.9: catalog (placeable features), node_stats, planner (pure: capacity, fit matrix, suggestion), cluster (heartbeats, placement versions, Caddy snippets, job preference, auto), routes (`/api/cluster`, `/api/admin/cluster`) |
| `voice_node.js` | v3.57.9: standalone intercom audio edge, linked to the live node (`VOICE_RELAY_MODE=remote`) |
| `idempotency.js` | v3.57.8: Idempotency-Key replays for writes queued offline by the app |
| `mirror.js`, `job_lease.js`, `jobs/` | two-node mirror, leased jobs, job queue |
| `oracle/soda.js` | priority lanes (SAFETY / HIGH / NORMAL / BACKGROUND), adaptive budget, 429 backoff |

### App layers (`lib/`)

| Layer | What |
|---|---|
| `domain/` | **Pure Dart** rules with pure tests (no Flutter). Put logic here first. Examples: `ride/ride_kind.dart`, `trips/trip_plan.dart`, `trips/trip_checklist.dart`, `trips/calendar_sync.dart`, `net/offline_policy.dart`, `ride/arrival_board.dart`, `commute/saved_places.dart` |
| `data/services/` | ChangeNotifier services provided in `main.dart` (`MultiProvider`) |
| `presentation/` | screens. Design kit `core/ui/design_kit.dart` (DsCard, DsButton, DsChip, DsSwitchRow, DsScreenHeader), tokens `core/theme/app_theme.dart` / `app_palette.dart` (light + dark; teal primary, never hard-coded colours) |
| `android/app/src/main/kotlin/...` | platform channels (`coroute/<name>`, registered in `MainActivity.configureFlutterEngine`) |

Key `data/services/` (all provided in `main.dart`):
- `ApiClient`: REST, token refresh, offline layer hook.
- `ConvoyService`: live ride, socket outbox.
- `TripPlansService`
- `ChatService`
- `SafetyService`: crash, SOS.
- `GroupSafetyService`
- `TripCalendarSync`
- `SavedPlacesStore`
- `OfflineSync`

Native channels include `CalendarChannel` and `SafetyChannel`.

### Delivery and offline paths (know which one you are in)

| Data | Path without internet |
|---|---|
| Live ride socket actions (chat in ride, status, stop visited, SOS reply, check-in, roles) | `ConvoyService` outbox (`data/local/outbox_store.dart`), resent after re-JOIN, deduped by clientId |
| GPS track | `SqfliteTrackQueue` → `track_uploader` |
| SOS | `PendingSos` store + native SMS (`EmergencyTexts.kt`) + push twin; never waits on REST |
| REST reads of my own data | **v3.57.8 `OfflineSync` read cache**: sqflite `coroute_offline.db`, personal fields stripped, per rider, cleared on sign-out |
| REST writes (RSVP, checklist, chat, expenses, profile, reviews, votes...) | **v3.57.8 `OfflineSync` queue**: encrypted (secure storage), in order, folded, replayed with `Idempotency-Key`. Allowlist: `OfflinePolicy.writeRule` |
| Planned trip list | SharedPreferences cache in `TripPlansService` |

## 4. Recent rounds (newest first; each has a `docs/NEXT_AGENT_PROMPT_*` with details and device QA)

| Version | Round | What |
|---|---|---|
| 3.62 (branch, not released) | r49 | **Redesign + community**: Bold / Calm layouts on every tab, club / community / operator hosted rides, pillion seats, community + rider feed, Upcoming trips and early join, end-to-end trip planner, operators v2 (web console, trip leads), in-app Text size. No payments anywhere. [HANDOFF_v3.62_2026-12-06.md](docs/HANDOFF_v3.62_2026-12-06.md), decisions in `docs/design/v3.62_redesign/DECISIONS_community_operator_6dec.md` |
| 3.61.0+10052 | r48 | **Cockpit Layout, Photo Framing, Permissions UX, Accessibility & Advisory Switches (`advisoryAlertToggles` default OFF)**: orbit/right-column overlap guards, sentence-case status pills, `Adjust photo` / rounded-square club crop, permissions progress bar, default ride names, single post-ride prompt gate, Home/Settings large-text polish, and 34 TalkBack tap actions |
| 3.60.0+10051 | r47 | **App UI Polish (`U1`), Declutter (`U3`) & Easy Finding (`U2`)**: 26-screen responsive/font-scale UI polish, consolidated replay/checklist/compat/journey flows (`declutterMerge` default OFF), Find anything search + Home Next steps + grouped Settings (`findAnything`/`homeNextSteps`/`settingsSearch` default OFF), and always-on sticky list headers, section jump filters & nav long-press |
| 3.59.0+10050 | r46 | **Calm Alerts, Voice, Share Kit, Channels, Ride Together, Seat Approvals & Phone Check**: verified false-SOS peer checks & all-clear texts, hands-free voice & three-way direct/mesh audio, Friends & opt-in Nearby channels, branded Share Kit cards/OG previews/emails, Ride Together follow/meet/pace/fuel cards, ask-then-approve seat & bike swaps, and pre-ride device checks (all new admin switches default OFF until field QA) |
| gateway 3.57.9 | r45 | **Cluster placement**: node agent + heartbeats, admin Cluster page (specs, fit matrix, suggestion, main/backup per feature, rollback, auto), Caddy snippet applier on vm1, job placement, intercom on its own VM. [docs/CLUSTER_PLACEMENT.md](docs/CLUSTER_PLACEMENT.md), [NEXT_AGENT_PROMPT_v3.57.9_cluster.md](docs/NEXT_AGENT_PROMPT_v3.57.9_cluster.md). Gateway only, no app change |
| 3.57.8+10045 | r44 | **Offline sync** (read cache + write queue + idempotency middleware + offline pill / sync sheet) and the **Raspberry Pi servers plan** (`docs/PI_SERVERS_PLAN.md`, `deploy/pi/*`, `release.sh` `PI_WEB_SSH`). [NEXT_AGENT_PROMPT_v3.57.8_offline_pi.md](docs/NEXT_AGENT_PROMPT_v3.57.8_offline_pi.md) |
| 3.57.7+10044 | r43 | **Ride kinds** (together / meet-up / destination / commute / long), pre-ride **checklist** with Required items, automatic **calendar** sync, **daily commute**, trip page redesign, cockpit "Who's on the way". Design canvas "CoRoute Ride Types" |
| 3.57.6+10043 | r42 | Journey screens and Replay follow the app theme |
| 3.57.5+10042 | r41 | Journey (ride summary / story / crew / stops) redesign, Replay with live speed leaderboard |
| 3.57.4+10041 | r40 | Safety audit: SOS receipts, insistent SOS notification, sensor stall watch, staged incident rule, tracking watchdog, owner-away cover; keep-ride-alive patch (not applied) |
| 3.57.3+10040 | r39 | Field fixes from the 21 Nov Srisailam ride: Caddy health on `/api/health/live`, SODA lanes, push dedup across nodes, push tokens removed on logout, group-stop rule, daily issue collection script |

## 5. How to work here

- **Where the code is:**
  - **Device repo:** `C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\coroute_app` (Cowork mounts it at `$HOME/mnt/wise-chandrasekhar/coroute_app`).
  - **Cloud working copy:** `/home/claude/app`, when an agent works in the cloud.
- **Syncing a round to the device:**
  1. Zip the files changed since a marker and send it with SendUserFile.
  2. Commit it with `device_commit_files` to `_incoming/rNN_sync.zip`.
  3. On the device, extract it with python `zipfile` and compare md5 digests.
  4. Before overwriting, check device mtimes / `git status` so the release agent's edits are not lost.
- **Gateway tests:** `cd gateway && npm ci && npm test` (node:test on MemorySoda; about 1,850 tests, ~6 min).
  - Quiet-hours and date-dependent tests pin their clocks (fixed 4 Dec 2026).
- **App analysis:** `dart analyze lib test` must print "No issues found!".
  - In the cloud: Dart 3.14.1 from conda-forge in `/opt/dartpkg`.
  - Packages, Flutter SDK included, in `/opt/deps`; the project config is `.dart_tool/package_config.json`.
- **Pure Dart tests:** run with the flutter_test shim (`tool/pure_dart_test/shim.dart`; script `stubrun.sh` in the agent scratchpad). Widget tests need `flutter test` on the release machine.
- **Conventions:**
  - Comments start with the version (`// v3.57.8 ...`) and say why.
  - User-facing text is plain words, no jargon. Keys are stable for widget tests.
  - New push types go into `push_catalogue.js` and `TripPush.types` / the native allow lists.
  - New env variables go into `deploy/.env.example`.
  - New routes go into `route_split.md`.
- **Design first for UI work:** the owner approves a design canvas (`.dc.html` artboards plus `canvas.json`) before implementation. Canvases and website previews live in the repo (`docs/design/<name>/`, `docs/website_preview_v362/`) and are edited there, not as claude.ai artifacts (owner, 3 Dec 2026).
  - Older canvases "CoRoute Ride Journey" and "CoRoute Ride Types" are no longer found on claude.ai (3 Dec 2026); the repo copy is `docs/design/CoRoute Ride Journey.html`.

## 6. Open items (owner)

- **Next build (approved 30 Nov 2026): Calm Alerts** (false-SOS handling: Checking / Emergency / All clear, peer check, veto, late SOS, guarded close, all-clear text). Prompt: [docs/NEXT_AGENT_PROMPT_calm_alerts.md](docs/NEXT_AGENT_PROMPT_calm_alerts.md); design: `docs/design/calm_alerts/`; reasons: [docs/SOS_FALSE_ALERT_REVIEW.md](docs/SOS_FALSE_ALERT_REVIEW.md).

- **Permanent server fix:**
  - A: a direct DB pool instead of ORDS;
  - B: in-memory live state with batched writes;
  - C: automatic failover to vm3 plus a second app endpoint;
  - later: an Ampere vm5.
  Not chosen yet. Suggestion: prove A/B on pi8 first.
- **Raspberry Pi phases 0-5:** [docs/PI_SERVERS_PLAN.md](docs/PI_SERVERS_PLAN.md) (hardware, WireGuard, 7-day soak).
- **Release-agent backlog:**
  - deploy 3.57.3 → 3.57.8 (gateway 3.57.9);
  - turn on cluster placement (`docs/CLUSTER_PLACEMENT.md` §3);
  - `flutter test` and the build;
  - the Kotlin patches (insistent SOS, keep-ride-alive on a branch; add the `coroute/calendar` lines if MainActivity is replaced);
  - privacy-policy lines for the calendar and the offline cache;
  - device QA lists in each NEXT_AGENT_PROMPT.
- **Not built yet:**
  - "text someone when I arrive" for the commute;
  - Nudge in the live "Who's on the way";
  - overlay of queued edits on cached screens other than chat / trip / expenses (they show a "waiting to sync" note instead).
