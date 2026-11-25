# Server reliability fixes (v3.57.3) - from the 2026-11-21 field report

| Root cause (logs of 2026-11-21) | Fix |
|---|---|
| ORDS answered HTTP 429 in storms (auth_sessions, convoys, room_snapshots, trip_events, chats, push_tokens, sos_sms, leases); a 429 was treated like a 5xx and only reads were retried twice at <=1 s | `src/oracle/soda.js`: 429 = refused before running, retried for EVERY method with exponential backoff + jitter, honouring Retry-After (ORACLE_RATE_RETRIES, default 3; safety collections 4) |
| Every node sent as many calls as it could; sessions + leases bypassed the budget | Priority lanes: SAFETY (alerts, sos_sms, sms_settings, safety_audit, emergency_outbox) never wait; HIGH (auth_sessions, leases, users) served first; BACKGROUND (timeline, snapshots, intel, logs) at most half of the budget, served last. Adaptive budget (AIMD): a 429 halves the node's budget for 5 s, +1 slot per 2 s after |
| Bursts of identical reads (26 identical convoys queries in one second) | Identical reads in flight share one database call (each caller gets its own copy) |
| One 429 per failed log line flooded the journal | 429 counters by collection; one summary line per minute (`[soda] database rate limit (429) in the last minute: ...`); `/metrics` coroute_db_rate_limited_total{collection}, coroute_db_budget_limit; `/api/health` dbBudget {limit, maxInFlight, rateLimited} |
| Ride-lock mark: after a failed write, EVERY next position retried it (3 calls per position per rider) | `src/ride_lock.js`: retry after ~20 s |
| Timeline events: find + replace per update, several updates of one event at once | `src/oracle/repo.js upsertEvent`: per-event serialised + coalesced writes, key remembered (one replace per update) |
| Job leases renewed every 20 s (TTL 60 s) x ~20 jobs x 2 nodes | Defaults JOB_LEASE_TTL_MS=120000, JOB_LEASE_HEARTBEAT_MS=20000 (renewal every 40 s; failover of a dead holder <= 2 min) |
| SOS text job: 2 queries every 15 s | Purge query at most every 10 min; due-retry query every tick, on the SAFETY lane |
| Caddy active health check used /api/health (503 when the database is slow) -> both upstreams marked down -> "no upstreams available" x99 | `deploy/caddy/Caddyfile.vm1`: health_uri /api/health/live (process serving; 503 only draining / standby / overloaded), health_timeout 5s, health_fails 3, max_fails 3 |
| Push de-dup was memory per node: vm1 and vm2 could both send one notice | `push_dedup` collection (unique key = hash(userId, eventId), 10 min window, purged hourly by lease `push-dedup-purge`); fails open |
| Pushes after sign-out: tokens stayed until the app's DELETE succeeded | Tokens store the sessionId; a revoked session drops its tokens (sign-out, sign-out everywhere, admin, hold; not REPLACED). Pre-3.57.3 tokens go when no session is left. Send time: no push (and tokens dropped) for an account with no signed-in session |
| Ride pushes after the ride ended (late digests/timers) | RIDE_SCOPED kinds (join request, regroup, lead/role change, route change, pause/resume, ride weather) are skipped once the ride is ENDED; RIDE_ENDED and SOS closes still go |
| Server SMS providers not configured: 3 warnings per emergency text | One info line per process ("phone's own SMS is the primary path"); `/api/health` serverSms: phone_only / provider |

Deploy: gateway release as usual; then on vm1 `caddy validate --config /etc/caddy/Caddyfile && systemctl reload caddy` after copying
deploy/caddy/Caddyfile.vm1 (VM2_PRIVATE_IP substituted by setup_node.sh). Watch `/metrics` coroute_db_rate_limited_total and the
`[soda] ... last minute` lines during the next group ride.
