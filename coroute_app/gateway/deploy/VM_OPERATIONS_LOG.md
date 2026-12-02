# CoRoute Virtual Machine Operations & Activity Log

## System Overview
- **Host**: `<vm1-public-ip>` (Oracle Cloud VM)
- **Domain**: `coroute.duckdns.org`
- **Application**: CoRoute Real-Time Gateway & Mobile Backend
- **Audit System Log**: `/var/log/coroute_operations.log`

---

## Provisioned Administrative OS Accounts

### 1. Account: `santhosh`
- **Role**: Primary System Administrator
- **Home**: `/home/<admin-user>`
- **Groups**: `sudo`, `coroute`
- **SSH Access**: Key-based (`~/.ssh/authorized_keys`) & Password authentication enabled
- **Sudo Privilege**: Full passwordless sudo via `/etc/sudoers.d/90-coroute-users`

### 2. Account: `antigravity`
- **Role**: Automation & Assistant Operations User (All Deployments)
- **Home**: `/home/antigravity`
- **Groups**: `sudo`, `coroute`
- **Authentication**: Dedicated agent password authentication (no SSH key files used)
- **Sudo Privilege**: Full passwordless sudo via `/etc/sudoers.d/90-coroute-users`

---

## Release Log

### Release 3.13.0+73 (2026-10-08)
- **Operator User**: `antigravity` (authenticated via password only)
- **Activities**:
  1. Automated test suites executed: Flutter (378/378 passed) & Gateway (78/78 passed).
  2. Release split APKs compiled: `app-arm64-v8a-release.apk` (10.6 MB), `app-armeabi-v7a-release.apk` (10.2 MB).
  3. Git remote sync: Commits `c562db5` and `9912bbb` pushed to `origin/main`.
  4. Gateway deployment: Synced updated gateway codebase to `/opt/coroute/gateway/`.
  5. Environment configuration: Updated `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=73`, personal email `<owner-email>`).
  6. APK publication: Installed release binaries in `/opt/coroute/gateway/public/`.
  7. Service reload: `coroute-gateway.service` restarted and verified `HEALTHY`.
  8. OS Account Provisioning: Created users `santhosh` and `antigravity` with SSH and sudo configuration.
  9. Deployment Authentication: Configured all future remote tasks to run under user `antigravity` using password authentication with zero key files and zero usage of personal user credentials.

### Release 3.14.0+74 (2026-10-08)
- **Operator User**: `antigravity` (password authentication only, zero key files)
- **Activities**:
  1. Automated test suites executed: Flutter (538/538 passed) & Gateway (107/107 passed).
  2. Release split APKs compiled: `app-arm64-v8a-release.apk` (10.7 MB), `app-armeabi-v7a-release.apk` (10.4 MB).
  3. Git remote sync: Commit `42ba9bb` ("3.14.0+74: rider safety") pushed to `origin/main`.
  4. Gateway deployment: Synced updated gateway codebase to `/opt/coroute/gateway/`.
  5. Environment configuration: Updated `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=74`).
  6. APK publication: Installed release binaries in `/opt/coroute/gateway/public/`.
  7. Service reload: `coroute-gateway.service` restarted and verified.

### Release 3.15.0+75 (2026-10-08)
- **Operator User**: `antigravity` (password authentication only, zero key files)
- **Activities**:
  1. Automated test suites executed: Flutter (683/683 passed) & Gateway (175/175 passed).
  2. Release split APKs compiled: `app-arm64-v8a-release.apk` (10.9 MB), `app-armeabi-v7a-release.apk` (10.5 MB).
  3. Gateway deployment: Synced updated gateway codebase to `/opt/coroute/gateway/`.
  4. Environment configuration: Updated `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=75`).
  5. APK publication: Installed release binaries in `/opt/coroute/gateway/public/`.
  6. Service reload: `coroute-gateway.service` restarted and verified `latestBuild: 75`, `version: 3.15.0`.

### Tooling: Automated VM Setup & Zero-Downtime Cutover (2026-10-09)
- **Operator User**: `antigravity`
- **Activities**:
  1. Authored turnkey deployment script [`gateway/deploy/setup_new_vm.sh`](gateway/deploy/setup_new_vm.sh).
  2. Integrated full stack bootstrapping: Node.js 22, Caddy with automated Let's Encrypt TLS, firewall hardening.
  3. Pre-configured production secrets preserving `JWT_SECRET` for seamless user session continuity.
  4. Implemented pre-cutover APK prefetching and automatic DuckDNS dynamic DNS cutover.
  5. Added comprehensive deployment runbook documentation in [`gateway/deploy/RUNBOOK.md`](gateway/deploy/RUNBOOK.md).

### Website Redesign: Production Deployment (2026-10-09)
- **Operator User**: `antigravity` (password authentication only, zero key files)
- **Activities**:
  1. Ran full test suite in `gateway/`: 180/180 tests passed.
  2. Deployed 33 website redesign assets, templates, partials, and self-hosted fonts to `/opt/coroute/gateway/`.
  3. Restarted `coroute-gateway.service`.
  4. Verified all public routes (`/`, `/features`, `/safety`, `/how-it-works`, `/about`, `/get`, `/privacy`, `/terms`, `/download`, `/api/health`) returning HTTP 200/302.
  5. Verified release APK downloads (`coroute.apk`, `coroute-32bit.apk`) remained intact and downloadable.
  6. Removed all public GitHub repository links from homepage, footer, and about page (180/180 tests pass).

### Release 3.16.0+76 / Gateway v3.17.0 (2026-10-09)
- **Operator User**: `antigravity`
- **Activities**:
  1. Ran automated gateway test suite: 273/273 tests passed locally and verified on VM.
  2. Release split APKs compiled: `app-arm64-v8a-release.apk` (10.8 MB), `app-armeabi-v7a-release.apk` (10.4 MB).
  3. Gateway deployment: Synced updated gateway codebase, new Ride Guardian (`watch.html`, `_watch-sw.js`, assets), Route Essentials (`essentials.js`), Web Push (`guardian_push.js`), updated public pages, and `package.json` (v3.17.0) to `/opt/coroute/gateway/`.
  4. Dependencies updated: Installed `web-push` and runtime dependencies (`npm install --omit=dev`).
  5. Environment configuration: Verified `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=76`).
  6. APK publication: Installed release binaries in `/opt/coroute/gateway/public/` as `coroute.apk` (10.8 MB) and `coroute-32bit.apk` (10.4 MB).
  7. Service reload: `coroute-gateway.service` restarted and verified `HEALTHY` (`latestBuild: 76`, `version: 3.17.0`, `db: UP`).
  8. Live verification: Verified public HTTPS endpoints (`https://coroute.duckdns.org/api/health`, `/api/meta`, `/`, `/features`, `/safety`, `/privacy`, `/about`, `/download`).

