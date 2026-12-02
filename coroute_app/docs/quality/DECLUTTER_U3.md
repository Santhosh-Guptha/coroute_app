# U3 — Remove Duplicates & Declutter Report
Branch: `dev/v3.60.0` | Flag: `declutterMerge` (`defaultOn: false` in `gateway/src/feature_flags.js` and `FeatureFlagsService.defaultOffIds`)

## 1. Screen & Button Count Summary (Before vs After)

| Area | Before U3 (`declutterMerge` OFF / legacy) | After U3 (`declutterMerge` ON) | Net Reduction | Where Riders Find It |
| --- | --- | --- | --- | --- |
| Route Replay flows | 2 screens (`ReplayScreen` + `RideReplayScreen`), 2 Replay buttons on `TripReportScreen` (AppBar + Route tab) | **1 unified `ReplayScreen`**, **1** Replay trigger on `TripReportScreen` | `-1` screen, `-1` duplicate AppBar button | `TripReportScreen` → **Replay**, or Route tab |
| Pre-ride Checklist flows | 3 entry surfaces (`PreRideChecklistSheet`, `PreRideChecklistScreen`, `TripChecklistView` in `TripPageScreen`) | **1 unified `PreRideChecklistScreen`** (`beforeRide` bottom bar + `tripId` host edit link + legacy store migration) | `-2` competing checklist UIs when enabled | Start Ride gate, Account / Ride prep card, `TripPageScreen` host/rider cards |
| Pre-ride Safety / Compatibility | 3 tall warning blocks in `_PreRideCompatibilitySheet` duplicating `PreRidePhoneCheckScreen` | **1 compact `Safety health` summary card** (`Key('compat_compact_status')`) linking directly to `PreRidePhoneCheckScreen` | `-2` duplicate warning panels in start gate | Start Ride gate → **Safety health** button |
| Trip Planned confirmation | Separate intermediate `TripPlannedScreen` interstitial | **0 intermediate screens**; one-time dismissible `trip_planned_banner` inside `TripPageScreen` | `-1` post-plan interstitial hop | `TripPlannerScreen` → **Plan trip** lands directly on `TripPageScreen` |
| Journey Stops & Story | 2 separate buttons & routes (`Stops` → `JourneyStopsScreen`, `Ride story` → `JourneyStoryScreen`) | **1 combined `JourneyDetailsScreen`** with tabs (**Route & stops**, **Story**); single **Ride story** entry on `TripReportScreen` | `-1` report entry button, `-1` separate navigation hop | `TripReportScreen` Highlights → **Ride story** |
| Explore Map | Full-screen `ExploreMapScreen` push alongside `_MapStrip` teaser | **Inline expandable map** (`Key('explore_map_expanded')`) directly inside `ExploreScreen` | `-1` full-screen route push | `ExploreScreen` → tap map strip → **Close map** |
| Account Emergency & Medical ID | `profile_account` row + separate `profile_emergency` row (redundant once configured) | Folded into `profile_account` summary subtitle when both Emergency Contact & Medical ID are configured (always stays visible when missing) | `-1` Account row when complete | `AccountScreen` → Account & emergency row (and Home Safety strip / Settings) |
| Admin Refresh & Disabled Feature Rows | Redundant **Refresh analytics** body button (`FeatureAnalyticsView`), lists without pull-to-refresh (`admin_crews`, `admin_diag_logs`, `admin_plan_features`), disabled/gray `FeatureOffNote` controls (`group_settings_sheet`, `rider_card_sheet`) | Pull-to-refresh on admin lists, **Refresh analytics** body button removed, disabled admin-off rows omitted cleanly | `-1` body button + disabled clutter rows removed | Admin screens (`AppRefresh` pull-down) |
| Dead / Unreferenced UI Files | 4 unreferenced widget/screen files (`ride_replay_screen.dart`, `map_orientation_button.dart`, `crash_learning_row.dart`, `push_notifications_tile.dart`) | **Deleted** (0 references in `lib/` or `test/`) | `-4` orphaned UI files (`-3` extra dead components + `-1` duplicate screen) | N/A (removed) |

---

## 2. Detailed A / B / C Decisions (Keep / Remove / Merge Rationale)

