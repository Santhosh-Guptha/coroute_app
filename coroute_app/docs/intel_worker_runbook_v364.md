# Intelligence export and worker runbook (v3.64)

This is plan phases 3–5 of `docs/CoRoute_intelligence_platform_plan_v364.md` as code. **Everything is off by default.**
Turn it on only after the owner has approved the plan's decisions (worker VM, database slot, home region, retention,
privacy policy / Data safety text).

## What runs where

| Piece | Code | Where | Switch |
| --- | --- | --- | --- |
| Raw export | `gateway/src/intel_export.js` (hooks in `src/intel/engine.js`, wired in `src/app.js`) | both gateways (positions come from the live node) | `INTEL_EXPORT_ENABLED=true` + `INTEL_PSEUDO_KEY` + `INTEL_RAW_PAR_URL` |
| Nightly worker | `gateway/tool/intel_worker/worker.js` (`jobs.js`, `source.js`) | vm4 (staging), later the A1 | systemd timer `deploy/intel_worker/` |
| Curated read-back | `gateway/src/intel_curated.js`, `GET /api/intel/curated/:layer?tiles=` or `?bbox=` | both gateways | `INTEL_CURATED_ENABLED=true` |

Status: web admin, Road intelligence (`GET /api/admin/intel/overview` now has `export` and `curated`), and the Prometheus
counter `coroute_intel_export_total{kind=...}` on `/metrics`.

## Privacy rules built in

- Only riders with "Help make roads safer" on (`intel_consent`) are exported; consent is re-checked before writing.
- Rider ids become `HMAC-SHA256(INTEL_PSEUDO_KEY, 'rider|' + userId)` (32 hex). The key stays on the gateways and is
  never logged. It must be different from `INTEL_HASH_KEY`. Rotating it (yearly) breaks long-term linkage.
- Positions come from the intel engine's trimmed track (first and last 300 m never), one per 30 s, as geohash-7,
  speed in 5 km/h steps, time in 30 s steps.
- SOS / crash: status and reason codes, geohash-5, hour, minutes open. No rider id, no message text.
- Reviews: stars, chips, category, status, place id or ~80 m cell. Never the text or the place name.
- No names, e-mails, phones, medical details, device ids or exact positions anywhere (tested).
- Account deletion writes an `erase` event; the worker stores the pseudonym in `intel_cur_erased` and skips it in every
  later run. Deleting the raw files of that pseudonym in the bucket within 30 days is a manual step (below).
- Curated cells are published only with at least `INTEL_K_MIN` (5) distinct riders; safety outcomes with at least 5 events.

## Safety rules built in

- `record()` and every hook are synchronous, O(1) and never throw. Uploads run on unref'd timers, one at a time, with
  `INTEL_EXPORT_TIMEOUT_MS`, and are skipped while the node sheds load.
- Memory: at most `INTEL_EXPORT_MAX_EVENTS` (20,000) events between flushes. Disk: spool capped at
  `INTEL_EXPORT_SPOOL_MAX_MB` (50 MB), oldest dropped. A file is dropped after 3 failed uploads (1 min, 5 min backoff).
- A dead bucket, a dead worker or a dead intelligence database never touches rides, SOS or accounts.

## Turning it on

1. Tenancy 2 (plan phase 1–2 done): create the raw bucket (private, no public access), lifecycle rule "delete after
   180 days" on `raw/`.
2. Create two pre-authenticated requests on that bucket:
   - **write-only** (AnyObjectWrite, no read, no listing), expiry 90 days → `INTEL_RAW_PAR_URL` on both gateways (`coroute-intel-raw-write-vm1-vm2`);
   - **read + list** (AnyObjectRead with object listing), expiry 90 days → `INTEL_RAW_READ_PAR_URL` on vm4 only (`coroute-intel-raw-read-vm4`).
   - **Active Expiration**: **2027-02-16 10:12:12 UTC** (90 days from creation on 2026-11-18).
   - Both URLs are secrets: Vault / server env only.
   - **Automated Alerts**: The admin overview (`/api/admin/intel/overview`) and watchdog on vm3 alert when `uploadFailed > 0` or when expiry is less than 14 days away.
