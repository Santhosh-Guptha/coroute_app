# CoRoute v3.57.8 (+10045): offline sync, and the Raspberry Pi servers plan

The owner asked for two things:
- "If internet is not available the data is not reflecting. Use in-app memory on the phone so it saves, and update when internet comes again. Implement it fully, covering all scenarios."
- "A plan for my two Pis (4 GB, 8 GB) as servers, exposed through a lightweight cloud VM proxy, so the servers are free."

Rules are unchanged:
- see [CLAUDE.md](../CLAUDE.md) §1;
- releases only via `release.sh`;
- SOS and the live ride are untouched. They already have their own offline paths: socket outbox, track queue, pending SOS, native emergency texts.

## 1. Offline sync

### How it works

| Piece | File | What |
|---|---|---|
| Rules (pure) | `lib/domain/net/offline_policy.dart` | Which GETs are saved (`cacheableRead`; admin / auth / medical / emergency / live ride never are); personal fields stripped (`stripSensitive`); which writes may wait (`writeRule` allowlist with label + fold mode); folding (`add`: last wins / merge / append; never folds a write already tried, a failed one or another rider's); `backoff` 5 s → 10 min; `classify` (2xx done; 0/401/408/425/429/5xx/IDEMPOTENCY_IN_PROGRESS retry; other 4xx failed); limits (200 items, 16 KB bodies, 7 days; cache 400 entries, 256 KB, 30 days); status line text |
| Service | `lib/data/services/offline_sync.dart` | Read cache (sqflite `coroute_offline.db`, per rider, cleared on sign-out). Write queue (encrypted secure storage `offline_queue_v1`, per rider, survives restarts). Reachability: a failed call marks offline; pings `/api/health/live` at 15 s growing to 60 s, and on app resume; a good answer marks online → flush in order → `reconnected` stream. Retry / discard per item |
| HTTP | `lib/data/services/api_client.dart` | `get` saves good answers and serves the saved one when offline (status 0, or 502/503/504 without a gateway code). `post/put/patch/delete` → `_write`: an allowlisted write carries an `Idempotency-Key` from its first try. It is queued when offline, when the gateway cannot be reached, or when earlier changes are still waiting (order kept). It returns `{ok, queued, offline, pendingId}`. Everything else behaves exactly as before (`offline == null` in tests) |
| Gateway | `gateway/src/idempotency.js` (mounted on `/api` in app.js; sweep job `idempotency-sweep` hourly) | The first request with a key runs; its answer (non-5xx, personal fields stripped, ≤ 32 KB) is stored in `idempotency_keys` for 72 h (`IDEMPOTENCY_TTL_MS`). A repeat → the stored answer + `Idempotent-Replayed: true`. Another method/path with the same key → 422 `IDEMPOTENCY_KEY_REUSED`. Running → 409 `IDEMPOTENCY_IN_PROGRESS`. Bad key → 422. No token → the route's own auth. Never on auth / admin / SOS paths |
| UI | `lib/presentation/widgets/offline_status.dart` | `OfflineStatusHost` (in the MaterialApp builder): a bottom pill "Offline · showing saved data", "2 changes saved on your phone", "Syncing…", "1 change could not be saved", hidden during a live ride. `SyncStatusSheet` lists waiting / refused items with Send again / Remove. `PendingChangesNote(prefix)` on screens |
| Callers | `auth_service.dart` (queued profile change applied on the phone at once), `chat_service.dart` (a queued message comes back pending and stays in the thread until sent), `trip_plans_service.dart` (no reload over optimistic state; reload on reconnect), `expenses_screen.dart` (toast "Saved on your phone…", pending note, reload on reconnect), `trip_page_screen.dart` (pending note) | |

### Queued writes (allowlist)

- **Profile and settings:** profile (`PATCH /me`), push / notification / privacy settings, feedback, notice acknowledgements.
- **Planned trips:** RSVP, checklist ticks, checklist, reminders, trip edits, running late, host message.
- **Chats:** messages and read marks.
- **Ride expenses:** add, edit, delete, paid back.
- **Places and roads:** place reviews, stops, stop reasons, road reports, hazard cleared.
- **Crews and friends:** poll votes, crew ride answers, friend request answers.

**Never queued:**
- sign-in / sessions / passwords / 2-step;
- payments and membership;
- admin;
- create / join / leave / end a ride; start / join-live a trip;
- SOS;
- deleting the account.

### Scenarios covered

| Scenario | What happens |
|---|---|
| No signal, open a screen | The last saved data shows; the pill says offline |
| Change something offline | Saved encrypted on the phone and shown (optimistic / pending); the pill counts it |
| Same thing changed twice offline | Folded (going → can't go = one request; edit + delete expense = delete; profile fields merged) |
| Signal returns | Ping or the next call succeeds → the queue is sent in order → screens reload |
| Answer lost after the gateway applied it (tunnel, timeout, app killed) | The replay with the same key gets the stored answer; nothing is applied twice |
| Gateway refuses (trip cancelled, not allowed...) | The item is marked "could not be saved" with the gateway's words; Send again (new key) or Remove |
| Gateway overloaded / DB rate limit | 429 / 5xx → back-off retry up to 10 min |
| Signed out with changes waiting | The read cache is wiped; the queue stays encrypted for that rider; it is sent at their next sign-in or expires after 7 days. Another rider never sees or sends it |
| App killed / phone restarted | The queue reloads from secure storage and flushes |
| Queue full (200) | The oldest refused item is dropped first; otherwise the original error shows |

### Tests

- **App** `test/offline_sync_3578_test.dart` (15, pure): allowlist and deny list, cache rules, stripping, folding cases, full queue, outcomes, backoff, persistence, user key.
- **Gateway** `test/offline_sync_3578.test.js` (3):
  - a replay runs once with the same answer, and key reuse is refused;
  - keys are per rider, bad keys are refused, no header behaves as before, 4xx answers are replayed, nothing personal is stored;
  - the sweep works.
- **Results:**
  - `dart analyze lib test`: clean;
  - gateway full suite: everything passes except the date-dependent `business_summary_356`.

### Device QA (airplane mode is the easy test)

1. Open My trips, a trip, Chats, a chat, Expenses, Profile online. Turn on airplane mode, kill the app, reopen it: every screen shows the saved data and the pill says "Offline · showing saved data".
2. **Offline:**
   - RSVP Going, tick 2 checklist items, send 2 chat messages, add an expense, change the emergency contact name;
   - all of them show at once (chat bubbles pending, expense note "Saved on your phone…");
   - the pill shows "5 changes saved on your phone".
3. **Back online:**
   - within a minute the pill says "Syncing…" then disappears;
   - another phone sees the RSVP, the ticks, both messages once each, the expense once, and the new contact name.
4. Airplane mode on **while** sending a message (toggle quickly): after reconnecting there is exactly one copy.
5. Offline, RSVP to a trip the host cancels meanwhile → online: "1 change could not be saved" with the reason; Remove clears it.
6. Sign out with a change waiting → sign in as another rider: nothing of the first rider shows or is sent → sign back in as the first rider: it is sent.
7. **During a live ride:** the pill is hidden; the cockpit's Offline chip, outbox and SOS work exactly as before.

### Privacy note for the policy page

- Data shown offline is kept on the phone, without contact or medical fields, and is deleted at sign-out.
- Changes made offline are stored encrypted on the phone until they are sent.

## 2. Raspberry Pi servers

- **Plan:** [docs/PI_SERVERS_PLAN.md](PI_SERVERS_PLAN.md).
  - pi8 (8 GB): web node first choice behind vm1's Caddy; workers; Valhalla.
  - pi4 (4 GB): outside watchdog / SOS probe, monitoring, backup copy, staging.
  - Live ride and SOS stay in the cloud.
- **Templates:** `gateway/deploy/pi/`:
  - `wg-vm1-hub.conf.example`, `wg-pi.conf.example` (full tunnel, fixed egress IP for the DB access list);
  - `Caddyfile.vm1.web-upstreams.snippet` (pi8 → vm2 → vm1);
  - `setup_pi.sh` (Node 22, WireGuard, watchdog, swap, journald caps, firewall, units);
  - `pi_secrets_pull.sh` (secrets pulled from vm1 into RAM at boot; nothing on the Pi's disk).
- **`release.sh`:** deploys `PI_WEB_SSH` hosts after vm2 and before vm1. A failed Pi rolls back alone and the release continues.
- **Inventory example:** `PI8_SSH`, `PI4_SSH`, `PI_WEB_SSH`, `WG_VM1_ADDR`.
- **Owner steps:** hardware, then phases 0-2 (about 3 evenings), then a 7-day soak before the Pi carries real web traffic.

## 3. Release steps

1. Gateway 3.57.8:
   - `release.sh` (vm4 → vm2 → vm1);
   - the `idempotency_keys` collection is created on first use;
   - check `curl -X PATCH` with an `Idempotency-Key` twice on staging returns `Idempotent-Replayed: true`.
2. App 3.57.8+10045: run `flutter analyze` and `flutter test`, build, then the device QA above (plus the 3.57.7 list if not done yet).
3. Privacy policy: add the calendar line (3.57.7) and the offline note above.
