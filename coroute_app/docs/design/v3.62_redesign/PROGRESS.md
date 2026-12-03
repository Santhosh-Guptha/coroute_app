# v3.62 build progress (pick up here)

Branch `feature/v3.62-redesign` (worktree `mobile-app-audit-optimize-01d5c8`), cut from `release/v3.61.0` at 2542d52. Nothing committed. Before any commit, ask the owner whose identity to use.

## Done (3 Dec 2026)
- **Design canvas.** "CoRoute v3.62 Redesign" : 181 screens on 17 pages, plus the kit. This folder is the only copy (the claude.ai artifact is retired as of 3 Dec at the owner's request); edit the boards here.
- **Owner decisions in the designs:**
  - levels from real riding (6 rider and 6 club levels; clubs also need 90% of rides all home);
  - surprise badges (Common / Rare / Epic / Legendary; unearned show as "???");
  - everyone visible, with per-item privacy (default Club members);
  - club join conditions;
  - reviews of stops and stays.
- **Shared spec:** `CONTRACT_v3.62.md`. The gateway and the app build against it.
- **Board:** AGENT_BOARD.md says Antigravity stays on P62 / 3.61.0 and leaves this branch alone.

## Started on 3 Dec (check their output before trusting it)
1. **Website redesign** in gateway/public: home, a new /rewards page, clubs, leaderboard and rider reviews. Preview script: `gateway/scripts/build_site_preview.js`.
   - Next: publish the preview as a new artifact and WAIT for the owner's approval.
   - Do not deploy.
2. **Gateway contracts:**
   - `src/road_cred.js` and `road_cred_routes.js`;
   - club join rules in crews;
   - reviews v2 in stop_intel / road_and_places;
   - the flags roadCred, ridingPrivacy, clubJoinRules, reviewsV2 and redesignV362 (default OFF while building; ON by default since 3 Dec 2026 on the owner's word, together with declutterMerge, findAnything, homeNextSteps and settingsSearch);
   - route_split, push types, and the tests `test/*_362.test.js`.
3. **App foundation:**
   - pure Dart in `lib/domain/road_cred/` and `lib/domain/places/`;
   - RoadCredService, club join rules and the review service extensions;
   - the flags in FeatureFlagsService and `strings_v362.dart`.

## Status update (end of 3 Dec)
- **Website:** done, and the built preview is in `docs/website_preview_v362/` (the claude.ai artifact is retired as of 3 Dec), waiting for the owner's approval.
  - 82 website tests and 61 page tests pass.
  - Not deployed.
- **App foundation:** done.
  - `dart analyze` is clean, 149 tests pass, and the policy scan reports 0 hits.
  - Open points:
    - push types need adding to `PushRouting.knownTypes` and the native allow lists when the screens exist;
    - the point values on the boards and in the contract differ; the app shows the gateway's values;
    - there is no `GET` endpoint for a club's join rules yet.
- **Gateway contracts:** done.
  - **Tests:** the 27 new tests pass. The full suite ran 1,931 of 1,936; the 5 failures were date, quiet-hour, sleep or CRLF effects, and each one passes when re-run alone or is the known `business_summary_356`. Re-run on a Linux checkout to confirm.
  - **Ride-finish hook:** `timeline.js:1635`, wrapped in try/catch so it never throws. Ride facts are recorded even while `roadCred` is off. Review whether that is OK before shipping.
  - **Push types:** uppercase (`PATCH_EARNED`, `LEVEL_UP`, `AWARD_WON`, `CLUB_ELIGIBLE`). The app must use these names in `PushRouting.knownTypes`.
  - **Contract:** the build notes are in `CONTRACT_v3.62.md`. Five reasons have no caller yet: `helped_rider`, `invite_rode`, `kudos_received`, `vote_award` and `setup_step`.
  - **Next:** reconcile the app foundation's assumed shapes (eligibility keys `badge:<id>`, history cursor, takeback text) with the gateway's build notes.

## Next
- Check the three pieces: `dart analyze lib test`, `flutter test`, `cd gateway && npm test`, and `dart tool/play_policy_scan.dart` (must print 0).
- Build the app screens in waves behind `redesignV362`, one owner per folder:
  1. Rewards, Profile and Settings;
  2. Clubs and Community;
  3. Home, Explore and Trips;
  4. Invites and Share cards;
  5. Reviews and After the ride;
  6. Sign-in and Permissions;
  7. last: the Live ride cockpit, as layout only.

  The Safe_* boards are reference only: SOS, crash and lock-screen code must not change.
- Use another AVD for checks. `emulator-5554` keeps the signed 3.60 app for the 3.61 QA ("check now").
- Record assumed defaults in `DECISIONS.md` and on the board.

## Wave 1 (Rewards) done (4 Dec)
- Built in `lib/presentation/road_cred/`: 16 Road cred screens, Set_Rewards, the "Who sees my riding" rows and the profile strip. The data layer is reconciled with the gateway, and the 4 uppercase push types are routed.
- Checks: analyze is clean and the policy scan reports 0 hits. Re-checked by Claude: `review_v360_a11y_tap_test` and the road_cred tests pass, 88 of 88. The full suite before the a11y fix was 3,971 passed and 1 failed (now fixed).
- Left over:
  - stay review fields (the gateway drops `stay`);
  - a point-values endpoint;
  - recheck;
  - award voting;
  - the second Set_Rewards board;
  - ride titles in history.
- Website v2, using the new app screens, is published at the same preview link and waits for the owner's approval.

## Wave 2 (Clubs and Community) built (4 Dec)
- Built in `lib/presentation/clubs_v362/`, behind `redesignV362`. Join conditions are behind `clubJoinRules`. Club level, points, challenges, awards and boards are behind `roadCred`.
- Entry points are gated, and the old screens' bodies are unchanged:
  - `CrewDetailScreen.open` and `screenFor`;
  - `CommunityPreviewScreen.open`;
  - `FindCommunitiesScreen.open`;
  - `CreateCrewFlow.open`;
  - the Community tab in `rider_home_screen.dart`.
- With `redesignV362` off, the old screens open as before. Tests prove it.
- Screens:
  - the club page with the About, Rides, Members, Chat and Polls tabs;
  - JoinRules, NotYet and AboutRules;
  - EditClub, Eligibility (the condition editor), CreateClub ("Ink your club stamp"), AdjustCover and RuleSheet;
  - Com_Hub, Com_HubCustomise, Com_Find and Com_CreateCrew.
- Pure Dart: `domain/social/community_hub.dart` (hub pins and sections, Find filters, house-rule check, stamp text).
- Hub pins and sections are saved on the phone only (`HubPrefsStore`).
- Small data changes:
  - `CrewDetail.createdAt`;
  - `ClubJoinRulesService.wouldQualify` (read from the PUT answer);
  - `_InvitePicker` and `_SettingsForm` renamed to the public `CrewInvitePicker` and `CrewSettingsForm`, with no logic change.
- Gateway follow-ups. The UI for these is drawn with a "later" note or not drawn, and nothing is stored:
  - per-club look (stamp ink, ring text, accent);
  - cover photo and its crop;
  - house rules, their accept checkbox and "accepted on";
  - pinned chat message;
  - friends riding now;
  - city and sort on `/communities/discover`;
  - eligibility of each join request ("meets 4 of 4");
  - "Rides that close the gap";
  - "Message the admins";
  - a club Road points total;
  - a `GET` endpoint for join rules (the editor reads `rules` from `/eligibility` instead).
- Left for a later wave:
  - the restyle of Com_ChatList, Conversation, Polls (club polls reuse `PollCard`), Channels, Alerts, Friends and ChatMenu;
  - "Open Community on" from HubCustomise;
  - the Share club card button;
  - a full restyle of the ride cards (the Rides tab reuses `CommunityRidesSection`).

## Wave 3 (Home, Explore, New ride, My trips) built (4 Dec)
- Behind `redesignV362` (level chip, next patch and Explore level chip also behind `roadCred`). With the switch off every entry point opens the old screen; tests prove it per entry point.
- Entry points gated:
  - Home tab (`homeTabFor` in `rider_home_screen._rideTab`, no-ride branch only; the cockpit is untouched);
  - Explore tab (`exploreTabFor` in `_body`);
  - the "+" sheet (`QuickActionsSheet.show` → `RideKeySheet`);
  - Plan a trip (`RideKindPickerScreen.open` → one-page `TripPlannerScreen`);
  - `TripPlannedScreen.replace` → `TripCreatedScreen`;
  - build branches (part files) in `MyTripsScreen`, `TripPageScreen`, `TripInvitationScreen`, `TripPlannerScreen`, `CommuteScreen`, `TripChecklistScreen` and `PreRideChecklistSheet` ("Before you ride": layout only, every text word for word, 48 dp Fix buttons, no points).
- New code:
  - pure Dart `domain/home/home_layout_v362.dart`, `domain/trips/trips_v362.dart`, `domain/explore/explore_feed_v362.dart`;
  - `presentation/home_trips_v362/` (`home_v362_screen`, `ride_key_sheet`, `explore_v362_screen`, `trips_v362_screens`, `ht_widgets_v362`);
  - part files `trip_planner_v362`, `my_trips_v362`, `trip_page_v362`, `trip_invitation_v362`, `commute_v362`.
- Home card order / hidden cards and the Explore feed (moods, range, sections) are saved on the phone only.
- Emergency is in the greeting row on every Home state (`home_emergency`, the same `EmergencySosSheet`), full width under the name at large text.
- Gateway gaps (not drawn, nothing stored): open rides near you / packs heading here; route challenges; riders and clubs in Explore search; road type and "how hard" filters; patch per place; point values (+RP on boards); suggest a place (goes to feedback); who-can-join modes and max riders on create; pillion / friend seat; meet at first stop; hand over host; duplicate trip; trip cover / look; commute streak; reminders chosen at create; card-menu extras (remind me later, range km, mute club, weather sticker). "Text a contact on arrival" skipped (safety-adjacent).
- Not routed: Home_RideActive (the shell shows the cockpit during a ride; built and tested via `modeOverride`). Find anything's Explore entry still opens the old Explore. Exp_Destination and Exp_Map reuse `RideDetailScreen` and `ExploreMapScreen` unchanged.
- Tests: `test/presentation/home_trips_v362/` (rules + screens).

## Wave 4 (Invites and Share cards) built (4 Dec)
- Behind `redesignV362` (template locks and the invite points line also behind `roadCred`). With the switch off every entry point opens the old screen; tests prove it per entry point.
- Entry points gated:
  - `TripInviteSheet.show` → Invite_Main (`InviteMainScreen`); Invite_Methods from there;
  - `shareTripInvite` (Share Kit branch) → the card studio with the trip invite templates;
  - `showShareKitSheet` for plannedTrip, clubInvite and rideReport (no ready image) → the card studio. The cockpit live-ride invite, friend invites, badges and the Guardian link (text only) keep the old sheet;
  - `TripCardEditorScreen.open` → the card studio (ride recap templates);
  - `JoinRideSheet` build branch (part `home/join_code_v362.dart`): six code boxes, paste, error card; the same `_join` and every check;
  - `TripInvitationScreen` v3.62 branch re-laid as Invite_Received (privacy line word for word);
  - v3.62 club page: "Share club card" and `ClubActions.invite` → `ClubInviteSheet`; community hub invite row → `ClubInviteCard`;
  - v3.62 trip page pack card: "Who's riding" → Invite_Status.
- New code: pure Dart `domain/invites/invites_v362.dart`, `domain/share/share_v362.dart`; `data/local/share_styles_store.dart`; `presentation/invite_share_v362/` (`invite_screens_v362`, `club_invite_v362`, `share_studio_screen`, `share_cards_v362`, `studio_sources_v362`, `inv_widgets_v362`).
- Cards are Flutter widgets (26 templates) captured with a RepaintBoundary and sent through `ShareKitService.share`. Routes go through `TripCardPrivacy.sanitizeTrail` (500 m trim + private places); "Hide exact start location" is always on and is never part of a saved style. No speed anywhere (no speed stat; titles and captions refuse phone numbers, links and handles).
- Decisions:
  - invite reward uses the gateway value (`invite_rode` 70 RP), not the board's 25; the gateway has no caller for `invite_rode` yet;
  - template locks use the real level / points: Route poster and Sticker bomb at Road captain (level 4), Night ride at 500 RP. The gateway's unlock catalogue (classic, pack, ghats, gold_thread) does not list these: align before turning `roadCred` on;
  - no Climb stat (not tracked); no "Save to phone" (no gallery package); Instagram / WhatsApp buttons use the system share sheet.
- Gateway gaps (not drawn, nothing faked): reminders to riders without an answer and "Nudge the slowpokes" (the nudge endpoint is a checklist nudge for going / maybe only); remove from ride; make lead rider; "Seen" / invited-at times; pillion; invite streak; per-ride "who gets in", link expiry and "make a new code"; join requests for planned trips (only live-ride join approval exists); joiner stats on the knock sheet; crew join code / link; club next ride, city and faces in a crew invite; club style saving, admin lock and logo placement; photos from this ride; QR scanner; climb; club month totals; next club ride on the poster; "Pick any" colour; club on ride recaps; data stickers (ghat survivor, rain rider, first ride with the pack).
- Tests: `test/presentation/invite_share_v362/` (rules + screens), 127 passing. Wide card sizes draw on a canvas at least 540 high (wider, not shorter), so no template overflows in landscape.

## Wave 6 (Sign-in, onboarding, Permissions, Settings and Profile) built (4 Dec)
- Behind `redesignV362` (Start_Points, the level chip in Settings, the profile Road cred strip and the Road points line in the sign-out sheet also behind `roadCred`). Every entry is an early return at the top of the existing `build` (part files share the State), so with the switch off every screen renders its old body unchanged; tests prove it per entry.
- **Layout only.** Sign-in, create account, Google, ride lock, forgot password, the forced password change, `registerRider`, tokens, the permission requests and their order, `_completeGate`, the 2 s re-check, notification prefs, app lock, sign-out and account deletion all run the same code. Safety texts are the existing constants, word for word (`PermissionItem.reason`, `ProfileForm.contactNote`, `SettingsScreen.alwaysOnWith`, `appLockSubtitle`, `SignOutFlow.keepHint`, the Road safety and notification texts); none is in `strings_v362.dart`.
- **Switches before sign-in:** `/features` needs a token, so the signed-out screens (Splash, Welcome, Sign-in) use the saved copy. A fresh install shows the v3.58 screens until the first sign-in; after a sign-out the saved switches apply.
- New code:
  - `presentation/onboarding_settings_v362/`: `os_widgets_v362` (hero with lane marks, step header, section, row, chip, choice tile, Call 112, page), `start_v362_screens` (Splash, Welcome carousel, Points slide, Ready), `settings_v362_screens` (App lock, Appearance & language, Offline maps, Start_Theme), plus the Profile files below;
  - part files: `onboarding/permissions_v362.dart`, `auth/login_v362.dart`, `settings/road_safety_v362.dart`, `settings/notification_settings_v362.dart`;
  - small branches: `splash_screen`, `welcome_screen`, `check_inbox_screen`, `complete_profile_screen`, `settings_screen` (uses the grouped Settings with `v362: true`), `settings_search_body` (hero, rider strip, empty-search line; App lock, Appearance and Offline maps rows open the v3.62 screens), `sign_out_flow` (sheet).
  - strings: the "v3.62 wave 6" blocks (`v362.start.*`, `v362.set.*`, `v362.perm.*`, `v362.pf.*`).

| Board | Screen / class | File |
|---|---|---|
| Start_Splash | `StartSplashV362` (from `SplashScreen.build`) | `onboarding_settings_v362/start_v362_screens.dart` |
| Start_Welcome | `StartWelcomeV362` (from `WelcomeScreen.build`, same `_go`) | same |
| Start_Points | fourth Welcome slide, only with `roadCred` | same |
| Start_SignIn, Start_Dark | `LoginScreen` → `_scaffoldV362` (inside `SecureScreen`) | `auth/login_v362.dart` |
| Start_SignUp, Start_Profile, Start_Bike, Start_Emergency (sign-up) | four steps over the same controllers; last step runs `_handleRegistration` | same |
| Start_Emergency (Google), Start_Profile | `CompleteProfileScreen._buildV362` (same `ProfileForm`) | `auth/complete_profile_screen.dart` |
| Start_Verify | `CheckInboxScreen._buildV362` | `auth/check_inbox_screen.dart` |
| Start_Theme | `StartThemeScreen` (look only) | `onboarding_settings_v362/settings_v362_screens.dart` |
| Start_Ready | `StartReadyScreen` | `onboarding_settings_v362/start_v362_screens.dart` |
| Perm_Welcome, Perm_Location … Perm_Nearby, Perm_Denied, Perm_Done | guided flow in `PermissionsScreen` (not the gate): `PermWelcomeV362`, `PermStepV362`, `PermOutcomeV362`, `PermDoneV362` | `onboarding/permissions_v362.dart` |
| Perm_ListLater | the gate before a ride: `PermListHeroV362` over the same `PermissionRow`s, Allow all needed and Continue | same |
| Set_Home, Set_Search, Set_Dark | `SettingsSearchBody(v362: true)` | `settings/settings_search_body.dart` |
| Set_Account | `SignOutFlow._askV362` (sheet); delete account unchanged | `account/sign_out_flow.dart` |
| Set_AppLock | `SetAppLockV362Screen` | `onboarding_settings_v362/settings_v362_screens.dart` |
| Set_LanguageUnits | `SetLanguageV362Screen` (look and language) | same |
| Set_Notifications | `NotificationSettingsScreen._buildV362` | `settings/notification_settings_v362.dart` |
| Set_OfflineMaps | `SetOfflineMapsV362Screen` | `onboarding_settings_v362/settings_v362_screens.dart` |
| Set_Privacy | `PrivacyZonesScreen` as is (wave 1 riding rows), and Profile_Privacy below | — |
| Set_RideSafety | `RoadSafetyScreen._buildV362` | `settings/road_safety_v362.dart` |
| Set_Devices | not built (gap) | — |
| Profile_Main | `AccountScreen` v3.62 branch (rider card, Miles in the bank, wave 1 strip, safety row as before) | `account/account_v362.dart`, `onboarding_settings_v362/profile_widgets_v362.dart` |
| Profile_Badges | `RewPatchesScreen` (wave 1, reused) | — |
| Profile_EditInPlace | `MyProfileScreen` v3.62 branch | `social/profile_edit_v362.dart` |
| Profile_Garage | `GarageScreen` v3.62 branch (header and cards) | `garage/garage_v362.dart` |
| Profile_Privacy | `ProfilePrivacyV362Screen` (reuses `RidingPrivacyRows`, all four audiences) | `onboarding_settings_v362/profile_privacy_v362_screen.dart` |
| Profile_PublicView | `RiderProfileScreen` v3.62 branch | `social/rider_profile_v362.dart` |
| Profile_Rides | `TripHistoryScreen` v3.62 branch + pure filters | `rider/trip_history_v362.dart`, `domain/profile/ride_log_v362.dart` |
| Profile_Score | `RiderScoreScreen` v3.62 branch | `score/rider_score_v362.dart` |
| Profile_Dark | theme tokens only; dark rows of the tests | — |

- **Safety kept:** the Set_RideSafety screen uses the same switches and keys (consent, solo timer chips, `RoadAdvisorySwitches` only while `advisoryAlertToggles` is on, private places, road data); no whole-row toggles were added, no reset or bulk off. Notifications keep Safety alerts locked on. App lock keeps the same switch, delay choices and error message; the locked screen (`app_lock_gate`) and the lock-screen cockpit are untouched. Sign-out keeps "Keep emergency info on this phone" on by default. The sign-up emergency step shows `ProfileForm.contactNote` word for word; Medical ID stays in `ProfileForm`, unchanged.
- **Gateway / app gaps (not drawn, nothing faked):**
  - Set_Devices: no devices screen or service (airbag vest, helmet remote, watch pairing) exists outside the cockpit pill;
  - text size and units (km / mi, 12 / 24 h), the app accent colour and cockpit themes (Start_Theme, Set_LanguageUnits);
  - per-kind Sound / Silent / Off for notifications (the gateway stores on / off);
  - offline map storage used and the list of saved trip maps (no screen reads them);
  - at sign-up: home town, bike make / model / colour / fuel / tank / mileage and medical info (`registerRider` takes none of them; medical info is set in the safety details after sign-in); the board's eight bike types (the gateway stores the six existing vehicle-type strings);
  - "+N RP" for setup steps (`setup_step` has no caller) and the "Rookie patch n/5" chips;
  - Profile: card number, home base, "About you", per-field "On my card" audiences, "Who can invite me to a trip", the Club filter, pick dates, rename / delete / share from the ride log;
  - "Send link" on the Verify board's later e-mail banner is the existing `EmailVerifyBanner` (not restyled), and the ride-lock dialog keeps its v3.57 look (security flow, left as is).
- **Decisions for the owner:**
  1. **Start_Ready is the one flow change:** it shows after a new account signs in (create account signed in at once, or a first Google sign-in finished its safety details), never for admins and after any forced password change; "Go to Home" (and Back) replaces it with Home, as before.
  2. Create account is four steps (rider ID, who's riding, bike, safety) instead of the board's five; Theme is offered from Ready, not as step 5. Only the last button sends; on an error the step that owns the field opens with the same text.
  3. The guided permissions flow is for Settings › Permissions and Ready; the gate before a ride keeps the list (Perm_ListLater). Steps follow PermissionsService's order (location service, location, background, notifications, background restriction, battery, microphone, nearby devices, texts, lock-screen alarm), not the board's numbering. "Open settings" opens CoRoute's app settings.
  4. Start_Points uses the gateway's values (`ride_finished` +50 ...) and leaves out "Smooth, steady riding" (no such reason; riding style never earns points).
  5. With `redesignV362` on, Settings uses the grouped, searchable layout even while `settingsSearch` is off.
  6. Profile: the ride log opens on "All time" (not "Last 30 days", so older rides never open an empty log); a pillion's card shows "Rides as: Pillion" and no Iron horse; "Edit card" opens `MyProfileScreen` (now the EditInPlace layout), or `EditProfileScreen` without a social profile; the public stats, discoverable and leaderboard switches also show on the new Privacy screen (same keys and calls); `TripHistoryScreen` is also the Trips tab, so that tab shows the v3.62 ride log while the switch is on; the board's separate Medical ID and emergency contact rows stay one row with its exact words.
- Tests: `test/presentation/onboarding_settings_v362/start_perm_settings_v362_test.dart` and `profile_v362_test.dart`.

## Wave 7 (Live ride, layout and look only) built (4 Dec)
- Behind `redesignV362`. With it off, every cockpit file draws exactly as before; each change is a switch branch at one call site, and the new look lives in `lib/presentation/ride_v362/` (`ride_v362_kit`, `ride_alerts_v362`, `ride_sheets_v362`) and pure Dart `lib/domain/ride/ride_v362.dart`. Strings: the "v3.62 wave 7" block in `strings_v362.dart` (titles only; SOS, end, leave and offline lines stay word for word in code).
- **Not touched (safety):** the SOS layer (`RideSosButton`, its placement, `sosSize`, `sheetMax`, the Orbit clearance), `HudControlColumn` and the v3.61 overlap guards, `_slots` / auto-dismiss / tap gates, `MissingRiderCard`, `IncidentBanner`, calm alert cards, `RideAlert`, `HazardBanner` (another group's accident), the siren / remote / pulse / airbag pills, the talk bar, the lock-screen cockpit, the AOD, every Safe_* screen, ConvoyService, alerts, speech, GPS and crash code.

| Board | Built as | Where |
|---|---|---|
| Ride_Cockpit | top card: 52 dp turn tile, 26 sp distance, road on its own line, amber flag (same keys, taps, TalkBack label) | `rider/hud/hud_top.dart` `HudCombinedBar` |
| Ride_Pills | status pills in moods (amber = look, neutral), at least the old 36 dp | `HudStatusChip` → `RidePillV362` |
| Ride_Layout | "Cockpit layout" sheet: the existing thumb-side setting with a live preview; opened from quick settings under "Controls side" | `ride_sheets_v362.dart`, `glove_quick_settings_modal.dart` |
| Ride_Pack | "Round up the pack" head; LEAD / SWEEPER caps tags; amber row for a rider who needs a look | cockpit `_sheetBody`, `hud_sheet_parts.dart` `HudRiderRow` |
| Ride_Alerts | SEPARATED / STOPPED (non-critical) as a card with kicker and initials; same tier colours, 2 dp border, words, action, dismiss | cockpit top slot → `RidePackAlertV362` |
| Ride_Hazard | road hazard pill with big distance digits; same severity colours, border, "Fixed?" and TalkBack label | `road_hazard_hud_pill.dart` |
| Ride_Messages | compact "Ride chat / Shout to the pack" head (the sheet height is fixed; the existing moving hint stays) | `messages_sheet.dart` |
| Ride_RiderMenu | "Tap a rider" kicker, caps LEAD tag | `rider_card_sheet.dart` |
| Ride_Stops | "Pit stop / Fuel, chai, repeat" head on the fuel sheet | `fuel_sheet.dart` |
| Ride_GroupSettings | "Pack rules" head, card blocks | `group_settings_sheet.dart` |
| Ride_Offline | the offline sheet as two cards (still working / back when signal returns), lines word for word, "Nearby link: n riders in range" from the mesh peer count | cockpit `_showOfflineExplainer` |
| Ride_EndRide | "End ride?" and "Leave ride?" as sheets (same words; amber End, teal Keep riding); the open-SOS guard still runs first, the offline path is unchanged | cockpit `_endRide`, `_leaveRide` |

- **Gaps (data the app or gateway does not have; not drawn):** per-rider "Talking / Muted" on the pack ladder head line; Lead-to-Sweeper spread in the pack head; "Reported by 3 riders · 2 h ago · keep left" age and lane hint on hazards; ride chat quick-reply "Sent:" echo; stop reasons "Charge" / "Photo stop" as pit-stop chips on the fuel sheet; "2 waiting" counts per kind in the offline sheet; "3 in range · 2 out of range" (only the in-range count exists); remote / watch "linked" pills as fine (green) moods (no "good" state is reported to the HUD).
- **Owner decisions (not built):**
  - the board's full-width 72 dp SOS dock with End ride beside it, and the 5-button right column: they move SOS and the v3.61 overlap guards, so they need their own safety review;
  - the pack strip ("PACK OF 6 · Tight-ish") on the map: it would move the top cards and the alert stacking;
  - the "+2" pill folding (it would hide amber warnings such as GPS or offline), the pill picker, card order and cockpit themes in Cockpit layout;
  - a second "Send SOS" on the missing-rider card or the offline dock: the cockpit keeps exactly one SOS path (the missing-rider card already has its own hold button);
  - every "+N RP", patch line, "You have 940 RP" and "Unlocked" on the live ride: left out (no points on the cockpit); the post-ride summary is wave 5;
  - the board's big right-aligned km/h per rider on the pack list: speed stays the small secondary text it was (never a ranking).
- **Note:** `RideSosButton`'s doc comment and the Orbit `onSosTap` comment say 1.5 s; the hold is `RideThresholds.sosHold` = 3 s (a test pins it). Comments left as they are (cockpit SOS code untouched).
- **Tests:** `test/presentation/ride_v362/` (109: every re-skinned piece light / dark x 1.0 / 1.3 x switch off / on; SOS on, hit-testable and the same rect and 68 dp size with the switch on as off in five cockpit states x scale x theme; another rider's SOS still shows; the 3 s hold). With the existing cockpit, live-ride, safety and a11y files: 324 passed, 1 failed (`v362_strings_flags_offline_test`: wave 6's key `v362.set.notif.kicker` matches the "no safety keys" rule; not a wave 7 file). Not covered by a widget test: SOS under the Ride AOD (unchanged code, Offstage at HEAD). `dart analyze lib test`: no issues. Policy scan: 0 hits.