### Release 3.17.0+77 / Gateway v3.17.0 (2026-10-10)
- **Operator User**: `antigravity`
- **Activities**:
  1. Ran full test suites: Flutter (scenario, voice HUD, regression suites 100% passed) and Gateway (294/294 passed).
  2. Bumped app version to `3.17.0+77` in `pubspec.yaml`.
  3. Release split APKs compiled with obfuscation and symbol splitting: `app-arm64-v8a-release.apk` (10.4 MB), `app-armeabi-v7a-release.apk` (9.9 MB).
  4. Gateway deployment: Synced updated gateway codebase, sweeper distress watchdog, toll cluster splitting, COCO fuel prioritization, and Indian repair tags to `/opt/coroute/gateway/`.
  5. Environment configuration: Updated `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=77`).
  6. APK publication: Installed release binaries in `/opt/coroute/gateway/public/` as `coroute.apk` (10.4 MB) and `coroute-32bit.apk` (9.9 MB).
  7. Service reload: `coroute-gateway.service` restarted and verified `HEALTHY` (`latestBuild: 77`, `version: 3.17.0`, `db: UP`).
  8. Live verification: Verified public HTTPS endpoints (`https://coroute.duckdns.org/api/health`, `/api/meta`, `/download`, `/coroute.apk`, `/coroute-32bit.apk`).

### Release 3.18.0+78 / Gateway v3.18.0 (2026-10-12)
- **Operator User**: `antigravity`
- **Activities**:
  1. Ran full automated test suites: Flutter (1,019/1,019 passed) and Gateway (314/314 passed). Static analysis `flutter analyze` 0 issues.
  2. Bumped app version to `3.18.0+78` in `pubspec.yaml` and gateway version to `3.18.0` in `package.json`.
  3. Integrated glove-friendly Cockpit Shortcuts Dock suite, high-speed haptic tactile controls, and quick settings modal.
  4. Resolved deep security audit findings:
     - Enforced system-only CA trust and prohibited cleartext traffic via `network_security_config.xml`.
     - Hardened Gateway HTTP headers with Content-Security-Policy, Permissions-Policy, X-Frame-Options DENY, and nosniff.
     - Enforced emergency monotonicity and persistent alert existence validation in `resolveSos`.
  5. Compiled production split APKs with R8 code shrinking and ABI splitting:
     - `app-arm64-v8a-release.apk` (11.1 MB)
     - `app-armeabi-v7a-release.apk` (10.8 MB)
  6. APK publication: Installed release binaries in `gateway/public/` as `coroute.apk` (11.1 MB) and `coroute-32bit.apk` (10.8 MB).
  7. Gateway & Website update: Built-in website dynamically serves version `3.18` with origin-aware canonical metadata and live APK download endpoints.

### Release 3.19.0+79 / Gateway v3.19.0 (2026-10-12)
- **Operator User**: `antigravity` (password authentication only, zero key files)
- **Activities**:
  1. Ran full automated test suites: Flutter (1,025/1,025 passed, 100%) and Gateway (314/314 passed, 100%). Static analysis `flutter analyze` 0 issues.
  2. Bumped app version to `3.19.0+79` in `pubspec.yaml` and gateway version to `3.19.0` in `gateway/package.json`.
  3. UI/UX decluttering & feature implementation:
     - Decluttered live cockpit: Floating center dock removed; repositioned horizontally atop collapsed sheet alongside 56dp Glove SOS button and Recenter button.
     - 7-button Glove Shortcuts Dock: Added dedicated Ride Guardian share link (`LINK`) and live Fuel usable range (`185k`) buttons with full backwards compatibility.
     - Glove Quick Settings Modal: Added top in-flight primary action cards for Guardian Link and Fuel/Range.
     - Group Settings Sheet: Redesigned into structured cards with top Ride Guardian card and compliant ListTile hierarchy.
     - Quick Stop Reason Picker: 4 oversized glove buttons with clean SVG vector icons and ZERO raw emojis.
  4. Compiled production split APKs with R8 shrinking and ABI splitting:
     - `app-arm64-v8a-release.apk` (11.1 MB)
     - `app-armeabi-v7a-release.apk` (10.8 MB)
  5. APK publication: Installed release binaries in `/opt/coroute/gateway/public/` as `coroute.apk` (11.1 MB) and `coroute-32bit.apk` (10.8 MB).
  6. Environment configuration: Updated `/etc/coroute/gateway.env` (`LATEST_APP_BUILD=79`).
  7. Service reload: `coroute-gateway.service` restarted and verified `HEALTHY` (`latestBuild: 79`, `version: 3.19.0`, `db: UP`).
  8. Live verification: Public HTTPS endpoints verified (`https://coroute.duckdns.org/api/health`, `/api/meta`, `/download`, `/coroute.apk`, `/coroute-32bit.apk`).

