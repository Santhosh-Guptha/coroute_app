# CoRoute v3.57.6: ride report and Replay follow the app theme

Owner feedback on 3.57.5:
- The Summary body was forced dark under a light app bar.
- Buttons were amber.
- A white "Ride details" card sat inside the dark body.
- Replay was forced dark.
- The Route tab piled up stop pins.

This round makes every journey screen and Replay use the app theme (light and dark) and its design-kit tokens.

Rules are unchanged: no secrets, no git commands or deploys from cloud forks, and SOS / crash detection / emergency texts / Medical ID / ride lock / lock-screen cockpit are never weakened. Nothing here touches those paths.

## What changed

| Area | Change | Files |
|---|---|---|
| Palette | `JP` is now getters over `AppTheme`. Page = background, cards = surface / surfaceAlt, text = textPrimary / textMuted. Actions = **primary (teal)** with onPrimary ink. Amber is used only as the accent (stops, sunrise, personal best). Text accents go through `JourneyColors.readable()`, which keeps each one ≥ 4.5:1 on the page, cards and inner cards. The type scale matches the app (Manrope 600/700), cards use `Radii.lg`, spacing uses `Space`. `JPShare` keeps the night palette for the exported 9:16 share image only. | journey/journey_palette.dart, journey/journey_story_card.dart |
| journey_colors | Cut down to: route colours, map halo values, the share-image palette, and WCAG helpers (`contrast`, `readable`, `inkOn`). The screen-only colours are gone. | domain/journey/journey_colors.dart |
| Summary | No forced dark body. The hero map uses the theme's tiles with a light tone. The fade blends into the page colour. Start/finish chips sit on cards. Stats are app stat cards. Highlight icons sit on tonal tiles. Earned badges and pills are tonal (accentSoft + readable amber). **Relive the ride = `DsButton` (primary)**. Secondary buttons are outlined in teal, links are teal. | journey/journey_summary_view.dart |
| Hero / stops map | The route gradient is drawn over a dark halo (`JP.mapHalo`), so night blue and day gold both read on light tiles. Start/finish dots are white-ringed. Numbered stop markers use primary. | journey/journey_map.dart |
| Crew / Story / Stops | App bars use the theme. Replay / Play buttons and selected filter chips use primary. Honours and the finish card are tonal. The stops sheet uses a surface card. | journey_crew_screen.dart, journey_story_screen.dart, journey_stops_screen.dart |
| Ride details | A normal app section header (`JourneyHeader`) with the app's own cards on the page. The extra white wrapper is gone. | report/trip_report_screen.dart |
| Replay | `DarkMapScope` removed, so the map uses the theme's tiles. `ReplayPalette` = theme getters: controls, scrubber and speed chips use primary; leader is tonal accent; up/down use success/danger. The phase chip is a theme card with a tinted icon. Rider initials use black or white ink, whichever contrasts more. **The moment toast moved from over the map to above the controls** (same slide/fade, collapses when empty), so it can never cover start markers or riders. Leaderboard slide animations are kept. | report/replay_screen.dart, report/replay_widgets.dart |
| Route tab | Each rider's wait pins are replaced by **numbered stops**. Waits of several riders at the same place and time merge into one stop (`JourneyStops.merge`). On screen, stops that are close together join into one marker ("3-5", `NumberedStopsLayer` / `MarkerClusters`) and split again when you zoom in. Tapping a stop still opens its timeline entry. Rider filters, plan, deviations and "Play the ride" are unchanged. | report/trip_route_map.dart (`numberedWaits`) |
| Rider colours | Light-theme amber rider colour changed from D9822B (2.9:1) to C8701E, so all rider colours are ≥ 3:1 on the page and cards. `TripRouteMap.onColor` now picks black or white by contrast. | core/theme/app_palette.dart |

## Tests
- New: `test/journey_theme_3576_test.dart` (pure). It parses the real light and dark palettes and checks:
  - journey text and accents ≥ 4.5:1;
  - onPrimary on primary ≥ 4.5:1;
  - badge text on accentSoft;
  - rider colours ≥ 3:1 for shapes, ≥ 4.5:1 for initials, all distinct;
  - route colours ≥ 3:1 over the halo.
- Updated: `journey_v365_test` palette test, now limited to the share-image palette.
- Run here (cloud) and passing:
  - `dart analyze lib test` clean
  - journey_theme_3576: 9/9
  - journey_v365: 28/28
  - journey_data_v365: 3/3
  - replay_board_3575: 8/8
  - ride_card_363: 6/6
- Needs `flutter test` on a machine with the SDK (widget tests not runnable here): replay_widgets_3575, post_ride_ui_test (uses the `journey_relive` key, kept on the DsButton), trip_map_test (`onColor` expectations unchanged).

## Device QA (tick in BOTH light and dark theme; Settings → Appearance)
1. Ride report → Summary:
   - The body matches the app bar (no dark slab in light theme).
   - Hero map tiles match the theme, and the route is visible on light tiles (halo).
   - The chips are readable.
2. Summary:
   - "Relive the ride" is the teal primary button.
   - Share / Route / Expenses buttons are outlined; "Review" and "See all" links are teal.
   - No amber filled buttons.
3. Badges and highlights:
   - Earned badges are tonal amber, with readable text in sunlight (light) and at night (dark).
   - "New" pill readable.
4. "Ride details" looks like any other app section (header + cards, no white box inside a dark box).
5. Crew / Story / Route and stops:
   - App bars and backgrounds follow the theme.
   - Selected filter chip is teal.
   - Stops sheet "Play" is teal.
   - Selected stop is highlighted teal.
6. Replay:
   - The map follows the theme (light tiles in light theme).
   - Play button, speed chips and scrubber are teal.
   - The leaderboard leader is tinted amber, and the rows still slide when ranks change.
   - The phase chip is readable.
7. Replay toast: start a replay of a ride with a stop. The banner appears above the play controls, never on the map, and start markers stay visible.
8. Route tab (group ride, 3+ riders, 2+ stops):
   - One numbered marker per stop (not one pin per rider).
   - Zoomed out, close stops show "2-3"; zooming in splits them.
   - Tapping a stop highlights it in the timeline.
   - Rider filters hide that rider's waits.
   - "Play the ride" works.
9. Share image (Share → story card) still uses the night design in both themes.
10. Rider colours: 6+ riders in light theme, all route lines and avatar initials readable (amber rider now darker orange).
11. Regression: SOS, crash detection, lock-screen cockpit untouched. Quick check that the SOS button still shows on the cockpit.
