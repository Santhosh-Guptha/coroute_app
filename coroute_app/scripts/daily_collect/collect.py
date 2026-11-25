#!/usr/bin/env python3
"""CoRoute daily issue collector (docs/DAILY_ISSUE_COLLECTION.md).

Runs on the owner's workstation (Windows Git Bash / WSL / Linux) where the ssh aliases vm1, vm2, vm3 work.
Standard library only.

    python3 scripts/daily_collect/collect.py                 # yesterday (IST)
    python3 scripts/daily_collect/collect.py --date 2026-11-21
    python3 scripts/daily_collect/collect.py --days 3        # the last 3 days, one folder each

For each day it:
  1. fetches journald of coroute-gateway and caddy from vm1/vm2/vm3 for that IST day (read-only),
  2. runs the read-only database report (gateway/tool/support/daily_report.js) on the report host as the service
     user with the service's own environment files (nothing secret is printed or copied back),
  3. masks phone numbers, e-mails and client IP addresses in every copied log line,
  4. analyses the logs (SODA errors by status/collection/hour, Caddy upstream flaps and 5xx, latency if Caddy access
     logs exist, websocket / restart / uncaught error counts) and correlates them with the ride windows,
  5. writes audit_logs/<date>/SUMMARY.md, analysis.json, report/REPORT.md, report/report.json and the masked logs.

Safe to re-run (overwrites that day's folder). The only thing written on a server is a temporary folder under /tmp
on the report host, removed at the end.
"""
import argparse
import datetime as dt
import io
import json
import os
import re
import shlex
import subprocess
import sys
import tarfile
from collections import Counter, defaultdict

IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
HOSTS = ["vm1", "vm2", "vm3"]
UNITS = {"gateway": "coroute-gateway", "caddy": "caddy"}

RE_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
RE_PHONE = re.compile(r"(?<![\w/.-])\+?\d[\d -]{8,13}\d(?![\w/.-])")
RE_IPV4 = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
RE_SODA = re.compile(r"SODA (GET|POST|PUT|PATCH|DELETE) /([A-Za-z_]+)[^ ]* -> (\d{3})")
RE_TAG = re.compile(r"\[([a-z][a-z0-9_-]{1,30})\]")
RE_TS_ISO = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})")


def mask(line):
    line = RE_EMAIL.sub("<email>", line)
    line = RE_IPV4.sub(lambda m: m.group(0) if m.group(0).startswith(("127.", "0.0.")) else "<ip>", line)
    line = RE_PHONE.sub("<num>", line)
    return line


def ssh(host, command, timeout=300, binary=False):
    """Runs a command over ssh (BatchMode: never prompts). Returns (code, stdout)."""
    try:
        p = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", host, command],
                           capture_output=True, timeout=timeout)
    except (subprocess.TimeoutExpired, FileNotFoundError) as e:
        return 1, (b"" if binary else f"ssh failed: {e}")
    out = p.stdout if binary else p.stdout.decode("utf-8", "replace")
    if p.returncode != 0 and not binary:
        out += "\n" + p.stderr.decode("utf-8", "replace")[-500:]
    return p.returncode, out


