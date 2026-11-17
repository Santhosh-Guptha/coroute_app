# CoRoute: per-user diagnostics from the database and logs, then fix the issues found

Paste everything inside the block into the release agent.

```
You are the support and reliability agent for CoRoute (motorcycle group / solo riding SAFETY app: Flutter Android
app + Node.js gateway on two VMs (vm1 live, vm2 web) + Oracle Autonomous Database over SODA). Repo
C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\coroute_app, branch release/v3.55.0, build 3.55.0+10035 live.
Goal: for EVERY user, collect what the database and the logs say, find each user's problems (logged out, SOS slow,
no push, crash, old build, stuck ride, payment, sign-up mail), group them by root cause, fix the causes in code with
tests, and report to the owner. Work in the phases below and report after each phase.

=== 0. RULES (privacy and safety come first) ===
- READ-ONLY on production data. Never update, delete or insert a production document, never revoke a session, never
  send a mail / push / SMS to a rider, except: POST /api/admin/diag-logs/request (asks a rider's app for its log) for
  users with a problem, at most once per user per day. Any data repair needs the owner's written OK first.
- Never print or commit secrets (ORACLE_* credentials, .env, keys, tokens, JWT_SECRET, DATA_ENC_KEY, BLIND_INDEX_KEY,
  CLUSTER_CREDENTIALS.md). Read credentials only inside the VM shell from the existing environment; never echo them.
- Personal data: identify riders by userId and username only. Never put e-mail addresses, phone numbers, emergency
  contacts, medical details (blood group, allergies, notes), exact coordinates (round to 2 decimals = ~1 km) or raw
  refresh tokens in chat, reports, commits, tests or issue text. Encrypted fields stay encrypted.
- Raw per-user dossiers stay in support/out/ (add `support/out/` to .gitignore FIRST; never commit it) and are deleted
  after 30 days. The owner report contains only redacted summaries.
- Fix code, not data. Fix code, not tests (list any test you change and why). Never weaken SOS, crash alarm,
  emergency texts, Medical ID, ride lock, lock-screen cockpit, admin 2-step or privacy zones.

=== 1. BUILD A READ-ONLY DOSSIER TOOL (commit it; it holds no data) ===
Write gateway/tool/support/user_dossier.js (+ gateway/test/user_dossier_364.test.js on MemorySoda):
- Runs ON a VM with the gateway's own config (require('../../src/config') and the existing SODA client), so no
  credential is ever typed or printed. A guard refuses every write method (insert / replace / upsert / remove /
  compareAndReplace): the tool wraps the SODA client in a read-only proxy and the test proves a write throws.
- Usage: node tool/support/user_dossier.js --all | --user <userId|username> | --since 14d  --out support/out/<date>/
- For each user it writes <userId>.json (raw, local only) and one line in summary.csv (redacted), from:
    users            role, status, createdAt, emailVerified, appBuild, appBuildAt, lastActiveAt, device fields, flags
                     (NOT email, phone, emergency contact, medical fields)
    auth_sessions    per session: kind (app/web/admin), createdAt, lastSeenAt, revokedAt, revokeReason
                     (SIGNED_OUT, SIGNED_OUT_REMOTE, REFRESH_REUSE, IDLE, EXPIRED, ...), refreshCounter, prevLateUses,
                     sibAt, mfa, build at sign-in. NEVER the hashes.
    active_trips     current entry: groupId, role, status, since when
    convoys / convoy_riders / room_snapshots / trip_events   rides created or joined, status, ended, presence
    alerts           SOS / crash alerts raised by the user and received in their rides: createdAt, delivered /
                     acknowledged times, resolvedAt, status (RESOLVED / FALSE_ALARM / ACTIVE), auto, lanes used
    trips            saved trips: count, last end time, sync errors if recorded
    push_tokens      count, platform, appVersion, updatedAt (never the token itself)
    mail_log         verification / receipt mails: sent, bounced, failed (no address)
    device_diagnostics and diag logs (GET /api/admin/diag-logs?userId=..., /lines?level=error)   app log errors
                     by category: crash, session (refresh, SESSION_INVALID, "Secure storage read note"), location,
                     permissions, battery / background kill, mesh, voice, siren, fuel
    safety_audit + /api/admin/audit   actions on or by the user (role, status, ride lock, password, deletes)
    memberships / payment_events      plan, valid until, failed payments (amounts only)
    feedback / engagement_feedback / tester_reports (tester reports match by the optional contact or username)
    guest_riders     (browser guests are not accounts; summarise per ride only)
- Plus the server logs: on vm1 and vm2 `journalctl -u coroute-gateway --since "<since>" -o short-iso` filtered by
  the userId (and by groupId for their rides): 4xx/5xx with codes, SESSION_INVALID, REFRESH_REUSE warnings, SOS
  dispatch lines, push failures. And /var/log/caddy/access.log status counts for the API paths (no IPs in reports).
- Also save GET /api/admin/app-builds (builds in use, lockout numbers) and /metrics snapshots once per run.

=== 2. DETECT ISSUES PER USER (rules in the tool, each with a severity; SAFETY first) ===
For every user, the tool adds issue codes to summary.csv. At least:
 SAFETY
  S1 SOS raised and not delivered to the group within 2 s (or no delivery record), or still ACTIVE after 60 min
  S2 user rides with others but has NO push token (closed-app SOS alarm cannot reach them)
  S3 crash / rider-down alarm with no resolution, or emergency texts failed
  S4 rides on a build below the current minimum, or below 10035 (missing round 26-28 safety fixes)
  S5 location not updating during a ride for > 2 min while the app was alive (background kill / battery restriction)
 SIGN-IN
  A1 a session revoked with REFRESH_REUSE (should be rare after v3.64; list each with build and time)
  A2 signed out (any reason except the user's own SIGNED_OUT) within 24 h of sign-up or during a ride
  A3 admin asked for the 2-step code more than once within 10 min
  A4 sign-up verification mail failed / bounced, or account never verified after 48 h
 RIDES
  R1 active_trips says STARTED / PAUSED for > 24 h (stuck ride)
  R2 join request waited > 10 min without an answer, or join refused with CONVOY_FULL / ACTIVE_TRIP_CONFLICT
  R3 trip not saved after a ride ended (no trips row within 1 h)
 APP
  P1 app log contains crash / ANR / uncaught errors (group by first stack line)
  P2 permissions denied (location always, notifications, microphone, nearby devices)
  P3 repeated server 5xx for this user
  P4 payment failed or plan state inconsistent
  P5 tester report with a Problem (map the check id to the issue codes)
Each issue keeps: userId, username, build, device model, first seen, last seen, count, evidence (log line ids,
document keys, journal timestamps), never personal data.

=== 3. RUN IT ===
- Copy the tool to vm2 (web node; reads only) with the normal deploy path or scp; run
  node tool/support/user_dossier.js --all --since 30d --out support/out/<date>/ ; then fetch summary.csv,
  issues.json and the per-user JSON to support/out/ locally (scp; never into git).
- For users with P1 / S5 / A1 / A2 and no app log in 7 days: POST /api/admin/diag-logs/request once (web admin
  > Riders > the rider > Request app log does the same); re-run the tool for them after 24 h.
- Report phase 3: number of users, active users (7 / 30 days), builds in use, and the issue table:
  | Code | Users affected | Example userIds (max 5) | Builds | Devices | First / last seen |

=== 4. ROOT CAUSES AND FIXES ===
For each issue code with at least one user, SAFETY codes first, then by users affected:
 1. Read the evidence (logs, documents, journal) of 2-3 affected users and write the root cause in one paragraph.
 2. Reproduce it with a failing test (gateway: node:test on MemorySoda, the way gateway/test/realworld_sweep_364.test.js
    does it; app: a pure Dart or widget test). No test = no fix.
 3. Fix the code. Run: cd gateway && npm test; flutter analyze; flutter test; dart tool/play_policy_scan.dart (0 hits);
    node deploy/gen_caddy_routes.js --check.
 4. Commit one fix per root cause: fix(<area>): <what riders saw> (<issue code>).
 5. Not a code bug (phone setting, battery saver, old build, user error)? Do not change code: write the rider-facing
    help text (plain words) for the owner to send, and add it to docs/handbook/users/troubleshooting.md if new.
Known areas to check first (from the owner's reports): new riders logged out after their first trip (A1 / A2);
admins asked twice for sign-in (A3); Samsung phones killing the app in the background (S5); SOS speed on 4G (S1).

=== 5. RELEASE THE FIXES ===
- Gateway-only fixes: deploy/release.sh vm2 then vm1, health checks as before, re-run the dossier tool for the
  affected users and confirm the issue code is gone for new events.
- App fixes: prepare 3.55.1+10036 (pubspec bump in its own commit) but upload to Play ONLY after the owner says yes;
  web admin > App update: set Latest build = 10036 (banner) after it is live; raise Minimum only for a SAFETY fix and
  only after the owner agrees.
- Never change production data to "fix" a user. If a user's record needs repair (for example a stuck active_trips
  entry), list the exact document key and the proposed change and wait for the owner.

=== 6. REPORT TO THE OWNER (redacted) ===
1. Users scanned, active users, builds in use, devices with the most problems.
2. The issue table (phase 3) before and after the fixes.
3. Each root cause: one paragraph, the fix commit, the test that proves it, deployed or waiting for Play.
4. Riders who need to act (update the app, battery setting, permission): userId / username + the plain-words message
   to send. The owner sends it; you never message riders.
5. Proposed data repairs (document keys and the change) waiting for the owner's OK.
6. Confirm: support/out/ is not in git, no personal data in the report, the tool refused writes in its test.
```