3. Generate the pseudonym key once: `openssl rand -base64 48` → Vault → `INTEL_PSEUDO_KEY` on both gateways (the same
   value on both, or the same rider gets two pseudonyms).
4. Gateways (`/etc/coroute/gateway.env`, no secrets there):
   `INTEL_EXPORT_ENABLED=true`, `INTEL_EXPORT_SPOOL_DIR=/var/lib/coroute/intel-spool` (writable by the service; the
   default temp folder is lost on restart). Restart one gateway, then the other.
5. Check after 20 minutes: admin Road intelligence overview → `export.uploaded` > 0, `export.lastError` empty; in the
   bucket, objects under `raw/<type>/dt=<today>/`.
6. vm4: install the gateway code at `/opt/coroute/gateway` (`npm ci --omit=dev`), copy
   `deploy/intel_worker/worker.example.env` to `/etc/coroute/intel-worker.env` (root:coroute, 0640) and fill it,
   then `sudo cp deploy/intel_worker/coroute-intel-worker.{service,timer} /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now coroute-intel-worker.timer`.
7. First run by hand: `sudo systemctl start coroute-intel-worker && journalctl -u coroute-intel-worker -n 20`.
   The last line is JSON: `switched: true`, `events`, `docs`, `counts` per layer, `seconds`.
   A dry run that writes nothing: `node tool/intel_worker/worker.js --dry-run --day 2026-11-17`.
8. When the layers look right (phase 4 check: within 5% of the in-gateway layers on a sample of cells; a re-run of the
   same day gives the same `run` id; finishes before 05:00), set `INTEL_CURATED_ENABLED=true` on both gateways.

## The worker

