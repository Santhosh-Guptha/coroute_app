# Field issues from the 2026-11-21 rides: what the data shows and what is missing

Rides that day (from the agent's archive `audit_logs/2026-11-21`): Srisailam (5 riders, 03:25-09:15 IST), Mindspace
(3 riders, 18:18-01:28), a 2-rider QA ride. The archive had gateway + Caddy journals and convoys / trip_plans /
trip_plan_members exports. It did NOT have: alerts, trip_events (group timeline), track_chunks (GPS fixes with speed
and accuracy), diag_logs content, device profiles, push send records (not stored before this change), safety_audit,
session events. The new daily collector (docs/DAILY_ISSUE_COLLECTION.md) gathers all of these.

## Cross-cutting findings from the logs (high priority)

1. **Database rate limiting (ORDS/SODA HTTP 429) all through the Srisailam ride.** Failed calls on auth_sessions
   (ride-lock marks x54, last-seen), convoys queries, room_snapshots, push_tokens (a push send failed), sos_sms ticks
   (x8), the SOS "safe now" SMS (x2), timeline saves (x121), leases. Safety-relevant: SOS SMS ticks and a safe-now
   text failed. Needs: fewer database calls per ride (batch/coalesce ride-lock marks and timeline writes, cache
   auth_sessions checks), 429 backoff with jitter in the SODA client, and a check of the Autonomous DB / ORDS limits.
2. **The site went "unreachable" during the ride because of the health check.** Caddy's active health check calls
   `/api/health`, which answers 503 (DEGRADED) when the database is slow; Caddy then marks the gateway down and
   answers `no upstreams available` (99 times on vm1: 03:25-03:54, 06:13-06:58, 09:11-09:14 IST). Riders on 4G see
   "not working" at exactly those times. Fix: health-check `/api/health/live` (process alive, no database) and keep
   `/api/health` for monitoring; raise the probe timeout.
3. **Server SMS gateway not configured** (no Twilio / WhatsApp / webhook): emergency outbox entries were only QUEUED.
   Phones send their own SMS, but there is no server fallback.
4. **One "refresh token reuse detected: session revoked"**: a sudden sign-out of one rider (two app instances or a
   retried refresh racing).

## Owner-reported issues

| # | Issue | What yesterday's data shows | Missing to confirm the cause |
|---|---|---|---|
| 1 | Stop alerts when everyone stopped at the same place | Nothing (timeline not exported) | trip_events STOPPED/SEPARATED/OFFLINE + all riders' fixes at that time (daily report D1); app-side "silent rider"/stopped cards are only in ride logs |
| 2 | Alerts continue after the owner resumed; riders still riding should still get them | Nothing | TRIP_PAUSED/RESUMED events vs open alerts (daily report D2) |
| 3 | Speed "unavailable" and fluctuating on the map | Nothing | track_chunks speed/accuracy per fix (D3); the cockpit's speed source and smoothing in RIDE_SUMMARY (app ride log) |
| 4 | Same push repeated | One push send failed on 429; de-dup is in memory per node, so vm1 and vm2 can each send the same event | push_log (new): repeats by eventId / same type within 2 min (D4) |
| 5 | Pushes after ending the ride and after logging out | Server keeps push tokens until the app's DELETE succeeds; a sign-out without network (or a server-side revoke) leaves tokens, so pushes keep arriving | push_log with sessionActive and ride end time (D5) |
| 6 | App not running in the background for some members; Samsung problems | Nothing | GPS gaps per rider (D6), device profiles (battery exemption, power save, background location) by brand, "closed during ride" kill gaps in ride logs |
| 7 | App not working properly on 4G | Matches the Caddy upstream-down windows during the ride (finding 2) | Per-route latency needs Caddy access logs; phone-side RTT/reconnects in ride logs (D7) |
| 8 | Intercom works when stopped, fails while riding | Nothing | voice_log metadata and intercom drop/underrun counts in ride logs (D8) |
| 9 | Split expenses screen needs improvement | n/a | UX redesign (no data needed) |
| 10 | Many fake alerts while riding | 5 emergency dispatch attempts in the gateway log (SMS/WhatsApp providers unconfigured) and 3 safety_prompt diagnostic logs (one with 8,148 lines) were uploaded that day but not read | alerts with source/auto, impact g and rider speed at raise time (D9); crash-detector triggers and phone placement in ride logs; read the 3 uploaded logs in web admin > Diagnostics |

## What changes now

- Gateway: `push_log` (batched, 14 days, pseudonymous userKey), `ride_end` diagnostic log reason (one per user per
  ride), `tool/support/daily_report.js` (read-only, issue detectors D1-D10).
- App (other change): uploads a compact ride log at ride end with a RIDE_SUMMARY line.
- Workstation: `scripts/daily_collect/collect.py` gathers everything daily into `audit_logs/<date>/SUMMARY.md`.
