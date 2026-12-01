# Agent prompt: build and release v3.59.0 (app 3.59.0+10050, gateway 3.59.0) to Play

**Owner request (1 Dec 2026):** "tell the agent to build and release play release". This is the owner's go-ahead to commit on a release branch, deploy the gateway with `release.sh` and build the Play bundle.
**Roles:** Claude wrote this; Antigravity runs it; the owner uploads to Play Console and taps the phones.
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `docs/RELEASE_HANDOFF.md`, `docs/PLAYSTORE_PERMISSIONS.md`, `docs/PLAYSTORE_RELEASE_CHECKLIST_v3.54.md`.

---

## 0. Rules (unchanged, must)
- Never commit or print secrets (`CLUSTER_CREDENTIALS.md`, `.env`, `key.properties`, keystores, FCM JSON, SMTP/SMS/Razorpay keys, `DATA_ENC_KEY`, `BLIND_INDEX_KEY`, `MESH_KEY_SECRET`, `JWT_SECRET`, DB passwords). Never put real IPs, OCIDs, tenancy e-mails or key paths in tracked files.
- Never commit `_incoming/`, `_to_delete/`, `gateway/deploy/inventory.local.env`, any `*.local.env` / `.env`, `support/out/`, `audit_logs/` or the `release/` binaries. (The screenshot goldens in `docs/design/app_shots/` are test files and may be committed.)
- Gateway only through `gateway/deploy/release.sh` (vm4 staging -> vm2 -> Pi web -> vm1). Never hot-copy files. A failed health gate stops the release; do not force it.
- Production data stays read-only.
- Do not turn any new admin switch on. Every feature built since 3.58.1 ships **off** (switches `defaultOn: false`): `calmAlerts`, `peerCheck`, `lateSosPrompt`, `guardedClose`, `allClearText`, `voiceCommands`, `wakePhrase`, `spokenReports`, `personalAssistant`, `voiceNotes`, `shareKit`, `dynamicOgImages`, `tripCardCustom`, `brandedEmails`, `threeWayVoice`, `directVoice`, `voiceDataMeter`, `friendsChannel`, `nearbyChannel`, `rideTogether`, `followLead`, `meetPoint`, `groupPace`, `roadAhead`, `groupFuelStop`, `seatChangeApproval`. The owner turns them on from the admin console after device QA.

## 1. What ships (all reviewed and approved on `AGENT_BOARD.md`)
Calm Alerts 3.58.2 (+ follow-ups), Voice Commands build 1, voice-note `sentAt` fix, Share Kit (+F3/F4 + Claude OG fixes), three-way voice (+F1/F2), Friends + Nearby channels (+F5), Ride Together (+ Claude meeting-point fix), seat and bike changes, F6 late SOS buttons, design screenshot test (S1).

## 2. Steps
1. **Branch and versions:** `git switch -c release/v3.59.0`. Bump `pubspec.yaml` to `3.59.0+10050` and `gateway/package.json` to `3.59.0` (and anything that mirrors the version: `lib/core/config` version constant, `gateway` health version, `CLAUDE.md` version table row r46 with a one-line summary, release notes `docs/handbook/users/release_notes_v3.59_users.md` in plain words, no prices).
2. **Checks, all green before building:**
   - `flutter analyze --no-pub lib test` (0 issues), `flutter test -j 4 --no-pub` (all pass, incl. the 101 goldens).
   - `dart run tool/play_policy_scan.dart` (0 hits).
   - `cd gateway && npm ci && npm test` (only the known date test `business_summary_356` may fail; anything else stops the release).
   - `node deploy/gen_caddy_routes.js --check` (current).
   - `cd android && ./gradlew :app:compileDebugKotlin`.
3. **Commit** on the branch (conventional message `feat(release): v3.59.0+10050 ...`), excluding everything in section 0. Show `git --no-optional-locks status` in the Log to prove nothing private is staged. No push to a public remote unless the owner's usual flow does it.
4. **Gateway deploy:** `gateway/deploy/release.sh --dry-run` first, then `gateway/deploy/release.sh` (vm4 -> vm2 -> Pi web -> vm1; add `--with-dr` if that is the usual DR step). After it: `/healthz` shows `3.59.0` on every node; `/og/ride/<test-code>.png` returns an image (the dynamic previews switch is off, so it returns the static image: expected); old app 3.58.1 still connects and rides (all new switches off).
   - Server note: the OG renderer now needs `gateway/assets/brand/` and the four static `Manrope-*.ttf` files; confirm they are in the bundle (`release.sh` packs `gateway/`).
5. **Build the app** with the existing production signing (key.properties / environment; never print them):
   - `flutter build appbundle --release` and split APKs as in the last release (`arm64`, `arm32`, `universal`, `x86_64`), with `mapping.txt`.
   - Put them in `release/v3.59.0/` with `SHA256SUMS.txt`, same layout as `release/v3.58.1/`. Do not commit the binaries.
   - Publish the signed arm64/arm32 APKs through the existing `/download` and `/download/32bit` setup, keeping the old APKs (RELEASE_HANDOFF step 7).
6. **Play Console (owner does the upload; you prepare):**
   - Upload target: **Internal testing first**, then the owner promotes to **Production with a staged rollout (20 %)** after the smoke test below. Write the exact steps in the Log.
   - Data safety / permissions to update before upload (check `docs/PLAYSTORE_PERMISSIONS.md`, add what is missing):
     - `NEARBY_WIFI_DEVICES` (`neverForLocation`) and Nearby Connections for phone-to-phone voice: no location collected.
     - Microphone use for voice commands (on-device recognition) and voice notes (sent to the ride group, not stored).
     - Approximate location for the Nearby riders channel (matched on the server, never shared with other riders).
     - Release notes text (short, plain, no prices) from step 1.
7. **Smoke test after install (owner, 2 phones minimum, ~15 min):** sign in, create a ride, second phone joins with the code, both on the map, group talk works, SOS hold-to-send and cancel, crash countdown appears and cancels, ride ends. All with new switches **off** (behaviour must equal 3.58.1). If anything fails: stop the rollout and roll the gateway back with `release.sh --rollback vm1` (then vm2/vm4).

## 3. Hand back
`AGENT_BOARD.md`: Log entry with the commit hash, release.sh summary (each node healthy, version), checks output, artefact list with SHA256, Play Console steps for the owner, Data safety changes made, and anything skipped and why. Set item R1 to `built, review pending` and `STATUS: READY_FOR_REVIEW`.

## 4. Don'ts
- Don't enable any switch, don't edit production data, don't print or commit secrets, don't skip a failing health gate, don't upload `app-debug.apk`.
- Don't weaken SOS, crash detection, emergency texts, Medical ID, ride lock or the lock-screen cockpit.
