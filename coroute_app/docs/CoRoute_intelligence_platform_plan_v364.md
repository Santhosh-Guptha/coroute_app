# CoRoute Intelligence Platform Plan (v3.64)

As of 18 Nov 2026 · prepared for the CoRoute owner and release agent. Living version: Claude Docs "CoRoute Intelligence Platform Plan (v3.64)".

## Summary

Build CoRoute Intelligence in tenancy 2 for €0. Pick **vm4** (today's staging micro) as the intelligence collector and scheduler, and leave **vm3** alone as the DR standby. Use the second Always Free database slot in tenancy 2 for an **Autonomous AI Lakehouse** (the warehouse workload), and land raw data in **Object Storage** first.

- **Why vm4, not vm3:** vm3 holds the production backup key and must stay ready to take over if tenancy 1 fails. vm4 only runs staging, which can share a night-time batch window.
- **Why the Lakehouse:** the gateway already moves intelligence collections to a second database over SODA (`INTEL_SODA_URL`, see `docs/intelligence/INTEL_DATABASE.md`), so switching needs no new code. Lakehouse also gives columnar storage, SQL analytics, in-database ML and external tables over Object Storage. It is managed, encrypted and patched by Oracle.
- **Heavy jobs go to the Ampere A1 (vm5) once it is granted.** The A1 has 2 OCPU and 12 GB; a micro has 1/8 OCPU and 1 GB. Until then vm4 runs small nightly jobs with DuckDB, which spills to disk.
- **Safety rule:** the intelligence side is read-only for production and optional. If it is down, rides, SOS, sign-in and payments keep running on the main database (tenancy 1).

Oracle halved the Always Free A1 allowance on 15 June 2026, so every number below uses the current limits.

## Always Free limits that bound the design

These are per tenancy, from Oracle's pages as of November 2026 ([Always Free resources](https://docs.oracle.com/en-us/iaas/Content/FreeTier/resourceref.htm), [Always Free Autonomous AI Database](https://docs.oracle.com/iaas/autonomous-database-shared/doc/autonomous-always-free.html)). Recheck under Governance > Limits once a quarter.

| Resource | Allowance | What it means for us |
| --- | --- | --- |
| Ampere A1 Flex | 2 OCPU + 12 GB in total (halved from 4 / 24 on 15 June 2026, [InfoQ](https://infoq.com/news/2026/07/oracle-cloud-free-tier-limits/)) | vm5 takes all of it; Valhalla and intel jobs must share it |
| E2.1.Micro | 2 instances, 1/8 OCPU + 1 GB each | vm3 and vm4 use both in tenancy 2 |
| Autonomous AI Database | 2 databases, 1 OCPU, 20 GB, 20–30 sessions each; workloads: Transaction Processing, JSON, APEX, Lakehouse | slot 1 = DR copy (planned), slot 2 = intelligence |
| Database idle rule | stopped after 7 days with no activity; may be deleted after 90 days stopped | the daily load keeps it active; watchdog alerts if it stops |
| Database backups | no manual backups and no point-in-time restore on Always Free | we export curated tables to Object Storage ourselves |
| Database network | public endpoint only, no private endpoint | access list of our IPs + TLS; no open ports |
| MySQL HeatWave | 1 system, 50 GB + 50 GB backup | considered, not chosen |
| NoSQL | 3 tables × 25 GB, 133 M reads and writes a month | not chosen: no SQL analytics |
| Object Storage | 20 GB total, 50,000 requests a month | raw zone; batch uploads keep requests low |
| Block volume | 200 GB total, 5 backups | tenancy 2 already uses about 194 GB: **no room for a new volume** |
| Outbound data | 10 TB a month | no concern |
| Idle VM rule | reclaimed when, over 7 days, 95th-percentile CPU, network and (A1 only) memory are all under 20% | real nightly jobs; see the owner decision on upgrading to Pay As You Go |
| Home region | Always Free VMs and databases only in the tenancy's home region | intelligence lives in tenancy 2's home region |

## Choosing the VM

Use **vm4** now and move heavy jobs to the **A1 (vm5)** when Oracle grants the capacity. vm3 stays the DR standby.

|  | vm3 (micro) | vm4 (micro) | vm5 (A1, pending) |
| --- | --- | --- | --- |
| CPU / RAM | 1/8 OCPU, 1 GB | 1/8 OCPU, 1 GB | 2 OCPU, 12 GB (about 16× a micro's sustained CPU) |
| Today's job | DR standby, watchdog, offsite backups, restore drill | staging, load-test runner, second watchdog | planned: Valhalla routing, tiles, Umami, batch |
| Risk if it runs intelligence | a heavy job could slow a DR takeover; it holds the production backup key | staging tests compete for CPU, solved by a night-time window | Valhalla build needs most of the 12 GB once; after that 2–4 GB |
| Verdict | **No** | **Yes, now:** collector, scheduler, small DuckDB jobs | **Yes, later:** model training, large backfills |

Rules for vm4:

- The intelligence worker runs as its own systemd service, capped at 400 MB (`MemoryMax`) and lowered CPU priority, so staging stays usable.
- Jobs run between 01:00 and 05:00 IST; load tests run in the day.
- No new block volume: tenancy 2 is full. DuckDB temp files use at most 8 GB of vm4's existing disk and are deleted after each run.
- vm4 never holds production secrets beyond its own intelligence credentials.

## Choosing the database

Choose the **Autonomous AI Lakehouse**, with raw files in **Object Storage** and **DuckDB** as the batch engine on the worker. It is the only option that needs no code change, costs no disk we do not have, and is managed by Oracle.

| Option | Fits our code | Analytics | Ops load | Size limit | Verdict |
| --- | --- | --- | --- | --- | --- |
| Autonomous AI Lakehouse | yes: SODA collections over ORDS, same as `INTEL_SODA_URL` today | columnar, parallel SQL, in-database ML, external tables on Object Storage | none: patched, encrypted by Oracle | 20 GB | **Chosen** for curated data |
| Autonomous JSON / Transaction Processing | yes (SODA) | row store, weaker for scans and aggregates | none | 20 GB | good fallback if Lakehouse is not offered in the home region |
| MySQL HeatWave | no: new driver and schema | good (HeatWave) | low | 50 GB | not worth a rewrite |
| Self-hosted Postgres + PostGIS / TimescaleDB | no: new store | best for geo (PostGIS) | high: our own backups, upgrades, tuning | needs block volume we do not have | revisit on the A1 if geo queries outgrow SQL on cells |
| DuckDB on the worker | reads Parquet / NDJSON directly | fast, columnar, spills to disk | low, single file | local disk | **Chosen** as the batch engine, not the system of record |

Why this split works:

- **20 GB is enough for curated data, not for raw history.** Aggregates (road cells, hotspots, places, scores) stay small. Raw events go to Object Storage, compressed.
- **Estimate, to be measured:** 1,000 riders × 4 h a day, one sampled position every 30 s, is about 480,000 rows a day, roughly 10 MB a day gzipped. A 180-day raw window is then about 2 GB.
- **No backups on Always Free:** a nightly job exports curated tables to Object Storage (encrypted), and raw files are kept by date, so any table can be rebuilt.

## Architecture and data flow

Data flows one way into tenancy 2, and only finished, read-only layers come back.

```mermaid
flowchart LR
  subgraph T1["Tenancy 1: production"]
    P["Phones and website"] --> G["Gateways vm1 + vm2
rides, SOS, live map"]
    G -->|all safety data| M[("Main database
accounts, rides, SOS alerts")]
  end
  subgraph T2["Tenancy 2: intelligence"]
    R[("Raw zone, Object Storage
gzipped NDJSON by date, 180 days")] -->|nightly read| W["Worker vm4 (A1 later)
DuckDB jobs"]
    W -->|curated tables| L[("Lakehouse (curated)
road cells, hotspots, places, ETAs")]
  end
  G -->|"pseudonymised, write-only"| R
  L -->|"read-only, cached"| G
```

The gateways batch pseudonymised events every 15 minutes into the raw zone. The worker reads them nightly, writes curated tables to the Lakehouse, and the gateways read those layers with a cache. SOS, rides and accounts never leave the main database.

What goes into the raw zone (one folder per type and date):

| Type | Content | Sampling |
| --- | --- | --- |
| positions | pseudonymous rider id, ride id hash, cell, speed, heading, time | one per 30 s; first and last 300 m cut |
| hazards | type, cell, confirmations, time | all |
| stops | cell, length, reason, place cell | all, already rounded to about 80 m |
| reviews | place cell, stars, tags, moderation state | all (no review text) |
| weather | segment cell, temperature, rain, wind, time | what riders were shown |
| safety outcomes | crash and SOS result codes, cell, time | counts and codes only |

## Security, privacy and cross-tenancy networking

The intelligence tenancy only ever sees pseudonymous, minimised data, and it can never write to production.

**Network**

- No open database ports. The Lakehouse has a public endpoint only (Always Free has no private endpoint), so its access list allows just the gateways' egress IPs and vm4 / vm5. All traffic is TLS; SQL clients use the mTLS wallet.
- Raw uploads go from the gateway straight to a tenancy-2 bucket through a **write-only** pre-authenticated request (no read, no list), rotated every 90 days.
- Production reads intelligence through the existing intel layer with a **read-only** database user. Nothing in tenancy 2 holds credentials for the main database.
- vm4 / vm5: SSH by Bastion and keys only, ufw 22/80/443, fail2ban, security updates (as `docs/infra/INFRASTRUCTURE_PLAN_v3.56.md` §9).

**Credentials**

- Separate users per job: `INTEL_INGEST` (insert only), `INTEL_BATCH` (owner of curated tables), `INTEL_READ` (select only). Never ADMIN.
- Secrets live in the tenancy-2 Vault and on the servers (tmpfs), never in git, chat or tickets.

**Privacy (India DPDP Act 2023 and its Rules)**

- **Pseudonymous ids:** the gateway replaces user ids with `HMAC-SHA256(INTEL_PSEUDO_KEY, userId)`. The key stays on the gateways only. Rotating it yearly breaks long-term linkage.
- **Minimise:** no names, e-mails, phones, medical details or device identifiers leave tenancy 1. Positions are sampled (one per 30 s), and the first and last 300 m of each ride are cut so homes are not exposed.
- **Consent:** only riders who allowed intelligence (`intel_consent`) are exported. SOS and crash outcomes are exported as counts and codes, never as message text.
- **Erasure:** account deletion and "delete my contributions" recompute the HMAC and delete matching raw files and rows within 30 days; aggregates with fewer than 3 riders are never published.
- **Retention:** raw 180 days, curated aggregates while useful, exports 30 days.
- **Play Data safety and privacy policy:** add "approximate location and app activity, pseudonymised, used for road safety and suggestions". This matches the device-info and stops lines already pending in task #47 and #52.

## Guardrails, backups, monitoring and failure modes

Intelligence going down must cost us freshness, never a ride or an SOS.

**Stay at €0**

- Budget of ₹1 with an alert at ₹0.01 on both tenancies; compartment quotas set to the Always Free numbers so nothing larger can be created.
- Object Storage lifecycle: raw files deleted at 180 days, exports at 30 days; an alert at 15 GB of the 20 GB.
- Database storage alert at 15 GB of 20 GB; the batch drops the oldest detail tables first.
- Uploads are batched (one file per 15 minutes per node, about 6,000 requests a month) to stay well under 50,000.

**Stay alive**

- The daily load and hourly read keep the database active, so the 7-day stop never triggers. The vm3 watchdog checks the database and both VMs every 5 minutes and mails on failure.
- Real nightly jobs keep vm4 / vm5 above the idle line. We do not run fake load.

**Backups**

- Nightly encrypted export of curated tables to the tenancy-2 bucket (Data Pump or JSON), kept 30 days.
- Raw files are the source of truth; any curated table can be rebuilt from them.
- A monthly restore test into a scratch schema.

**Failure modes**

| What fails | Effect | What happens |
| --- | --- | --- |
| Lakehouse stopped or unreachable | intel layers stop refreshing | production serves its last cached layers (stale-while-revalidate); rides and SOS are untouched (they use the main database) |
| Bucket full or upload refused | raw events stop landing | the gateway drops the export batch after 3 tries and logs it; no retry storm, no memory growth |
| vm4 down | nightly jobs skip | data waits in the bucket; the next run catches up |
| Bad batch output | wrong layer values | jobs write to a new version, check row counts and ranges, then switch; the previous version stays for 7 days |
| Tenancy 2 suspended | intelligence and DR both lost | production keeps running in tenancy 1; recreate from the latest exports |
| Oracle cuts limits again | resources over the limit may be stopped | quarterly limit check; keep usage under 75% of each limit |

## Phased rollout

Five phases, each with a check that must pass before the next starts. Phase 1 uses code that already exists.

1. **Database (about 1 day).** Create the Always Free Lakehouse in tenancy 2's home region, set its access list, create the three users, enable SODA for `INTEL_INGEST`/`INTEL_BATCH`. On both gateways set `INTEL_SODA_URL` and its user (on the servers only) and run `node scripts/intel_db_check.js`.
   - Check: the script exits 0 and reports a different database from the main one.
2. **Move intelligence collections (about 1 day).** Set `INTEL_DB_MIGRATE=1` on one gateway, as in `docs/intelligence/INTEL_DATABASE.md`. State goes `main` → `dual` → `intel`.
   - Check: web admin shows "Own database: intel"; `/api/health` intel latency under 300 ms; an SOS drill on staging works with the intel database blocked.
3. **Raw zone (about 1 week of code).** New gateway job: every 15 minutes, write pseudonymised, sampled events (positions, hazards, stops, reviews, weather seen, crash/SOS outcome codes) as gzipped NDJSON to `raw/<type>/dt=YYYY-MM-DD/` through the write-only link. Bounded queue, dropped after 3 tries.
   - Check: a day of files lands; a scan finds no e-mail, phone, name or raw user id; gateway memory unchanged under load test.
4. **Batch and curated layers (2–3 weeks).** On vm4: nightly DuckDB jobs read raw files and write curated tables (road cells, hazard hotspots, stop and place clusters, average speeds and ETAs by road and hour, weather risk per segment). Production reads them through `INTEL_READ` with caching.
   - Check: curated layers match today's in-gateway results within 5% on a sample; a rerun of the same day gives the same output; the job finishes before 05:00.
5. **Later, on the A1.** Model training (crash and hazard scoring), large backfills, optional Postgres + PostGIS if geo queries need it.
   - Check: vm5 memory stays under 10 GB with Valhalla running.

## Decisions for the owner

- [ ] Approve vm4 (staging) as the intelligence worker, with jobs from 01:00 to 05:00 IST.
- [ ] Approve using tenancy 2's second database slot for intelligence (the first stays for the DR copy).
- [ ] Confirm tenancy 2's home region offers Always Free Lakehouse; if not, use Autonomous JSON instead.
- [ ] Decide whether to upgrade tenancy 2 to Pay As You Go. It stays €0 within limits and is reported to protect idle VMs from reclamation, but any use above the limits is then billed. Confirm with Oracle Support first.
- [ ] Approve the privacy text for the policy and Play Data safety form.
- [ ] Approve 180-day raw retention.

**What would make it paid:** more than 20 GB of curated data, more than 20 GB of raw files, more than 20–30 database sessions, a private endpoint, real backups or point-in-time restore, or more than 2 OCPU / 12 GB of A1. Each would show first as an alert at 75%.

## Sources

- Oracle, Always Free Resources: https://docs.oracle.com/en-us/iaas/Content/FreeTier/resourceref.htm
- Oracle, Always Free Autonomous AI Database: https://docs.oracle.com/iaas/autonomous-database-shared/doc/autonomous-always-free.html
- InfoQ, Oracle Cloud free tier limits (July 2026): https://infoq.com/news/2026/07/oracle-cloud-free-tier-limits/
- Repo: docs/intelligence/INTEL_DATABASE.md, docs/infra/INFRASTRUCTURE_PLAN_v3.56.md