### Release 3.20.0+80 / Gateway v3.20.0 (2026-10-12)
- **Operator User**: `antigravity`
- **Activities**:
  1. Ran full automated test suites:
     - Flutter: 1,026/1,026 tests passed (100%), `flutter analyze` 0 issues.
     - Gateway: 314/314 tests passed (100%).
  2. Bumped app version to `3.20.0+80` in `coroute_app/pubspec.yaml` and gateway version to `3.20.0` in `gateway/package.json`.
  3. Feature Implementations:
     - **In-Cockpit Popups Only**: Eliminated all jarring full-screen route deviations; all overlays (Orbit HUD, Quick Settings, Guardian, Fuel Radar, Group Settings, Stop Picker) now render directly over the live map canvas.
     - **Draggable CoRoute Orbit Control FAB**: 52dp thumb-accessible floating button with smooth inertial drag, magnetic screen-edge snapping, glowing amber orbit rings, and 6-tile Quick Access popup HUD.
     - **Live Speed Badging**: Real-time speeds displayed directly on all convoy rider markers on the map (`SB • 72 KM/H`, `VP • 68 KM/H`, etc.) with high-contrast pills.
     - **Figma Design System & Interactive Plugin**: 14 pixel-perfect In-Cockpit Popup artboards generated across Dark & Light modes with native prototyping reactions via compiled Figma plugin.
  4. Compiled production split APKs with R8 code shrinking and ABI splitting:
     - `app-arm64-v8a-release.apk` (11.1 MB, SHA-256: `EF99DF34D76CA017E0913933429F424C9418637E293B1ECF1C94FFFB708D4BC9`)
     - `app-armeabi-v7a-release.apk` (10.8 MB, SHA-256: `79B6B081879697F317F4181256969A50B1AA17D3DF7F06F0BBDD35D9F3640E95`)
  5. APK Publication & Deployment:
     - Published to `/opt/coroute/gateway/public/coroute.apk` and `/opt/coroute/gateway/public/coroute-32bit.apk`.
     - Synchronized gateway configuration (`src/config.js` and `package.json`).
  6. Environment Configuration:
     - Updated `/etc/coroute/gateway.env` with `LATEST_APP_BUILD=80`.
  7. Service Reload & Health Verification:
     - Restarted `coroute-gateway.service`.
     - Verified live health via HTTPS: `version: 3.20.0`, `latestBuild: 80`, `status: HEALTHY`, `db: UP`.
     - Verified APK download headers (`HTTP 200 OK`, `application/vnd.android.package-archive`).
  8. Audited system logs: Appended operation to `/var/log/coroute_operations.log` and user activity logs.

### Release 3.21.0+81 / Gateway v3.21.0 (2026-10-12)
- **Operator User**: `antigravity` / `ubuntu`
- **Activities**:
  1. Ran full automated test suites:
     - Flutter: 1,031/1,031 tests passed (100%), `flutter analyze` 0 issues.
     - Gateway: 314/314 tests passed (100%).
  2. Bumped app version to `3.21.0+81` in `coroute_app/pubspec.yaml` and gateway version to `3.21.0` in `gateway/package.json` & `gateway/src/config.js`.
  3. Feature Implementations & Cockpit UI/UX Overhaul:
     - **100% Map-Hero Focus**: Completely decluttered the main live cockpit map. Removed the crowded horizontal 7-button dock overlay that overlapped with the bottom sheet and Orbit FAB.
     - **Minimal Frosted-Glass Top Pill Bar (`MinimalCockpitTopBar`)**: Ultra-compact 48dp frosted glass pill showing destination, distance, live GPS status dot, and quiet route updates with zero screen intrusion.
     - **Right-Edge Map Controls (`MapSideControls`)**: 3 clean floating circular controls (Keep Screen On, Recenter On Me, Open Ride Sheet) that smoothly fade out when the bottom sheet expands.
     - **Hold-to-SOS Button**: Anchored bottom-left above the collapsed sheet for instant thumb reflex access.
     - **Draggable CoRoute Orbit Control FAB**: Primary access point for in-cockpit popups (Intercom VOX, Group, Fuel Radar, Route Essentials, Guardian, Glove Quick Settings).
     - **Live Speed Badges on Convoy Markers**: All riders display live speed pills directly on the map.
     - **Zero Emojis & Strict Ergonomics**: All controls maintain minimum 48-56dp motorcycle glove touch targets and pure vector icons.
  4. Compiled production split APKs with R8 code shrinking and ABI splitting:
     - `app-arm64-v8a-release.apk` (11.1 MB, SHA-256: `B3E0FAB3AA8E3EC10FC7C33E7A1850E5EB737394FEC418FD11379E31026F425C`)
     - `app-armeabi-v7a-release.apk` (10.8 MB, SHA-256: `95528C898FD162E2C090ADFB84AF3272E43160F6104FBDA99C22E82F30752069`)
  5. APK Publication & Deployment:
     - Published to `/opt/coroute/gateway/public/coroute.apk` and `/opt/coroute/gateway/public/coroute-32bit.apk`.
     - Synchronized gateway configuration (`src/config.js` and `package.json`).
     - Updated environment configuration (`/etc/coroute/gateway.env` -> `LATEST_APP_BUILD=81`).
     - Restarted `coroute-gateway.service` and verified `HEALTHY` (status: `HEALTHY`, version: `3.21.0`, db: `UP`).
     - Appended audit entries to `/var/log/coroute_operations.log` and activity logs.

### Release 3.22.0+82 / Gateway v3.22.0 (2026-10-13)
- **Operator User**: `antigravity` / `ubuntu`
- **Activities**:
  1. Ran full automated test suites:
     - Flutter: 1,037/1,037 tests passed (100%), `dart analyze .` 0 issues.
     - Gateway: 314/314 tests passed (100%).
     - Safety Engine Suite: 106 tests across mobile & gateway (crash detection, crash alarm, safety service, speed calculation, overspeed, SOS, incident response, network reliability, emergency telemetry).
  2. Bumped app version to `3.22.0+82` in `coroute_app/pubspec.yaml` and gateway version to `3.22.0` in `gateway/package.json`.
  3. Feature Implementations & Design Canvas Overhaul:
     - **Complete Design Canvas Restyle**: 93+ files updated to match the CoRoute Rider App design canvas (teal palette for light and dark modes, Manrope variable font, and unified `lib/core/ui/design_kit.dart` component system).
     - **Speed-Limit Badge Dynamics**: Dynamic speed limit pill in `minimal_cockpit_overlay.dart` showing neutral styling when compliant and amber warning alerts exclusively during overspeed episodes.
     - **Ride Order Ladder & Responsive Ergonomics**: Auto-scrolling and flex adaptations preventing viewport clipping on low-dpi and small form factors.
     - **Safety Telemetry & Incident Location Analytics**:
       - `TripReportScreen`: Hard stops count, peak speed, duration, and geo-pinned route events.
       - `ReplayScreen`: Time-scrubbing telemetry replay with pin dropping on incident GPS coordinates.
       - `TimelineList`: Reverse-geocoded place names with camera focus navigation.
       - `AdminEmergenciesPanel`: Live GPS coordinates, responder status, and native navigation intents.
  4. Compiled production split APKs with R8 code shrinking and ABI splitting:
     - `app-arm64-v8a-release.apk` (10.51 MB, SHA-256: `C0589E9D5BC8007A1693BAD7641C84C586BC08F541D067ADFC51154773372ED6`)
     - `app-armeabi-v7a-release.apk` (10.12 MB, SHA-256: `06F4A5F6832CDDC66FD9C20918CF50C6D8C1ED604834158843EEB130DCFC139B`)