- Reads `raw/<type>/dt=<day>/` for the last `INTEL_WORKER_WINDOW_DAYS` (30) days up to `--day` (default yesterday IST),
  `erase` files first, then one streaming pass (plain Node; at the plan's ~10 MB/day gzipped this fits in 400 MB).
  DuckDB is not needed at this volume; if the window grows past what fits, point DuckDB at the same NDJSON files and
  keep `jobs.js` as the reference for the layer definitions.
- Layers (collection `intel_cur`, one document per cell, fields `layer`, `win`, `run`, `cell`, `g4`, `lat`, `lng`):
  - `hotspots` — hazards by geohash-7 (score skid 3 / swerve 2 / hard brake 1 / pothole 1 / rough 0.5, counts, riders)
    and SOS / crash outcomes by geohash-5 (`kind: 'safety'`, events, codes, reasons, average minutes open);
  - `places` — stops by stop cell and reviews by place (stops, median minutes, reasons, IST hours, average stars of
    each rider's latest review, chips; hidden reviews left out);
  - `speed` — road counters by geohash-6 and time bucket (km, hours, average km/h) and sampled positions by IST hour
    (median km/h);
  - `weather_risk` — route weather by geohash-5 and IST hour (rain / wind / fog / heat / cold shares, gust max, risk 0–100).
- Versioned switch: a run writes all its documents under a new `run` id, then moves `intel_cur_meta` `latest` to it,
  then keeps only the newest 2 runs (rollback = point `latest` back at the previous run id in `intel_cur_meta`
  `win:w30`). Same input → same `run` id → nothing rewritten. A run that read no events never switches.

## Erasure of raw files (manual, monthly)

Raw files hold pseudonyms, so "delete my data" also means deleting that pseudonym's raw rows within 30 days. The
pseudonyms to delete are the documents in `intel_cur_erased` added since the last clean-up. On vm4 with an OCI CLI
profile that may write the bucket: download the affected day folders, filter out lines with those `ph` values, upload
the filtered files under the same names. (Automating this needs a delete-capable credential on vm4; not built.)

## PAR renewal steps (every 90 days)

When the watchdog sends an expiry alert or less than 14 days remain (current link expires **2027-02-16 10:12:12 UTC**):

1. **Generate replacement PARs** in Object Storage (via OCI Console or CLI/SDK):
   - Write-only PAR on bucket (`AnyObjectWrite`), expiry 90 days:
     `oci os preauth-request create --bucket-name coroute-intel-raw --name coroute-intel-raw-write-vm1-vm2 --access-type AnyObjectWrite --time-expires <YYYY-MM-DDTHH:MM:SSZ>`
   - Read+list PAR on bucket (`AnyObjectRead` with `ListObjects`), expiry 90 days:
     `oci os preauth-request create --bucket-name coroute-intel-raw --name coroute-intel-raw-read-vm4 --access-type AnyObjectRead --time-expires <YYYY-MM-DDTHH:MM:SSZ>`
2. **Update server environments**:
   - On `vm1` and `vm2`: update `INTEL_RAW_PAR_URL` in `/etc/coroute/crypto.env` and `/run/coroute/secrets.env`.
   - On `vm4`: update `INTEL_RAW_READ_PAR_URL` and `INTEL_RAW_PAR_URL` in `/etc/coroute/intel-worker.env`.
3. **Restart gateways**:
   - On `vm2`: `sudo systemctl restart coroute-gateway` (verify `/api/health`).
   - On `vm1`: `sudo systemctl restart coroute-gateway` (verify `/api/health`).
4. **Verify**:
   - Check `GET /api/admin/intel/overview` → `alerts: []`, `expiresAt` refreshed.
   - Run worker dry run on `vm4`: `node --env-file=/etc/coroute/intel-worker.env tool/intel_worker/worker.js --dry-run`.
5. **Delete expired PARs**: Delete the older PARs from OCI Object Storage once the new ones are confirmed working.

## Failure handling

| Symptom | Where to look | What to do |
| --- | --- | --- |
| `export.lastError` "upload 401/404" | PAR expired or wrong | create a new write-only PAR, update the secret, restart |
| `export.filesDropped` growing | bucket or network down | fix the target; data in the dropped files is lost (by design) |
| `export.off` says why | settings | missing key / non-https URL / switch off |
| worker `switched: false`, `events: 0` | read PAR, `--day` | check the read PAR and that files exist for those days |
| worker killed at 400 MB | journal | shorten `INTEL_WORKER_WINDOW_DAYS` or move to the A1 |
| curated layer empty | `INTEL_CURATED_ENABLED`, `intel_cur_meta` latest | run the worker; check `INTEL_SODA_URL` on the gateways points at the same database |

## Curated database backups & keep-alive

- **Nightly Curated Backup**: `tool/intel_worker/backup_curated.js` runs directly after the worker finishes (`ExecStartPost` in `coroute-intel-worker.service`).
  - Exports `intel_cur`, `intel_cur_meta`, `intel_cur_erased` page by page.
  - Encrypted with AES-256-GCM using `INTEL_BACKUP_KEY` (AES-256-GCM + HKDF per-file key).
  - Uploaded to Object Storage under `curated-backup/<yyyy>/<mm>/<dd>/<hh>-intel-curated-<ts>.json.gz.enc` and manifest `.manifest.json`.
  - Retention: 14 days, enforced by Object Storage lifecycle rule `delete-curated-backup-after-14d`.
- **Database Keep-Alive**: `coroute-staging-keepalive.timer` runs daily on vm1 and vm2 (`scripts/staging_keepalive.js`), executing heartbeat writes into `_staging_keepalive` to guarantee the Always Free database never pauses due to 7-day inactivity.

## Phase 5 (later, on the A1)

Model training (hazard / crash scoring) and long backfills read the same raw zone. Run the same worker with a larger
`--window` and `MemoryMax`; nothing in production changes.
