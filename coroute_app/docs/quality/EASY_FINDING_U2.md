# U2 — Easy Finding Report
Branch: `dev/v3.60.0` | Flags: `findAnything`, `homeNextSteps`, `settingsSearch` (all `defaultOn: false` in `gateway/src/feature_flags.js` and `FeatureFlagsService.defaultOffIds`)

## 1. Delivered Features & Entry Points

### A. Find anything (`findAnything`, `defaultOn: false`)
- **Pure Search Engine (`lib/domain/finding/find_anything_index.dart`)**:
  - `FindAnythingIndex` indexes all entries in memory with synonym expansion (`FindSynonymTable`) covering plain-language terms: `blood` / `allergy` → Medical ID & Emergency contact; `family` / `parents` → Guardian & Emergency contact; `intercom` / `walkie` → Talk & voice settings; `offline` / `no signal` / `dead zone` → Offline maps & Data saver; `fuel` / `petrol` → Fuel range; `crash` / `fall` / `sos` → Crash detection & Emergency SOS; `helmet` / `earbuds` → Voice settings & Headset PTT; plus appearance, language, garage, GPX/replay, weather, score, privacy, and checklists.
  - Ranks exact title > prefix > word prefix > multi-word > title substring > keyword > synonym > breadcrumb/subtitle, preferring direct settings/actions over informational feature entries on ties. Evaluates full catalogs + 40 extra local trips in **< 50 ms**.
  - `FindAnythingTracker` stores up to **5** recent tapped item IDs locally (`coroute_find_recent_ids_v1`) and shows **6** safety-first popular entries (`action:sos` first) when the search bar is empty.
  - **Analytics privacy**: records only the constant `'searchUsed'` count (`coroute_find_search_used_count_v1` / `FindAnythingTracker.onEvent`); raw typed query strings are never logged, stored in analytics, or transmitted.
- **UI & Deep Links (`lib/presentation/finding/find_anything_catalog.dart`, `find_anything_screen.dart`, `highlight_pulse.dart`)**:
  - Result cards show icon, title, 1-line summary, and location breadcrumb (e.g., `Settings > Safety`, `Features > Safety`, `Actions > Safety`, `Trips > History`).
  - No-match state (`Nothing for "<query>"`) links to `FeaturesGuideScreen` and pre-filled `SendFeedbackScreen(initialMessage: 'Could not find: "<query>"')` (`rate_and_feedback.dart`).
  - Deep links push onto the Navigator stack so Back returns cleanly to the caller, and `HighlightPulse` applies a 2-second highlight outline (honoring `MediaQuery.disableAnimationsOf(context)` reduced motion).
  - Entry points: top search bar on `HomeScreen` (`home_find_anything_bar`) plus Find icon buttons on `ExploreScreen`, `CommunityScreen`, `PeopleScreen`, and `SettingsScreen`.

### B. Home "Next steps" (`homeNextSteps`, `defaultOn: false`)
- **`HomeNextStepsCard` (`lib/presentation/home/home_next_steps_card.dart`)**:
  - Placed near top of `HomeScreen`, rendered only when `homeNextSteps` is ON and no ride is active (`convoy?.activeGroupId == null`).
  - Displays **at most 3** unfinished phone-state setup items (missing emergency/guardian contact, Medical ID, safety permissions, planned ride missing offline map, garage bike, or fuel range) with a 1-tap fix button and persistent **Hide** button (`SharedPreferences` key `coroute_home_next_steps_hidden_v1`).
  - Stacks title + actions vertically when `textScale >= 1.5` so narrow screens (`360px`) at `2.0x` font scale remain completely readable with zero truncation/overflow.