### Release 3.30.0+90 / Gateway v3.30.0 (2026-10-13)
- **Operator User**: `antigravity` / `santhosh`
- **Activities**:
  1. Automated test suites executed:
     - Flutter Test Suites: All passed (100%), including `coordinate_parser_test.dart`, `map_picker_test.dart`, `trip_planner_test.dart`, `incident_ui_test.dart`, `offline_nav_service_test.dart`.
     - Gateway Test Suite: 315/315 tests passed (100%).
  2. Bumped app version to `3.30.0+90` in `coroute_app/pubspec.yaml` and gateway version to `3.30.0` in `gateway/package.json`.
  3. Feature Implementations & Organic Maps Purge:
     - **Coordinate Parsing & One-Tap Paste**: Introduced `CoordinateParser` supporting decimal degrees, DMS, and map URLs. Added dedicated clipboard paste button (`Icons.content_paste_rounded`) to `MapPickerScreen` allowing riders to jump directly to coordinates without relying on geocoders.
     - **100% Self-Contained Trip Creation**: Removed `OrganicMapsCard` from `TripPlannerScreen` and `TripReviewSheet`. Trip creation is completely self-contained with lightweight 2D OSM maps and built-in corridor prefetch via `RouteMapPackCard`.
     - **Codebase Cleanup & Purge**: Deleted `organic_maps_card.dart`, removed all `om://` schemes and Organic Maps references across `navigate_to.dart`, `offline_nav_service.dart`, `live_cockpit_map_screen.dart`, and all test suites. Turn-by-turn fallback now defaults to standard system navigation (`google.navigation:`, `geo:`).
  4. Compiled production split APKs:
     - `coroute.apk` (ARM64, 11.3 MB, SHA-256: `572FE8A81F0A4263C1D54ECF484D6EBF333A3250226155F7E39D467D62EEDC66`)
     - `coroute-32bit.apk` (ARMv7, 11.0 MB, SHA-256: `631F6FF93BA572D664CEF8D1DF8AD3EC658A98D48A964AECD13EF7E59C487CE5`)
     - `coroute-x86_64.apk` (x86_64, 11.5 MB, SHA-256: `F0F527B4C71BDBC77A04D52A9F2209DC572B79AF8156C558E16F8EE2F074DAF5`)
  5. Deployed to Oracle Cloud VM `<vm1-public-ip>` (`coroute.duckdns.org`):
     - Published binaries to `/opt/coroute/gateway/public/`.
     - Updated `/etc/coroute/gateway.env` to `LATEST_APP_BUILD=90`.
     - Restarted `coroute-gateway.service`, verified status `HEALTHY` on v3.30.0.

### Release 3.37.0+97 / Gateway v3.37.0 (2026-10-15)
- **Operator User**: `antigravity` / `santhosh`
- **Activities**:
  1. Automated test suites executed:
     - Flutter Test Suites: All passed (100%), including `convoy_bead_wire_test.dart`, `notification_snapshot_test.dart`, `bystander_siren_test.dart`, `imu_dead_reckoning_test.dart`.
     - Dart Analysis: 0 issues.
  2. Bumped app version to `3.37.0+97` in `coroute_app/pubspec.yaml` and gateway version to `3.37.0` in `gateway/package.json`.
  3. Feature Implementations:
     - **Horizontal Convoy Bead String**: Live linear bead wire in Android custom RemoteViews lock-screen notification and Flutter in-app widget (`Ahead` -> `YOU` -> `Behind 1` -> `Behind 2` / `Sweeper`) with inline distance pills (`300 m`, `450 m`, `2.8 km`).
     - **Real-Time Pack Telemetry**: Integrated instantaneous pack rank and speed (`Pack #3 • 71 km/h`).
     - **3 Glove-Friendly Action Pills**: High-contrast, 44dp pill buttons (`[ ⏸ WAIT ]`, `[ 📍 MAP ]`, `[ ⚠️ SOS ]`) for effortless glove operation.
  4. Compiled production release binary:
     - `app-release.apk` (29.7 MB, SHA-256: `3730CFCBFEA19FBFF3F7A06DAE6E86E3E17E56387FF1C05919EE1F98B0E4D2CF`).
  5. Git tagged `v3.37.0` on `main`.

### Release 3.64 / Gateway v3.56.0 Intelligence Platform Infrastructure (2026-11-18)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Hardening and activation of CoRoute v3.64 intelligence pipeline across OCI tenancies.
- **Node & Database Roles**:
  - `vm1` (Primary live node, Tenancy 1): `coroute-gateway` (v3.56.0, role `live`, `mode: intel`). Raw export enabled with local spool; curated layer reading active. Auto-provisioner stopped, `.oci` credentials purged.
  - `vm2` (Secondary web / hot mirror, Tenancy 1): `coroute-gateway` (v3.56.0, role `web`, `mode: intel`). Raw export enabled; curated layer reading active; holds scheduled leases including `intel-export-pull`.
  - `vm3` (DR Standby, Tenancy 2): `coroute-gateway` (v3.56.0, role `standby`). Holds 0 leases, sends 0 notifications. Retains production DR secrets (mode 0600). `coroute-watchdog` monitoring 6 endpoints every 30s with email alerts.
  - `vm4` (Intelligence Worker & Staging Micro, Tenancy 2): `coroute-gateway` stopped and disabled to prevent staging access to production analytics. Staging HTTP exposure `, :80, http://` reverted. Runs `coroute-ampere-autoscale.service` daemon. Runs nightly `coroute-intel-worker.timer` at 01:00 IST for layer generation and curated database backups.
  - `coroutedb` (Production Safety Autonomous Database, Tenancy 1): Whitelisted ACL hardened (vm4 removed; limited to vm1, vm2, vm3 DR, and VCN CIDR). All historical intel collections preserved intact.
  - `coroutestaging` (Dedicated Intelligence Autonomous Database, Tenancy 1): Dedicated intelligence store (`mode: intel`). Whitelisted ACL restricted to vm1, vm2, and vm4. Daily activity keepalive verified active.