### Section A — Heavy Duplicates Consolidated
1. **Replay Consolidation (`ReplayScreen`)** — *Merge + Remove*:
   - **Decision**: Kept `ReplayScreen` (`lib/presentation/report/replay_screen.dart`) and upgraded it with optional local `trackpoints`, `waypoints`, `bike`, and `breaks` support so offline/solo trips convert locally without needing a gateway fetch first; moved `ReplayTelemetryPill` (`speedKmh`, `elevationM`) and elevation profile curve (`elevationStrip` in `ReplayStripPainter`, `replay_widgets.dart`) into `ReplayScreen`; added AppBar `replay_share_gpx` opening `TacticalRideShareCard` + `GpxService.shareGpxFile`.
   - **Removed**: Deleted `lib/presentation/rider/ride_replay_screen.dart` and migrated `test/ui_audit_batch5_test.dart` (`SCR-090`) directly to `ReplayScreen`.
   - **TripReportScreen (`declutterMerge`)**: Gated the duplicate AppBar `'report_replay_appbar'` icon and Route-tab `_playButton()` behind `!context.featureOn('declutterMerge')` so riders see one clear Replay path.
   - **Why**: Preserves group scrubber telemetry, speed/elevation HUD, offline fallback, and GPX share in a single canonical Replay destination without breaking solo `onRelive`.

2. **Pre-Ride Checklist Consolidation (`PreRideChecklistScreen`)** — *Merge behind flag*:
   - **Decision**: Enhanced `PreRideChecklistScreen` (`lib/presentation/checklist/pre_ride_checklist_screen.dart`) to accept `tripId`, `beforeRide`, and `initialAutoChecks`. Automatically ticks `'contacts'` and `'medical'` from `AuthService`, migrates legacy `ChecklistStore('')` ticks into `userKey` once (and syncs matching `TripPlansService` checklist items), shows trip readiness & host **Edit trip list** link to `TripChecklistEditScreen` when `tripId != null`, and pins a `Material` bottom bar with **Do not show for 24 hours** and **Start the ride** (`Key('checklist_start_ride')`) when `beforeRide == true`.
   - **Delegation (`declutterMerge`)**: `PreRideChecklistSheet.show` (`pre_ride_checklist_sheet.dart`) and `TripPageScreen` host/rider checklist cards open `PreRideChecklistScreen` when `declutterMerge` is ON, while preserving the legacy `PreRideChecklistSheet` when `declutterMerge` is OFF.
   - **Why**: Eliminates 3 drifting checklist implementations while preserving backward compatibility for legacy stores and offline readiness tests.

3. **Pre-Ride Compatibility / Safety Health Consolidation** — *Merge behind flag*:
   - **Decision**: When `declutterMerge` is ON, `PreRideCompatGate.ensure` (`pre_ride_compat_gate.dart`) renders a single compact **Safety health** bottom sheet (`Key('compat_compact_status')`) linking straight to `PreRidePhoneCheckScreen.open(context)` alongside **Continue anyway** and **Cancel**, while preserving hard-block enforcement and keeping the full legacy `_PreRideCompatibilitySheet` when `declutterMerge` is OFF.
   - **Why**: Avoids reading 3 dense red/amber warning boxes that duplicated `PreRidePhoneCheckScreen` step-by-step checks.

### Section B — Smaller Screen Merges & De-duplication
4. **Trip Planned Interstitial → `TripPageScreen` Banner**:
   - **Decision**: `TripPlannerScreen` pushes `TripPageScreen.route(convoy.groupId, justPlanned: true)` instead of `TripPlannedScreen` when `declutterMerge` is ON; `TripPageScreen` displays a one-time dismissible confirmation card (`Key('trip_planned_banner')`) and fixes `_gridButton` layout overflow (`ConstrainedBox(minHeight: 48)` + `FittedBox.scaleDown`).
5. **Journey Stops + Story → `JourneyDetailsScreen`**:
   - **Decision**: Created tabbed `JourneyDetailsScreen` (`lib/presentation/journey/journey_details_screen.dart`) hosting embedded `JourneyStopsScreen` (**Route & stops**) and `JourneyStoryScreen` (**Story**); wired via `TripReportScreen` under a single **Ride story** action when `declutterMerge` is ON.
6. **Explore Map Strip → Inline Map Expand**:
   - **Decision**: Clicking `_MapStrip` inside `ExploreScreen` toggles an inline map view (`Key('explore_map_expanded')`) with interactive pins and **Close map** when `declutterMerge` is ON (pushing `ExploreMapScreen` when OFF).
7. **Account Emergency & Medical Summary Folding**:
   - **Decision**: In `AccountScreen`, when `declutterMerge` is ON and both Emergency Contact and Medical ID are already configured, their status folds into the `profile_account` subtitle and the duplicate `profile_emergency` row is hidden; whenever either is missing (or `declutterMerge` is OFF), `profile_emergency` stays prominently visible so safety onboarding is never obscured.