### C. Grouped & Searchable Settings (`settingsSearch`, `defaultOn: false`)
- **`SettingsSearchBody` (`lib/presentation/settings/settings_search_body.dart`)**:
  - Live pinned search bar using `FindSynonymTable` synonyms, plus Find anything shortcut when `findAnything` is ON.
  - Pinned sticky section headers (`StickySectionDelegate` inside `SliverMainAxisGroup`) in canonical order: **Safety**, **Riding**, **Talk & voice**, **Maps & offline**, **Notifications**, **Account & privacy**, **Plan**, **Help**.
  - Concise titles, 1-line current values, **Changed by you** pill when customized from defaults, auto-scroll + `HighlightPulse` from deep links, and **Reset this section** on safe non-safety sections (**Riding**, **Talk & voice**, **Maps & offline**, **Account & privacy**) — never shown on **Safety**.

### D. Always-On Finding Improvements (Section 4)
- **Bottom Nav Long-Press (`coroute_nav_bar.dart`, `rider_home_screen.dart`)**: `CoRouteNavBar` adds `onPlusLongPress` + tooltip (`Quick actions · Long-press anytime`) on `nav_plus` opening `QuickActionsSheet` while keeping single-tap behavior unchanged.
- **Sticky Headers, Section Index & Empty-State Actions**:
  - `StickySectionDelegate` (`lib/core/ui/sticky_section_header.dart`) + `SliverMainAxisGroup` added to `FeaturesGuideScreen` (with `All` + group filter index chips, `HighlightPulse`, and `Clear search` CTA), `MyTripsScreen` (`This week` / `Later` + `Plan a trip` CTA), and `TripHistoryScreen` (`MMMM yyyy` sticky month headers).
  - `LeaderboardScreen` empty rows state adds a **Start a ride** next-action button.

---

## 2. Screenshot Verification (`docs/quality/u2_shots/`)

| Screen / State | Size & Scale | PNG | Visual Check Result |
| --- | --- | --- | --- |
| Find anything (empty / popular) | `393x852` Light | [find_anything_popular_light.png](u2_shots/find_anything_popular_light.png) | Crisp 6-item safety-first list, search input, Back button, zero overlap. |
| Find anything (synonym `'blood'`) | `393x852` Dark | [find_anything_results_dark.png](u2_shots/find_anything_results_dark.png) | Exact `Settings > Safety`, `Actions > Safety`, and `Features > Safety` breadcrumbs in dark palette. |
| Find anything (no results) | `393x852` Light | [find_anything_empty_light.png](u2_shots/find_anything_empty_light.png) | Clean `Nothing for "nonexistent_gizmo"` empty state with `Features guide` & `Send feedback` CTAs. |
| Home Next steps card (`2.0x`) | `360x640` Light (`2.0x`) | [home_next_steps_s2.png](u2_shots/home_next_steps_s2.png) | Responsive stacked rows keep full setup titles, subtitles, `Hide`, and fix CTAs readable at `2.0x`. |
| Grouped Settings + badges | `393x852` Light | [settings_search_grouped_light.png](u2_shots/settings_search_grouped_light.png) | Pinned search bar, `SliverMainAxisGroup` sticky sections, `HighlightPulse`, `Changed by you`, `Reset this section`, `Wrap` language row without overflow. |
| Settings at narrow `2.0x` scale | `360x640` Dark (`2.0x`) | [settings_search_s2_dark.png](u2_shots/settings_search_s2_dark.png) | Zero clipping or overflow under dark theme at `2.0x` scale; Safety section has no Reset link. |

---

## 3. Verification Results (Latest Runs on `dev/v3.60.0`)
- `node --test gateway/test/feature_flags_355.test.js`: **8/8 passed**
- `dart run tool/play_policy_scan.dart`: **0 hits**
- `dart analyze lib test`: **No issues found!**
- `flutter test --no-pub test/u2_finding_test.dart`: **8/8 passed**
- `flutter test --no-pub test/u2_finding_test.dart test/features_guide_screen_test.dart test/feature_flags_test.dart test/ui_audit_batch5_test.dart test/ui10_home_sections_test.dart test/voice_commands_ui_test.dart`: **39/39 passed** (post unused-import lint cleanup)
- `flutter test -j 2 --no-pub` (full repository suite, prior to final unused-import/doc lint cleanup): **3724 / 3724 passed (0 failures)**