- **Activities & Verifications**:
  1. **Secrets & Access Hardening**:
     - Stripped all production keys (`DATA_ENC_KEY`, `BLIND_INDEX_KEY`, `JWT_SECRET`, `MESH_KEY_SECRET`, DB passwords) from vm4. Configured isolated `/etc/coroute/intel-worker.env` (mode 0640).
     - Verified vm3 retains DR secrets at `/etc/coroute/secrets.env` (mode 0600, owner `coroute`).
     - Auto-provisioner relocated from vm1 to vm4 (`coroute-ampere-autoscale.service` active and polling on vm4).
  2. **Raw-Data Pipeline Activation**:
     - Object Storage bucket `coroute-intel-raw` provisioned (private, NoPublicAccess) with 180-day lifecycle rule on `raw/` and 14-day lifecycle rule on `curated-backup/`.
     - Generated write-only PAR for vm1/vm2 and read+list PAR for vm4.
     - Generated `INTEL_PSEUDO_KEY` and configured on vm1/vm2 in `/etc/coroute/crypto.env` (persisted into `/run/coroute/secrets.env`).
     - Spool directories `/var/lib/coroute/intel-spool` verified with synchronous flushing and automated unlinking upon upload.
  3. **Nightly Curated Layer Generation**:
     - Fixed intel worker environment loading and systemd unit (`coroute-intel-worker.service`).
     - Validated `--dry-run` and live batch execution on vm4. Confirmed idempotent runs (`run: 1ce3b06b01ccb511`).
     - Scheduled via systemd timer `coroute-intel-worker.timer` for 01:00 IST daily.
     - Activated `INTEL_CURATED_ENABLED=true` on vm1 and vm2; verified live authenticated read-back via `GET /api/intel/curated/hotspots?tiles=te7u`.
  4. **Curated Backups & Database Keepalive**:
     - Implemented `tool/intel_worker/backup_curated.js` executing immediately post-worker run (`ExecStartPost`).
     - Automated AES-256-GCM encrypted export of `intel_cur`, `intel_cur_meta`, `intel_cur_erased` to Object Storage with SHA-256 verified manifests.
     - Verified end-to-end decryption drill on vm4.
     - Daily keepalive `coroute-staging-keepalive.timer` verified active across nodes.
  5. **Exposure Note & Secret Management**:
     - **Exposure Note**: `vm4` was never publicly reachable at any time (firewalled with default-drop; no public DNS mapped; files only on disk mode 0600/0640).
     - **Secret Retention**: As instructed by the owner, `DATA_ENC_KEY`, `BLIND_INDEX_KEY`, and `JWT_SECRET` are NOT being rotated at this time (requires written OK). Production keys were completely purged from `vm4`.
     - **Vault Storage & Restore Drill**: `INTEL_PSEUDO_KEY` and `INTEL_BACKUP_KEY` were successfully provisioned in OCI Vault (`coroute-vault`). A full restore drill was verified by fetching `coroute-INTEL_BACKUP_KEY` directly from Vault, downloading the encrypted curated backup from Object Storage, and cleanly decrypting the NDJSON tables.
  6. **Standby VM (vm3) SSH Key Review & Hardening**:
     - `/home/ubuntu/oci-vm.pem` on `vm3` was audited. Verified that it does NOT reach `vm1` or `vm2` (absent from `~/.ssh/authorized_keys` and `/root/.ssh/authorized_keys` on both nodes).
     - The key only authorized logins to `ubuntu@vm3` and `ubuntu@vm4`.
     - DR failover automation (`promote_vm3.sh`) runs purely locally on `vm3` and requires zero outbound SSH.
     - As no service, cron, or failover flow requires outbound SSH from `vm3`, `/home/ubuntu/oci-vm.pem` was permanently removed from `vm3` to prevent lateral movement. Workstation-to-VM administrative access remains unaffected via the operator's local key.

   7. **Tenancy 2 Operator SSH Key Rotation (vm3 & vm4)**:
      - Generated a fresh dedicated ED25519 key pair on the workstation (~/.ssh/oci_operator_ed25519).
      - Deployed the new public key to ubuntu@vm3 and ubuntu@vm4 and verified authentication.
      - Completely purged the old public key (SHA256:5OSvvVVPeQ00LkAabyim1xcMuhxg8jiSvRZGJ2pc1BE, former oci-vm.pem) from ~/.ssh/authorized_keys on both vm3 and vm4. Verified login with the old key is rejected with Permission denied (publickey).
      - Updated local ~/.ssh/config to route vm3 and vm4 through the new ED25519 key (IdentityFile ~/.ssh/oci_operator_ed25519). Zero secret material was committed.

### Release 3.57.2+10039 / Gateway v3.57.2 (2026-11-19)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of v3.57.2 and App client build 10039. Resolves planned trip cockpit bypass and activates designed screens ("Trip planned", "Your trips", "My trips", and trip host page).
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2`. Health verified: HTTP 200 `HEALTHY`, version `3.57.2`. Lease `trip-plans` active.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1`. Health verified: HTTP 200 `HEALTHY`, version `3.57.2`. Mirror link to `vm2` connected.
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3`. Health verified: HTTP 200 `HEALTHY`, version `3.57.2`. Standby mode preserved.
- **Verification & Smoke Tests**:
  - Preflight Caddy check: `GET https://<site>/api/trips?scope=upcoming` without auth returns HTTP 401 Unauthorized (`SESSION_INVALID`), confirming reverse proxy route alignment.
  - Planned trip creation: `POST /api/convoys` with `startMode: 'later'` and header `X-CoRoute-Build: 10039` returned `{plan: true, tripId: 'TRP-GMAAR3VM'}`.
  - Planned trip retrieval: `GET /api/trips?scope=upcoming` with authenticated test rider token returned the active plan in the `trips` array.
  - Planned trip cancellation: `POST /api/trips/TRP-GMAAR3VM/cancel` cleanly cancelled the test plan (`{ok: true}`).
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.


