# Daily issue collection

Goal: every morning, one folder per day with everything needed to explain field issues (alerts, speed, pushes,
background tracking, network, intercom), without personal data.

## Pieces

| Piece | Where | What |
|---|---|---|
| Push log | gateway `src/push_log.js` | One row per push attempt (type, category, eventId, result, tokens, sessionActive, groupId/tripId, pseudonymous userKey). Batched writes every 5 s, 14-day retention, `PUSH_LOG=0` turns it off. Never ids, names, tokens, titles or bodies. |
| Ride logs | gateway `src/diag_logs.js` reason `ride_end`; app (3.57.3+) | The app sends a compact log after each ride with a `ride_summary` line (fixes, speed source and nulls, reconnects, perf p50/p95, kill gaps, intercom stats, crash triggers, alerts raised/cleared). One per rider per ride, max 6 a day, max 1 MB, 30-day retention like other diagnostic logs. |
| Database report | gateway `tool/support/daily_report.js` | Read-only. Rides of the day, riders as R1..Rn (first name + userKey), timeline, alerts, group-stop/resume analysis, track quality, push stats, ride logs digest, devices by brand, session revocations, safety audit codes, issue detectors D1-D10. Writes `report.json` + `REPORT.md`. |
| Collector | `scripts/daily_collect/collect.py` (workstation, python3 stdlib) | Journals of coroute-gateway and caddy from vm1/vm2/vm3, runs the database report on vm2, masks phones/e-mails/IPs, analyses SODA errors, Caddy upstream flaps, 5xx, latency (if access logs), restarts, uncaught errors; writes `audit_logs/<date>/SUMMARY.md`. |

## Running

    python3 scripts/daily_collect/collect.py               # yesterday (IST)
    python3 scripts/daily_collect/collect.py --date 2026-11-21
    python3 scripts/daily_collect/collect.py --days 7      # backfill a week (push_log/ride logs exist only after deploy)
    python3 scripts/daily_collect/collect.py --no-report   # logs only

Database report alone (on vm2, as the service user, with the service env; prints nothing secret):

    sudo -n bash -c 'set -a; . /etc/coroute/gateway.env; . /run/coroute/secrets.env; set +a; cd /opt/coroute/gateway && \
      runuser -u coroute -- node tool/support/daily_report.js --date 2026-11-21 --out /tmp/coroute-daily/2026-11-21'

Output folder `audit_logs/<date>/`: `SUMMARY.md` (ranked issues), `analysis.json`, `report/REPORT.md`,
`report/report.json`, `vmN_gateway.log`, `vmN_caddy.log` (masked).

## Issue detectors (report.json `detectors`)

D1 stop alerts while the group stopped together · D2 alerts while paused / after resume · D3 speed unavailable or
jumping · D4 repeated pushes · D5 pushes after ride end / without a live session · D6 background GPS gaps (+ brands)
· D7 network/reconnects · D8 intercom drops · D9 false alerts while riding · D10 split expenses (UX, no data).
Each says "evidence found", "not seen" or "not enough data" with what is missing.

## Privacy

- No e-mail, phone, medical data, tokens, full names or raw user ids in any output; first names and R1..Rn only.
- Coordinates rounded to ~1 km. Copied log lines have phones, e-mails and client IPs masked.
- Outputs stay on the owner's workstation (`audit_logs/` and `support/out/` are not committed).
- Diagnostic logs from a specific rider are requested only through web admin > Diagnostics > Request, and only
  with the owner's OK.

## Prerequisites

- Gateway 3.57.3+ deployed (contains `push_log`, `ride_end`, `tool/support/daily_report.js`).
- App 3.57.3+ for ride logs.
- Optional: Caddy JSON access log (for per-route latency): add a `log { output file /var/log/caddy/access.log }`
  block and let the collector read it, or keep using the error/health lines only.