### Section C — Cleanups, Admin Refresh & Dead Code Removal
8. **Admin Lists Pull-to-Refresh & Button Removal**:
   - Wrapped `admin_crews_screen.dart`, `admin_diag_logs_screen.dart`, and `admin_plan_features_screen.dart` in `AppRefresh` (`AlwaysScrollableScrollPhysics`), and removed the redundant **Refresh analytics** body button in `feature_analytics_view.dart` (already pull-to-refresh enabled).
9. **Hidden Disabled Flag Rows**:
   - Omitted disabled `FeatureOffNote` / inactive controls in `group_settings_sheet.dart` (`guardianLink`, `rideRoles`, `autoRoles`) and `rider_card_sheet.dart` rather than showing gray placeholder text. (`voice_settings_offline_info` in `voice_settings_screen.dart` is intentionally kept per active test contract `voice_commands_ui_test.dart`.)
10. **Deleted Dead Unreferenced Files**:
   - Removed `lib/presentation/rider/ride_replay_screen.dart`, `lib/presentation/rider/map/map_orientation_button.dart`, `lib/presentation/safety/crash_learning_row.dart`, and `lib/presentation/settings/push_notifications_tile.dart` after verifying 0 callers across `lib/` and `test/`.

---

## 3. Safety & Compatibility Invariants Verified
- **Safety never weakened or hidden**: `SOS`, `Emergency` (`HomeScreen` + `QuickActionsSheet`), crash detection, emergency SMS, Medical ID (`EditProfileScreen`, Home safety strip, `SettingsScreen`), ride lock, and lock-screen cockpit remain intact and unaltered.
- **Instant safe rollback**: `declutterMerge` defaults to `false` on both Gateway (`gateway/src/feature_flags.js`) and Flutter (`FeatureFlagsService.defaultOffIds`).

---

## 4. Before / After Visual Comparison (`u3_shots/`)

| Flow / Surface | Before PNG | After PNG | Visual Change Observed |
| --- | --- | --- | --- |
| Route Replay (`SCR-090`) | [before_ride_replay.png](u3_shots/before_ride_replay.png) | [after_replay_unified.png](u3_shots/after_replay_unified.png) | Unified `ReplayScreen` combines telemetry HUD (`62 km/h`, `920 m`), elevation curve scrubber, and AppBar Share Card / Export GPX button in one dark cockpit-matching screen. |
| Trip Report AppBar & Journey entry | [before_trip_report.png](u3_shots/before_trip_report.png) | [after_trip_report.png](u3_shots/after_trip_report.png) | Removes duplicate AppBar Replay icon (5 → 4 icons) and merges `Stops` + `Story` entry into a single **Ride story** trigger. |
| Trip Planned confirmation | [before_trip_planned.png](u3_shots/before_trip_planned.png) | [after_trip_page_banner.png](u3_shots/after_trip_page_banner.png) | Eliminates separate interstitial; displays one-time dismissible confirmation banner atop `TripPageScreen`. |
| Pre-ride Checklist | [before_checklist_sheet.png](u3_shots/before_checklist_sheet.png) | [after_checklist_unified.png](u3_shots/after_checklist_unified.png) | Single `PreRideChecklistScreen` with auto-ticked safety checks, **Do not show for 24 hours**, and pinned **Start the ride** CTA (`Material`-backed, zero overflow). |
| Pre-ride Compatibility / Safety Health | [before_compat_gate.png](u3_shots/before_compat_gate.png) | [after_compat_gate.png](u3_shots/after_compat_gate.png) | Replaces 3 tall stacked warning cards with 1 concise **Safety health** summary card linking to `PreRidePhoneCheckScreen` + **Continue anyway** / **Cancel**. |

---

## 5. Verification Results (Latest Runs on Branch `dev/v3.60.0`)
- `node --test gateway/test/feature_flags_355.test.js`: **8/8 passed**
- `dart run tool/play_policy_scan.dart`: **0 hits**
- `flutter_dart-mcp-server analyze_files` (`lib`, `test`): **No errors**
- `flutter test --no-pub test/u3_declutter_test.dart`: **4/4 passed**
- `flutter test --no-pub test/feature_flags_test.dart test/ui_audit_batch5_test.dart test/device_compatibility_365_test.dart test/mobile_readiness_fixes_test.dart test/ui10_home_sections_test.dart test/post_ride_ui_test.dart test/ride_types_3577_test.dart`: **57/57 passed**
- `flutter test -j 2 --no-pub` (full suite): **3716 / 3716 passed (0 failures)**