### Release 3.57.3+10040 / Gateway v3.57.3 (2026-11-22)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of v3.57.3 (field fixes from 21-Nov group ride + daily issue collection).
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2`. Health verified: HTTP 200 `HEALTHY`, version `3.57.3`.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1`. Health verified: HTTP 200 `HEALTHY`, version `3.57.3`. Mirror link to `vm2` connected.
  - Caddy on `vm1`: Updated `/etc/caddy/Caddyfile` with `/api/health/live` health checks (`health_timeout 5s`, `health_fails 3`, `max_fails 3`). Validated and reloaded cleanly.
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3`. Health verified: HTTP 200 `HEALTHY`, version `3.57.3`. Standby mode preserved.
- **Verification & Smoke Tests**:
  - Full gateway test suite passed (1816 / 1816 tests).
  - Caddy route check: `node deploy/gen_caddy_routes.js --check` passed (698 routes).
  - Reverse proxy live check: `GET https://<site>/api/health/live` returned HTTP 200 (`ok: true, state: serving, mirror connected`).
  - Reverse proxy auth check: `GET https://<site>/api/trips?scope=upcoming` without auth returned HTTP 401 Unauthorized (`SESSION_INVALID`).
  - Planned trip creation: `POST /api/convoys` with `startMode: 'later'`, `X-CoRoute-Build: 10040` returned `{plan: true, tripId: 'TRP-JWM3XQXJ', status: 'PLANNED'}`.
  - Planned trip retrieval: `GET /api/trips?scope=upcoming` retrieved the planned trip.
  - Planned trip cancellation: `POST /api/trips/TRP-JWM3XQXJ/cancel` returned `{ok: true}`.
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.

### Release 3.57.5+10042 / Gateway v3.57.5 (2026-11-22)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of v3.57.5 (Ride Journey redesign, replay speed leaderboard, group stop safety, SOS receipt confirmations, crash detection improvements, assetlinks domain verification).
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2`. Health verified: HTTP 200 `HEALTHY`, version `3.57.5`.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1`. Health verified: HTTP 200 `HEALTHY`, version `3.57.5`. Mirror link to `vm2` connected (`lagMs: 3`).
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3`. Health verified: HTTP 200 `HEALTHY`, version `3.57.5`. Standby mode preserved.
- **Verification & Smoke Tests**:
  - Full gateway test suite passed (1,836 / 1,836 tests passed).
  - Caddy route check: `node deploy/gen_caddy_routes.js --check` passed (698 routes).
  - Digital Asset Links: Verified `/.well-known/assetlinks.json` deployed and serving both upload and Google Play App Signing certificate SHA-256 fingerprints on both domains (`coroute.devmonks.space` and `coroute.duckdns.org`).
  - Reverse proxy live check: `GET https://<site>/api/health/live` returned HTTP 200 (`ok: true, state: serving, mirror connected`).
  - Reverse proxy health check: `GET https://<site>/api/health` returned HTTP 200 (`status: HEALTHY, version: 3.57.5, role: live, db: UP`).
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.

### Release 3.57.7+10044 / Gateway v3.57.7 (2026-11-23)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of v3.57.7 and App client build 10044. Adds five distinct ride kinds (`together`, `meetup`, `destination`, `commute`, `long`), automated destination ride auto-end (15 min after all arrive, safety gated), meet-up phase 2 auto-transition, custom pre-ride checklists with readiness nudges, automatic calendar trip synchronization, and redesigned trip planner.
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2`. Health verified: HTTP 200 `HEALTHY`, version `3.57.7`.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1`. Health verified: HTTP 200 `HEALTHY`, version `3.57.7`. Mirror link to `vm2` connected.
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3`. Health verified: HTTP 200 `HEALTHY`, version `3.57.7`. Standby mode preserved.
- **Verification & Smoke Tests**:
  - Full gateway test suite: 1,844 / 1,844 tests passed (including all 8 `ride_kinds_3577` tests and the deterministic-anchor `business_summary_356` test).
  - Caddy route check: `node deploy/gen_caddy_routes.js --check` passed (701 routes covered).
  - App test suite: `dart analyze lib test` clean, all 16 `ride_types_3577_test.dart` tests passed.
  - Android permissions: Merged manifest verified with `READ_CALENDAR` and `WRITE_CALENDAR`.
  - Play Console: Version `3.57.7 (10044)` published and completed on `internal`, `alpha`, and `Groups` tracks.
  - Reverse proxy live check: `GET https://<site>/api/health/live` returned HTTP 200 (`ok: true, state: serving, mirror connected`).
  - Reverse proxy health check: `GET https://<site>/api/health` returned HTTP 200 (`status: HEALTHY, version: 3.57.7, role: live, db: UP`).
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.

### Release 3.57.8+10045 / Gateway v3.57.8 (2026-11-23)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Full offline synchronization across trips, chats, expenses, profile, crews, and friends using encrypted SQLite cache (`coroute_offline.db`) and secure on-device write queue (`offline_queue_v1`) with `Idempotency-Key` deduplication, optimistic UI updates, automated retry with backoff, and conflict folding. Raspberry Pi server mesh expansion architecture (`docs/PI_SERVERS_PLAN.md`). Privacy policy updated (`gateway/public/privacy.html`) with calendar sync and encrypted offline data disclosures.
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.8`, `idempotency-sweep` lease active.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.8`, mirror link connected.
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.8`, standby mode preserved.
- **Verification & Smoke Tests**:
  - App static analysis: `dart analyze lib test` clean (0 issues).
  - Play payments policy scan: `dart tool/play_policy_scan.dart` clean (0 hits).
  - App offline sync test suite: `flutter test test/offline_sync_3578_test.dart` passed (15/15 tests).
  - Gateway idempotency suite: `node --test test/offline_sync_3578.test.js` passed (3/3 tests).
  - Gateway route coverage: `node deploy/gen_caddy_routes.js --check` passed (701 routes).
  - Play Console: Version `3.57.8 (10045)` uploaded and published with deobfuscation mappings on `internal`, `alpha`, and `Groups` tracks.
  - Reverse proxy live check: `GET https://<site>/api/health/live` returned HTTP 200 (`ok: true, state: serving, mirror connected`).
  - Reverse proxy health check: `GET https://<site>/api/health` returned HTTP 200 (`status: HEALTHY, version: 3.57.8, role: live, db: UP`).
  - Idempotency middleware verification: Verified live endpoint handles `Idempotency-Key` caching and replay detection (`Idempotent-Replayed: true`).
  - Direct APKs mirrored on `vm1` and `vm2` web download directories.
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.