def day_bounds(day):
    start = dt.datetime.combine(day, dt.time(0, 0), IST)
    end = start + dt.timedelta(days=1)
    to_utc = lambda t: t.astimezone(dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
    return start, end, to_utc(start), to_utc(end)


def fetch_journal(host, unit, since, until):
    cmd = (f"(sudo -n journalctl -u {unit} --since {shlex.quote(since)} --until {shlex.quote(until)} --no-pager -o short-iso "
           f"|| journalctl -u {unit} --since {shlex.quote(since)} --until {shlex.quote(until)} --no-pager -o short-iso) 2>/dev/null")
    code, out = ssh(host, cmd, timeout=600)
    return out if code == 0 or out.strip() else ""


def run_db_report(host, date, gateway_dir, env_files):
    """Runs daily_report.js on the report host as the service user; returns the tar.gz bytes (or None, message)."""
    tmp = f"/tmp/coroute-daily/{date}"
    sources = "; ".join(f". {shlex.quote(f)}" for f in env_files)
    inner = (f"set -a; {sources}; set +a; mkdir -p {tmp} && chown -R coroute {os.path.dirname(tmp)} && cd {shlex.quote(gateway_dir)} && "
             f"runuser -u coroute -- node tool/support/daily_report.js --date {date} --out {tmp} >/dev/null 2>{tmp}.err; "
             f"rc=$?; tar -C /tmp/coroute-daily -czf - {date} 2>/dev/null; rm -rf {tmp} {tmp}.err; exit $rc")
    code, out = ssh(host, f"sudo -n bash -c {shlex.quote(inner)}", timeout=900, binary=True)
    if not out:
        return None, f"report failed on {host} (exit {code}); check that gateway >= 3.57.3 is deployed (tool/support/daily_report.js)"
    return out, ("" if code == 0 else f"report exit code {code}")


# ------------------------------------------------------------------ analysis
def line_hour(line):
    m = RE_TS_ISO.match(line)
    return m.group(1)[11:13] if m else "??"


def analyse_gateway(text):
    soda = Counter(); soda_by_coll = Counter(); soda_by_hour = Counter(); tags = Counter()
    restarts = 0; uncaught = 0; ws = 0; reuse = 0; timeline_fail = 0
    for line in text.splitlines():
        for m in RE_SODA.finditer(line):
            soda[m.group(3)] += 1
            soda_by_coll[f"{m.group(3)} {m.group(2)}"] += 1
            soda_by_hour[f"{line_hour(line)}h {m.group(3)}"] += 1
        t = RE_TAG.search(line)
        if t:
            tags[t.group(1)] += 1
        low = line.lower()
        if "started coroute" in low or "main process exited" in low or "stopping coroute" in low:
            restarts += 1
        if "uncaught" in low or "unhandled" in low:
            uncaught += 1
        if "[ws]" in line:
            ws += 1
        if "refresh token reuse" in low:
            reuse += 1
        if "[timeline] save failed" in line:
            timeline_fail += 1
    return {"sodaByStatus": dict(soda), "sodaTop": soda_by_coll.most_common(15), "sodaByHour": dict(sorted(soda_by_hour.items())),
            "tags": tags.most_common(20), "restartLines": restarts, "uncaught": uncaught, "wsErrors": ws, "refreshReuse": reuse,
            "timelineSaveFailed": timeline_fail}


def windows(times, gap_s=120):
    """Groups unix times into [start, end, count] windows."""
    out = []
    for t in sorted(times):
        if out and t - out[-1][1] <= gap_s:
            out[-1][1] = t; out[-1][2] += 1
        else:
            out.append([t, t, 1])
    return out


def route_group(uri):
    u = (uri or "").split("?")[0]
    if u.startswith("/ws"):
        return "/ws"
    if u.startswith("/tiles/"):
        return "/tiles"
    parts = [p for p in u.split("/") if p]
    if parts[:1] == ["api"] and len(parts) > 1:
        return f"/api/{parts[1]}"
    return "/" + (parts[0] if parts else "")


def pctl(vals, p):
    if not vals:
        return None
    s = sorted(vals)
    return round(s[min(len(s) - 1, int(p / 100 * len(s)))] * 1000)


def analyse_caddy(text):
    msgs = Counter(); flaps = []; five = Counter(); durations = defaultdict(list); health_fail = 0
    for line in text.splitlines():
        i = line.find("{")
        if i < 0:
            continue
        try:
            o = json.loads(line[i:])
        except ValueError:
            continue
        msg = o.get("msg", ""); ts = o.get("ts")
        msgs[msg] += 1
        if msg == "no upstreams available" and ts:
            flaps.append(float(ts))
        if msg in ("HTTP request failed", "unexpected status code"):
            health_fail += 1
        if msg == "handled request":
            st = int(o.get("status") or 0)
            req = o.get("request") or {}
            g = route_group(req.get("uri"))
            if st >= 500:
                five[f"{st} {g}"] += 1
            if isinstance(o.get("duration"), (int, float)):
                durations[g].append(float(o["duration"]))
    lat = {g: {"n": len(v), "p50ms": pctl(v, 50), "p95ms": pctl(v, 95), "p99ms": pctl(v, 99)} for g, v in durations.items() if len(v) >= 5}
    return {"messages": msgs.most_common(15), "upstreamFlapWindows": windows(flaps), "healthCheckFailures": health_fail,
            "fiveXX": five.most_common(15), "latency": lat, "accessLogs": bool(durations)}


def fmt_ist(ts):
    return dt.datetime.fromtimestamp(ts, IST).strftime("%H:%M")


def summarise(date, analysis, report, notes):
    rides = (report or {}).get("rides", [])
    ride_windows = [(r.get("start", 0) / 1000, (r.get("end") or 0) / 1000 or None, r.get("name") or r.get("groupId")) for r in rides]
    issues = []
    for host, a in analysis.items():
        g = a.get("gateway") or {}; c = a.get("caddy") or {}
        n429 = (g.get("sodaByStatus") or {}).get("429", 0)
        if n429:
            issues.append((90 if n429 > 100 else 60, f"{host}: {n429} database (SODA) 429 rate-limit errors", f"top: {g.get('sodaTop', [])[:5]}"))
        for w in c.get("upstreamFlapWindows", []):
            during = [name for (s, e, name) in ride_windows if s and w[0] <= (e or w[0] + 1) and w[1] >= s]
            issues.append((95 if during else 50, f"{host}: site unreachable ('no upstreams available') {fmt_ist(w[0])}-{fmt_ist(w[1])} IST, {w[2]} errors",
                           f"during ride(s): {', '.join(during)}" if during else "no ride running"))
        if c.get("healthCheckFailures"):
            issues.append((70, f"{host}: {c['healthCheckFailures']} Caddy health-check failures (upstream marked down)", "Caddy health check uses /api/health, which turns 503 when the database is slow"))
        if g.get("uncaught"):
            issues.append((80, f"{host}: {g['uncaught']} uncaught/unhandled errors", ""))
        if g.get("restartLines"):
            issues.append((40, f"{host}: {g['restartLines']} gateway start/stop lines", "deploys or crashes"))
        if g.get("timelineSaveFailed"):
            issues.append((55, f"{host}: {g['timelineSaveFailed']} ride timeline saves failed", "timeline / trip report gaps"))
    for d in (report or {}).get("detectors", []):
        if d.get("status") == "evidence found":
            issues.append((75, f"{d['id']} {d['issue']}", d.get("evidence", "")))
    issues.sort(key=lambda x: -x[0])
    L = [f"# CoRoute daily summary {date} (IST)", "", f"Generated {dt.datetime.now(IST).strftime('%Y-%m-%d %H:%M')} IST by scripts/daily_collect/collect.py.", ""]
    L += ["## Top issues (ranked)", ""]
    L += [f"{i + 1}. **{t}** {('- ' + e) if e else ''}" for i, (_, t, e) in enumerate(issues[:20])] or ["No issues detected."]
    L += ["", "## Rides", ""]
    for r in rides:
        L.append(f"- {r.get('name') or r.get('groupId')} ({r.get('groupId')}) {r.get('startLocal')}-{r.get('endLocal')}, {len(r.get('riders', []))} riders, events {r.get('eventCounts')}")
    if not rides:
        L.append("No rides (or the database report did not run).")
    if report:
        L += ["", "## Issue detectors (database)", "", "| # | Issue | Status | Evidence | Missing |", "|---|---|---|---|---|"]
        for d in report.get("detectors", []):
            L.append(f"| {d['id']} | {d['issue']} | {d['status']} | {d.get('evidence', '').replace('|', '/')} | {d.get('missing', '').replace('|', '/')} |")
        L += ["", "Full details: [report/REPORT.md](report/REPORT.md), [report/report.json](report/report.json)."]
    L += ["", "## Servers", ""]
    for host, a in analysis.items():
        g = a.get("gateway") or {}; c = a.get("caddy") or {}
        L.append(f"### {host}")
        L.append(f"- SODA by status: {g.get('sodaByStatus')}; top: {g.get('sodaTop', [])[:8]}")
        L.append(f"- SODA by hour: {g.get('sodaByHour')}")
        L.append(f"- Log tags: {g.get('tags', [])[:12]}")
        L.append(f"- ws errors {g.get('wsErrors')}, uncaught {g.get('uncaught')}, restart lines {g.get('restartLines')}, refresh reuse {g.get('refreshReuse')}")
        L.append(f"- Caddy: {c.get('messages', [])[:8]}")
        L.append(f"- Upstream flap windows (IST): {[f'{fmt_ist(w[0])}-{fmt_ist(w[1])} x{w[2]}' for w in c.get('upstreamFlapWindows', [])]}")
        L.append(f"- 5xx: {c.get('fiveXX')}; latency: {c.get('latency') if c.get('accessLogs') else 'no Caddy access log (enable it to get per-route latency)'}")
        L.append("")
    if notes:
        L += ["## Notes", ""] + [f"- {n}" for n in notes]
    return "\n".join(L) + "\n"


def collect_day(day, args):
    date = day.isoformat()
    out = os.path.join(args.out_root, date)
    os.makedirs(out, exist_ok=True)
    start, end, since, until = day_bounds(day)
    notes = []; analysis = {}
    for host in args.hosts:
        analysis[host] = {}
        for kind, unit in UNITS.items():
            text = fetch_journal(host, unit, since, until)
            if not text.strip():
                notes.append(f"{host}: no {unit} journal (unit missing or ssh failed)")
                continue
            masked = "\n".join(mask(l) for l in text.splitlines())
            with open(os.path.join(out, f"{host}_{kind}.log"), "w", encoding="utf-8") as f:
                f.write(masked + "\n")
            analysis[host][kind] = analyse_gateway(masked) if kind == "gateway" else analyse_caddy(masked)
    report = None
    if not args.no_report:
        blob, msg = run_db_report(args.report_host, date, args.gateway_dir, args.env_files)
        if msg:
            notes.append(msg)
        if blob:
            rep_dir = os.path.join(out, "report")
            os.makedirs(rep_dir, exist_ok=True)
            with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tar:
                for m in tar.getmembers():
                    name = os.path.basename(m.name)
                    if m.isfile() and name in ("report.json", "REPORT.md"):
                        data = tar.extractfile(m).read().decode("utf-8", "replace")
                        with open(os.path.join(rep_dir, name), "w", encoding="utf-8") as f:
                            f.write(data if name == "report.json" else mask(data))
            try:
                with open(os.path.join(rep_dir, "report.json"), encoding="utf-8") as f:
                    report = json.load(f)
            except (OSError, ValueError):
                notes.append("report.json missing or unreadable")
    with open(os.path.join(out, "analysis.json"), "w", encoding="utf-8") as f:
        json.dump(analysis, f, indent=2)
    with open(os.path.join(out, "SUMMARY.md"), "w", encoding="utf-8") as f:
        f.write(summarise(date, analysis, report, notes))
    print(f"[collect] {date}: written to {out}")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.abspath(os.path.join(here, "..", ".."))
    default_root = os.path.join(os.path.dirname(repo), "audit_logs") if os.path.isdir(os.path.join(os.path.dirname(repo), "audit_logs")) else os.path.join(repo, "audit_logs")
    ap = argparse.ArgumentParser(description="CoRoute daily issue collector (read-only)")
    ap.add_argument("--date", help="IST day YYYY-MM-DD (default: yesterday)")
    ap.add_argument("--days", type=int, default=1, help="collect this many days ending at --date")
    ap.add_argument("--hosts", default=",".join(HOSTS))
    ap.add_argument("--report-host", default="vm2")
    ap.add_argument("--gateway-dir", default="/opt/coroute/gateway")
    ap.add_argument("--env-file", dest="env_files", action="append", default=None,
                    help="service env files sourced on the report host (default /etc/coroute/gateway.env and /run/coroute/secrets.env)")
    ap.add_argument("--out-root", default=default_root)
    ap.add_argument("--no-report", action="store_true", help="logs only, skip the database report")
    args = ap.parse_args()
    args.hosts = [h for h in args.hosts.split(",") if h]
    args.env_files = args.env_files or ["/etc/coroute/gateway.env", "/run/coroute/secrets.env"]
    last = dt.date.fromisoformat(args.date) if args.date else (dt.datetime.now(IST).date() - dt.timedelta(days=1))
    for i in range(max(1, args.days) - 1, -1, -1):
        collect_day(last - dt.timedelta(days=i), args)


if __name__ == "__main__":
    sys.exit(main())
