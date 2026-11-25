# Daily issue collection: prompt for the release agent

Paste everything inside the block below into the agent (once; it then runs the routine every day).

```markdown
Set up and run the CoRoute daily issue collection (docs/DAILY_ISSUE_COLLECTION.md). Rules: VM names only; never print
or copy secrets, env files, IPs, e-mails, phone numbers or tokens; production is read-only (the collector only reads;
it writes a temporary folder under /tmp on vm2 and removes it); audit_logs/ and support/out/ are never committed.

One-time setup
1. Make sure gateway 3.57.3+ is deployed on vm1/vm2/vm3 (it contains src/push_log.js, the diag reason ride_end and
   tool/support/daily_report.js). PUSH_LOG stays on (default). Verify after deploy:
   - `ssh vm2 'ls /opt/coroute/gateway/tool/support/daily_report.js'`
   - after the first pushes: the push_log collection gets rows (count only, via the report).
2. Test: `python3 scripts/daily_collect/collect.py --date <yesterday>`; open audit_logs/<date>/SUMMARY.md.
   If the database report fails, fix the invocation (service env files /etc/coroute/gateway.env and
   /run/coroute/secrets.env, user coroute) without printing their contents.
3. Recommended (owner OK first): change the Caddy active health check from /api/health to /api/health/live
   (see docs/field_issues_2026-11-21.md finding 2) and enable a Caddy JSON access log for latency.

Every day at 09:00 IST
1. `python3 scripts/daily_collect/collect.py` (yesterday). If a day was missed: `--days N`.
2. Read SUMMARY.md and report/REPORT.md. Send the owner a short message:
   - rides of the day (name, riders, times),
   - the ranked top issues (max 8), each with one line of evidence,
   - for each owner-reported issue (D1-D10): evidence found / not seen / not enough data,
   - anything safety-related first (SOS/crash alerts, failed SOS SMS, site unreachable during a ride).
3. If a detector says "not enough data" because a rider's ride log is missing, list which pseudonymous riders
   (R1.., first name) and ask the owner whether to request their diagnostic log. Only with the owner's OK, use web
   admin > Diagnostics > Request for that rider. Never contact riders yourself.
4. Keep the folders; do not commit them. Delete folders older than 60 days.
```