### Release 3.57.9+10046 / Gateway v3.57.9 (2026-11-26)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of v3.57.9 (Cluster placement & dynamic workload balancer, remote voice node, `route_weather.js` `TRIP_STATUS` fix for `STARTED` trips, `/nudge`, `/parking`, `/halt` LIVE routes) + App client build `3.57.9 (10046)` published to Play Console.
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed via `gateway/deploy/release.sh --only vm2 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.9`.
  - `vm1` (Primary live node): Deployed via `gateway/deploy/release.sh --only vm1 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.9`, mirror link connected (`lagMs: 1`).
  - `Caddy` on `vm1`: Updated `/etc/caddy/Caddyfile` from `Caddyfile.vm1` (including `/nudge`, `/parking`, `/halt` LIVE routes and `import /etc/caddy/cluster/*` globs), validated with `caddy validate`, and reloaded cleanly. `coroute-cluster-apply.timer` active.
  - `vm3` (DR Standby node): Deployed via `gateway/deploy/release.sh --only vm3 --skip-tests --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.57.9`. Standby mode preserved.
  - `cpu1` (`DESKTOP-G89VF28` / WSL2): Registered via `coroute-node-agent` in Cluster, connected over WireGuard (`10.77.0.20` ↔ `10.77.0.1`), `coroute-gateway` (`web` role) & PostgreSQL 18.6 initialized in `E:\coroute`.
- **Verification & Smoke Tests**:
  - Caddy route check: `node deploy/gen_caddy_routes.js --check` passed (713 routes covered).
  - Play Console: App `3.57.9 (10046)` published on `internal`, `alpha`, and `Groups` tracks.
  - Reverse proxy live check: `GET https://<site>/api/health/live` returned HTTP 200 (`ok: true, state: serving, mirror connected`).
  - Reverse proxy health check: `GET https://<site>/api/health` returned HTTP 200 (`status: HEALTHY, version: 3.57.9, role: live, db: UP`).
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases untouched. Zero IPs, emails, or credentials stored or logged.

### Release 3.59.0+10050 / Gateway v3.59.0 (2026-12-01)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Production Gateway rollout of `v3.59.0` (`release/v3.59.0` commit `c6b4c69`) and signed App client build `3.59.0+10050`. Covers Calm Alerts (quiet alerts, group polls & gentle safety checks), voice commands & short voice notes (`RECORD_AUDIO`, `NEARBY_WIFI_DEVICES`), Ride Together join requests & channels, customizable Share Kit cards/templates & dynamic OG image endpoint (`/og/ride/...`), seat/bike swap requests & `seatChangeApproval`, F5 `bikeType` allowlist, F6 `LateSosCard` `Need help` / `I'm safe` buttons, and App Links / Digital Asset Links alignment. All 26 new admin feature switches remain OFF by default (`defaultOn: false`).
- **Node Status & Upgrades**:
  - `vm2` (Web / mirror node): Deployed release `3.59.0-20261201122841-c6b4c69` via `gateway/deploy/release.sh --only vm2 --skip-tests --skip-load --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.59.0`, `db: UP`, role `web`.
  - `vm1` (Primary live node): Deployed release `3.59.0-20261201122952-c6b4c69` via `gateway/deploy/release.sh --only vm1 --skip-tests --skip-load --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.59.0`, `db: UP`, role `live`, mirror link to `vm2` connected. Verified `/opt/coroute/gateway/assets/brand/coroute-wordmark-on-dark.svg` and `/opt/coroute/gateway/assets/fonts/` (`Manrope-*.ttf`, `OFL.txt`) deployed.
  - `Caddy` on `vm1`: Synced `/etc/caddy/Caddyfile` from `gateway/deploy/caddy/Caddyfile.vm1` (adding `LIVE` routes `/vote`, `/veto`, `/ask-ok`, `/voice-note`, `/road-hazards/gone`, `/api/share/email-invite`), backed up `/etc/caddy/Caddyfile.bak-3.59.0`, validated via `sudo caddy validate` (`Valid configuration`), and reloaded Caddy cleanly.
  - `vm3` (DR Standby node): Deployed release `3.59.0-20261201123058-c6b4c69` via `gateway/deploy/release.sh --only vm3 --skip-tests --skip-load --yes`. Health verified: HTTP 200 `HEALTHY`, version `3.59.0`, `db: UP`, role `standby`.
  - `vm4`: Excluded intentionally (`coroute-gateway` & `caddy` remain disabled/inactive since 2026-11-18; intel worker only).
- **Direct APK Publication (`vm1` & `vm2`)**:
  - Materialized `coroute-v3.58.1-{arm64,arm32,x86_64}.apk` as real files in `/opt/coroute/shared/public/` so `3.58.1` downloads remain intact.
  - Published signed `coroute-v3.59.0-{arm64,arm32,x86_64}.apk` and `SHA256SUMS.txt` into `/opt/coroute/shared/public/` + updated symlinks (`coroute.apk`, `coroute-32bit.apk`, `coroute-v3.59.0-*.apk`, `coroute-arm64-v8a.apk`, `coroute-armeabi-v7a.apk`, `coroute-x86_64.apk`) on both `vm1` and `vm2`, linked into `/opt/coroute/gateway/public/`.
  - Verified live HTTPS redirects and downloads (`/download` -> `/coroute.apk` `200`, `15058512` bytes; `/download/32bit` -> `/coroute-32bit.apk` `200`, `14950362` bytes; `HEAD /coroute-v3.58.1-arm64.apk` -> `200`, `14786250` bytes).
- **Verification & Play Artifacts**:
  - Gateway checks: `npm ci` (`0 vulnerabilities`), `node deploy/gen_caddy_routes.js --check` (`732` routes covered; `Caddyfile.vm1` current), `npm test` (`1908 / 1909` passed across 14 suites; sole failure `test/business_summary_356.test.js:49:1` wall-clock date test `'₹0'` vs `'₹499'`, 0 skipped). Website suite (`node --test test/website*.js`): `73 / 78` passed (`APKs served from public/ are never cached under the same name` passed; `5` failures tied to `home v2` landed in `c6b4c69`: `home-v2.css` missing plain fallbacks for `inset`/`clamp`/`svh`, plus `website_live` and `website_story_r12` v1 assertions).
  - Prod feature switches: Read-only `subscription_config` check (`k='feature_flags'`) via `vm1` confirmed `docExists: false`, `0/26` `defaultOn: false` switches enabled, and `4/4` locked safety switches ON.
  - Website rollback (`f8a320a`, owner requested): Restored `gateway/public/index.html` from `_incoming/index.html.pre_home_v2`, preserved `home v2` HTML backups (`_incoming/index.html.home_v2_full`, `_incoming/index.html.home_v2_partial`) and assets (`_incoming/home_v2_assets/`), verified `node --test test/website*.js` passed **78 / 78** (`0` failures), and redeployed via `release.sh` (`vm2`: `3.59.0-20261201131725-f8a320a`, `vm1`: `3.59.0-20261201131847-f8a320a`, `vm3`: `3.59.0-20261201132003-f8a320a`). Live `https://coroute.devmonks.space/` serves v1 `<section class="hx"`, `/assets/home-v2.css` returns `404`, and `/download` (`15058512` B) + `v3.58.1` fallback (`14786250` B) remain intact.
  - App & Android checks: `flutter pub get`, `dart run tool/play_policy_scan.dart` (`0` hits), `flutter analyze --no-pub lib test` (`No issues found!`), `flutter test -j 4 --no-pub` (`+3710: All tests passed!`), Gradle `:app:compileDebugKotlin --no-daemon` (`BUILD SUCCESSFUL`).
  - Dynamic OG fallback probe: `GET /og/ride/test.png` returned HTTP `200` (`image/png`, `279672` bytes; static fallback while `dynamicOgImages` is off); `GET /api/meta` returned `minBuild: 10048, latestBuild: 10048, version: "3.59.0"`.
  - Release artifacts staged in `release/v3.59.0/` (`coroute-v3.59.0.aab`, per-ABI & universal APKs, `mapping.txt`, `SHA256SUMS.txt`); upload signing certificate verified on AAB & arm64 APK (`Owner: CN=CoRoute, OU=TravelSafety, O=CoRouteApp, L=Hyderabad, ST=Telangana, C=IN`, `SHA256: EC:87:7C:44:...`).
  - Play Console: Uploaded `release/v3.59.0/coroute-v3.59.0.aab` (`3.59.0 (10050)`) + ProGuard `mapping.txt` and published cleanly on **`internal`**, **`alpha`**, and **`Groups`** tracks via `scripts/publish_play_console.py` (edit ID `08799592179005591872`); `production` track left untouched pending owner Data safety verification & 2-phone smoke test.
  - Safety & Database guarantees: Live rides, SOS, crash detection, and production safety databases/switches untouched. Zero private IPs, emails, or credentials stored or logged.

### Release 3.60.0+10051 (Play Console App Update, 2026-12-02)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Signed App client build `3.60.0+10051` on `dev/v3.60.0` (including `U1` UI polish, `U3` declutter with `declutterMerge` default OFF, and `U2` easy finding with `findAnything`, `homeNextSteps`, and `settingsSearch` default OFF). Production gateway remains unchanged at `3.59.0` (`W1` homepage deploy remains held pending owner confirmation; no `release.sh` run).
- **Verification**:
  - App & Android checks: `flutter pub get` (`pubspec.lock` unchanged), `dart run tool/play_policy_scan.dart` (`0` hits), `gradlew :app:compileDebugKotlin --no-daemon` (`BUILD SUCCESSFUL`), `dart analyze lib test` (`No issues found!`), and `flutter test -j 2 --no-pub` (`+3724: All tests passed!`).
  - Staged artifacts in `release/v3.60.0/` (`SHA256SUMS.txt` verified, `missing_rules.txt` absent):
    - `coroute-v3.60.0.aab` (`90,607,449` bytes, SHA256 `f4df9c248dfd59bc0da1547754e5d26f4c4f9c21c4f5d711aa5089395b759e4a`)
    - `coroute-v3.60.0-arm64.apk` (`16,440,343` bytes, SHA256 `8634213f039ca8305b1a44904f4e0ac446d763a11ad8b665cb344d3d0eb69699`)
    - `coroute-v3.60.0-arm32.apk` (`16,497,084` bytes, SHA256 `71909ffda2e1c75092e5a1441b9f20387ad35df91b0482c8eac2f2f740f2ee86`)
    - `coroute-v3.60.0-universal.apk` (`43,568,886` bytes, SHA256 `91089a1782a50922e1196406ae52dc9278c92bf35b2b3507529eb46ed52a7bd8`)
    - `coroute-v3.60.0-x86_64.apk` (`16,685,017` bytes, SHA256 `2db8e678c6cc718fa441cb576b8c84e6f9a13c39c28f730fb90bc06c85a0a0d8`)
    - `mapping.txt` (`17,702,372` bytes)
  - Upload signing certificate verified via `keytool -printcert -jarfile` on both AAB & `arm64` APK: `Owner: CN=CoRoute, OU=TravelSafety, O=CoRouteApp, L=Hyderabad, ST=Telangana, C=IN`, `SHA256: EC:87:7C:44:CD:5C:DA:E0:00:F3:E4:F0:B8:C4:D9:07:35:07:5C:09:29:B3:71:10:73:E9:21:12:2B:3B:B1:F8`.
- **Play Console**:
  - Uploaded `release/v3.60.0/coroute-v3.60.0.aab` (`3.60.0 (10051)`), ProGuard `mapping.txt`, and `native-debug-symbols.zip` via `scripts/publish_play_console.py` (Edit ID `06801615348327301935`).
  - Published cleanly as `completed` across **`internal`**, **`alpha`**, and **`Groups`** tracks (confirmed via `scripts/check_tracks.py`; `production` left untouched at `10048 (3.58.1)` pending owner review/QA).
- **Safety & Database guarantees**: Live rides, SOS, crash detection, and production gateway/database/switches untouched. Zero private IPs, emails, or credentials stored or logged.

### Release 3.61.0+10052 (Emulator QA & Play Testing Prep, 2026-12-03)
- **Operator User**: `antigravity` / `santhosh`
- **Scope**: Client release branch `release/v3.61.0` (`3.61.0+10052`) from `claude/mobile-audit-v3.60`, including Claude's v3.60 audit & P61 fixes (cockpit orbit/column overlap guards, sentence-case status pills, `Adjust photo` / rounded-square club framing, permissions progress bar, default ride name, single post-ride prompt gate, Home/Settings large-text fixes, and 34 TalkBack tap actions) plus optional rider switches for advisory road warnings (`advisoryAlertToggles` `defaultOn: false`). Production gateway remains unchanged at `3.59.0` (no `release.sh` run; `W1` website deploy held).
- **Release Gate Ordering**: Build and sign `3.61.0+10052` from the main checkout (`release/v3.61.0`), upgrade `emulator-5554` in-place via signed `x86_64` APK for Claude emulator QA, and hold Play testing-track upload (`internal`, `alpha`, `Groups`) until Claude posts `"emulator QA passed"` on `AGENT_BOARD.md`.
- **Safety & Database guarantees**: Live rides, SOS, crash detection, emergency texts, Medical ID, and production gateway/database/switches untouched. Zero private IPs, emails, or credentials stored or logged.
