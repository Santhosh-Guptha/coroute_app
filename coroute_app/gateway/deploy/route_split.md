# Route split: LIVE (VM1) vs WEB (VM2)

Audited from the routes the gateway really serves (round 6: the check walks the booted express app, every router
and mount prefix included, not a text scan of `src/`). Source of truth for the VM1 Caddy matcher:

    node deploy/gen_caddy_routes.js            # rewrites the GENERATED block in deploy/caddy/Caddyfile.vm1
    node deploy/gen_caddy_routes.js --check    # exit 1 if a served route is in neither list, or the Caddyfile block is stale
    node deploy/gen_caddy_routes.js --list     # every served route with its class and the row that matched

The check is STRICT: `deploy/release.sh` stops on an unclassified route (`--skip-route-check` is the explicit,
logged escape), and `test/route_split_356.test.js` fails in `npm test`. A new route needs a row here first.

**Rule.** A route is LIVE when it reads or changes in-memory ride state: convoy rooms (`convoys.rooms`,
`getRoom`, `getSnapshot`, anything that loads a room), live links, the emergency gateway's link table, the
safety network, the WebSocket hub (`hub.*`: sockets of riders are on VM1 only), timeline timers, or
`gate.invalidate` paired with a socket disconnect. A WEB route touches only the database, object storage or
outbound HTTP. A WEB route that ran on VM2 would see no rooms, and any route that *loads* a room on VM2 would
create a second, divergent copy of a live ride: that is the failure this split prevents.

Caddy on VM1 sends LIVE to `127.0.0.1:3000`; everything else to VM2 (`<vm2-private-ip>:3000`) with VM1 as fallback.
VM2's Caddy (NLB backup) serves everything locally. Unlisted paths are WEB in Caddy (`--check` keeps the lists
complete). Matching is case-insensitive and accepts a trailing slash, like Express. `GET` implies `HEAD`.

Path syntax: `:param` = one segment, trailing `/*` = the path itself and everything below it.

## LIVE (VM1, 127.0.0.1:3000)

| Class | Methods | Path | Source | Why |
|---|---|---|---|---|
| LIVE | * | /ws | ws.js | WebSocket: telemetry, voice relay, SOS, convoy rooms (`Hub`) |
| LIVE | * | /voice | voice_relay.js | Round 8 voice WebSocket (VOICE_RELAY_MODE=process: the voice process on VOICE_RELAY_PORT, `deploy/caddy/voice_relay.caddy` above `@live`); tickets come from the live node's rooms |
| LIVE | GET | /api/health | routes.js | reports `convoys.rooms.size` and socket count of the live node |
| LIVE | GET | /api/health/live | (mirror/health, M) | NLB health check of the live node |
| LIVE | GET | /e/:token | app.js | live emergency page: `convoys.liveViewLoaded` / `emergencyGateway.liveView` (memory) |
| LIVE | GET | /api/public/live/:token | routes.js | same live view as JSON (`convoys.liveLinks`) |
| LIVE | GET | /join/:code | app.js | join page; stays next to the join API it hands over to |
| LIVE | GET | /watch | app.js | Ride Guardian page; its whole API is LIVE |
| LIVE | GET | /watch-sw.js | app.js | Ride Guardian service worker (scope /watch) |
| LIVE | * | /api/guardian/* | guardian_routes.js | `GuardianService.viewGrant` -> `convoys.getRoom` (loads/reads rooms); push subscriptions |
| LIVE | * | /api/guest/* | guest_service.js | v3.63 browser guests: join by code (`convoys.joinByCode`, approval), live view, positions (`convoys.patchRider`), SOS (`convoys.raiseSos`) |
| LIVE | GET | /ride/:code | app.js | v3.63 guest ride page; next to the guest API |
| LIVE | POST | /api/convoys | routes.js | `convoys.createConvoy` creates the room |
| LIVE | POST | /api/convoys/join | routes.js | `convoys.joinByCode` (room membership, join limits in memory) |
| LIVE | POST | /api/convoys/:groupId/gathering | routes.js | v3.60 meet first: start from the meeting point / move it (`convoys.updateGathering`, room meta) |
| LIVE | POST | /api/convoys/:groupId/nudge | routes.js | v3.58 live arrival board nudge (`convoys.nudgeMember`, room state) |
| LIVE | POST | /api/convoys/:groupId/parking | routes.js | v3.58 parking spot note (`convoys.setParkingNote`, room meta) |
| LIVE | POST | /api/convoys/:groupId/halt | routes.js | v3.58 multi-day overnight halt (`convoys.setOvernightHalt`, room meta) |
| LIVE | POST | /api/convoys/:groupId/join-requests/:userId | routes.js | v3.60 host approves / declines a waiting rider (`convoys.decideJoin`, room meta) |
| LIVE | GET | /api/convoys/:groupId/weather | routes.js | v3.64 latest live route weather of a ride (`convoys.isMember`, in-memory report) |
| LIVE | GET | /api/convoys/:groupId/expenses | expenses.js | v3.63 expense split: membership from the room (`convoys.getRoom`) |
| LIVE | POST | /api/convoys/:groupId/expenses | expenses.js | v3.63 add an expense; EXPENSES_CHANGED to the room |
| LIVE | PUT | /api/convoys/:groupId/expenses/:id | expenses.js | v3.63 edit own expense; room event |
| LIVE | DELETE | /api/convoys/:groupId/expenses/:id | expenses.js | v3.63 delete own expense; room event |
| LIVE | POST | /api/convoys/:groupId/expenses/settle | expenses.js | v3.63 paid-back record; room event |
| LIVE | DELETE | /api/convoys/:groupId/expenses/settle/:id | expenses.js | v3.63 undo own paid-back record; room event |
| LIVE | GET | /api/convoys/active | routes.js | `convoys.getSnapshot` |
| LIVE | GET | /api/convoys/:groupId | routes.js | `convoys.getSnapshot` / `isMember` |
| LIVE | GET | /api/convoys/:groupId/emergency-roster | routes.js | `convoys.emergencyRoster` |
| LIVE | POST,DELETE | /api/convoys/:groupId/alerts/:alertId/live-link | routes.js | create / revoke live link (`convoys.liveLinks`) |
| LIVE | POST | /api/convoys/:groupId/leave | routes.js | `convoys.leave` |
| LIVE | POST | /api/convoys/:groupId/trip-head | routes.js | `convoys.setTripHead` |
| LIVE | DELETE | /api/convoys/:groupId/riders/:targetUserId | routes.js | `convoys.removeRider` |
| LIVE | POST | /api/convoys/:groupId/status | routes.js | `convoys.getRoom` + `setTripStatus` |
| LIVE | POST | /api/convoys/:groupId/schedule | routes.js | v3.64 `convoys.scheduleRide` (planned start; ride room in memory) |
| LIVE | POST | /api/trips/:tripId/start | trip_plan_routes.js | v3.64 planned trips: Start creates the live ride (`convoys.createConvoy`, room) |
| LIVE | POST | /api/trips/:tripId/join-live | trip_plan_routes.js | v3.64 planned trips: a rider enters the started ride (`convoys.joinByCode`, room) |
| LIVE | POST | /api/trips/:tripId/heading | trip_plan_routes.js | v3.64 planned trips: heading to the meeting point; its positions go over the live socket (TRIP_POS) and its cache is on the live node |
| LIVE | POST | /api/convoys/:groupId/tracks | routes.js | track upload reads `convoys.rooms` meta and schedules `timeline.scheduleRebuild` (in-memory timer); on VM2 a second report rebuild would race VM1's |
| LIVE | DELETE | /api/v1/sos/live-links | routes.js | `emergencyGateway.revokeLinksFor` (in-memory link table) |
| LIVE | POST | /api/v1/sos/dispatch-external | routes.js | `emergencyGateway.dispatchExternal`; in-memory dedupe and live links |
| LIVE | POST | /api/sos/dispatch-external | routes.js | same handler (legacy path) |
| LIVE | POST | /api/convoys/:groupId/sos | routes.js | round 7: the SOS over HTTP next to the socket frame (`convoys.raiseSos`, idempotent per rider + clientId; room alerts in memory) |
| LIVE | POST | /api/convoys/:groupId/sos/:alertId/vote | routes.js | v3.58.2 Calm Alerts: peer confirmation vote (`OK` / `HELP` / `NOT_IN_SIGHT`) REST twin (`convoys.checkVote`) |
| LIVE | POST | /api/convoys/:groupId/sos/:alertId/veto | routes.js | v3.58.2 Calm Alerts: rider keeps alert open during veto REST twin (`convoys.vetoKeep`) |
| LIVE | POST | /api/convoys/:groupId/sos/:alertId/ask-ok | routes.js | v3.58.2 Calm Alerts: ask rider if OK REST twin (`convoys.askOk`) |
| LIVE | POST | /api/convoys/:groupId/sos/:alertId/resolve | routes.js | v3.62: "Mark as handled" REST twin of `SOS_RESOLVE` (`convoys.resolveSos`, rule-7 guarded close, `pendingClose` while the rider's veto runs) |
| LIVE | POST | /api/convoys/:groupId/voice-note | routes.js | Phase 1 voice commands: ephemeral short voice note REST twin (`hub.ingestVoiceNote`) |
| LIVE | POST | /api/convoys/:groupId/road-hazards/gone | routes.js | Phase 1 voice commands: live spoken report "gone" vote REST twin (`hub.voteRoadHazardGone`) |
| LIVE | POST | /api/share/email-invite | share_kit_emails.js | Share Kit transactional e-mail invite (host check via `convoys.rooms` / `tripPlans`, 10/ride/day cap, `brandedEmails` + `shareKit`) |
| LIVE | PATCH | /api/me | routes.js | `auth.updateProfile` -> `convoys.applyProfile` updates (or loads) the rider's live room: SOS roster phone / opt-out |
| LIVE | DELETE | /api/me | routes.js | `prepareErase`: leaves rooms, `hub.disconnectUser`, `timeline.forgetUser` |
| LIVE | POST | /api/geo/essentials | routes.js | `convoys.getRoom` / `isMember` |
| LIVE | DELETE | /api/membership/members/:targetUserId | membership_routes.js | `convoys.blockFutureJoin` (room meta) |
| LIVE | GET | /api/admin/fleet | routes.js | `convoys.fleet` |
| LIVE | GET | /api/admin/groups | routes.js | `convoys.fleet` |
| LIVE | GET | /api/admin/emergencies | routes.js | `convoys.emergencies` |
| LIVE | POST | /api/admin/emergencies/:groupId/:alertId/contact | routes.js | `convoys.getRoom` |
| LIVE | GET | /api/admin/safety | routes.js | `network.adminView` |
| LIVE | POST | /api/admin/broadcast | routes.js | `convoys.adminBroadcast` (sockets) |
| LIVE | GET | /api/admin/feature-analytics | routes.js | in-memory counters `convoys.featureAnalytics` |
| LIVE | GET | /api/admin/stats | routes.js | `convoys.rooms` |
| LIVE | * | /api/admin/users/* | routes.js, admin_analytics.js | riding flags from `convoys.rooms`; status / delete / config call `hub.disconnectUser` + `gate.invalidate` where the sockets are |
| LIVE | DELETE | /api/admin/convoys/:groupId | routes.js | `convoys.adminDissolve` |
| LIVE | GET | /api/admin/analytics/* | admin_analytics.js | overview / riders / groups read `convoys.rooms` |
| LIVE | * | /api/admin/public-ride/* | public_ride.js | safety review: a suspension or a report decision changes the public-ride state held in memory on the live node |
| LIVE | GET | /api/admin/riders/:userId | admin_riders.js | rider page: ride lock state (`rideLock.active` looks at the rider's live room) |
| LIVE | * | /api/admin/riders/:userId/ride-lock/* | admin_riders.js | ride lock view / "End ride lock" (live room of the riding device) |
| LIVE | GET | /api/admin/intel/overview | intel/routes.js | `intel.health()`: the in-memory accumulators fed by ride telemetry live on this node |
| LIVE | * | /api/operator/* | operator_routes.js | operator / club console: ride start (`convoys.createConvoy`), end, roles, live view, SOS view and attendance read or change rooms (`convoys.getRoom`, `convoys.rooms`) |
| LIVE | GET,POST | /api/crews/:crewId/ride-invites | crew_ride_invites.js | invites of a live crew ride: `convoys.getRoom` / `rideFeatureOff` (room state) |
| LIVE | DELETE | /api/crews/:crewId/ride-invites/:inviteId | crew_ride_invites.js | same |
| LIVE | GET | /api/me/ride-invites | crew_ride_invites.js | lists invites with the live state of their rides (`convoys.rooms`) |
| LIVE | * | /api/ride-invites/* | crew_ride_invites.js | accept joins the ride (`convoys.joinByCode`, `getSnapshot`) |

## WEB (VM2 <vm2-private-ip>:3000, VM1 fallback)

| Class | Methods | Path | Source | Why |
|---|---|---|---|---|
| WEB | GET | /api/meta | routes.js | static metadata |
| WEB | GET | /api/device-compat | device_compat.js | mobile requirements and manufacturer/model compatibility rules (database) |
| WEB | POST | /api/device-compat/validate | device_compat.js | validate device specs against compatibility rules (database) |
| WEB | GET | /api/public/tester-checks | tester_reports.js | v3.64 tester checklist (static) |
| WEB | POST | /api/public/tester-report | tester_reports.js | v3.64 tester report (database) |
| WEB | GET | /api/admin/tester-reports | tester_reports.js | v3.64 web admin tester reports (database) |
| WEB | DELETE | /api/admin/tester-reports/:id | tester_reports.js | v3.64 delete a tester report (database) |
| WEB | GET | /testers | app.js | v3.64 tester checklist page |
| WEB | GET | /tiles/:z/:x/:y.png | tiles.js | v3.64 map tile proxy (OpenStreetMap, cached in memory) |
| WEB | POST | /api/me/mfa/disable | security_routes.js | v3.64 2-step off (database) |
| WEB | POST | /api/me/email/verify-link | routes.js | v3.64 e-mail confirmation link for older accounts (database) |
| WEB | POST | /api/me/device-profile | routes.js | v3.64 device info for support, whitelisted (database) |
| WEB | GET | /api/shard | shards.js | round 8 shard lookup (stage 4, SHARDS=1 = off): hash of a group id, or one database read for a join code; no room state |
| WEB | GET | /api/web/config | web_shop.js | website config (Google web client id, support address) |
| WEB | GET | /api/web/receipt/:orderId | web_shop.js | the rider's own receipt (database) |
| WEB | POST | /api/web/receipt-email | purchase_email.js | optional receipt address of an order (database, mailer) |
| WEB | GET,PUT | /api/web/marketing-consent | offer_emails.js | offer e-mail consent (database) |
| WEB | GET,PUT | /api/web/email-preferences | lifecycle_emails.js | e-mail categories (database) |
| WEB | POST | /email/unsubscribe | offer_emails.js, lifecycle_emails.js | signed one-click unsubscribe (database) |
| WEB | GET | /api/me/capabilities | access_mode.js | plan capabilities from the access mode (one cached copy per node, re-read every 30 s and on a mirror poke) |
| WEB | GET,PUT | /api/me/push-prefs | push_campaigns.js | "News and updates" switch (database) |
| WEB | POST,DELETE | /api/me/push-tokens | push.js | FCM tokens (database) |
| WEB | GET,PUT | /api/me/notification-prefs | notification_prefs.js | v3.64 notification categories and quiet hours (database) |
| WEB | GET | /api/me/coupons | admin_riders.js | the rider's own coupons (database) |
| WEB | GET | /api/me/score | leaderboard.js | rider score (database) |
| WEB | GET | /api/me/leaderboard | leaderboard.js | leaderboard position (database) |
| WEB | POST | /api/me/score/rides | leaderboard.js | phone-computed ride scores (database) |
| WEB | DELETE | /api/me/score/phone | leaderboard.js | deletes them (database) |
| WEB | POST | /api/me/feedback | engagement.js | in-app feedback (database) |
| WEB | GET | /api/app/engagement-config | engagement.js | rating prompt config (database) |
| WEB | POST | /api/me/diagnostics | diag_logs.js | diagnostics log upload (database / object storage) |
| WEB | GET | /api/me/diagnostics/requests | diag_logs.js | open log requests (database) |
| WEB | GET,DELETE | /api/me/sessions/* | security_routes.js | sessions list / sign out one (database; the revoke reaches VM1 sockets through the mirror `ss` frames) |
| WEB | GET | /api/me/security | security_routes.js | 2-step state (database) |
| WEB | POST | /api/me/email | security_routes.js | e-mail change link (database, mailer) |
| WEB | * | /api/me/mfa/* | security_routes.js | 2-step verification set-up (database) |
| WEB | GET | /api/me/profile | social_routes.js | own profile card (database) |
| WEB | GET | /api/me/stats | social_routes.js | own ride totals (database) |
| WEB | GET | /api/me/friends/rides/feed | social_routes.js | v3.62 Home "Pack stories": friends' rides of the last 7 days, town only (database, 60 s cache per caller) |
| WEB | PATCH | /api/me/username | social_routes.js | database (unique index) |
| WEB | PATCH | /api/me/privacy | social_routes.js | database (v3.62: also "Who sees what" friendsSee / bioPublic) |
| WEB | * | /api/me/avatar/* | social_routes.js, avatars.js | profile picture: upload, original, crop, delete (database / object storage) |
| WEB | GET | /api/avatars/:avatarId | social_routes.js | profile picture bytes |
| WEB | * | /api/me/cover/* | social_routes.js, covers.js | v3.58 profile cover photo: upload, private original, delete (database / object storage) |
| WEB | GET | /api/covers/:coverId | social_routes.js | v3.58 cover photo bytes |
| WEB | GET | /api/users/* | social_routes.js | username check, search, public profile (database) |
| WEB | GET | /api/users/:username/rides-together | social_routes.js | v3.60 rides two friends shared (database) |
| WEB | POST | /api/users/:username/report | social_routes.js | v3.64 report a rider (database) |
| WEB | GET | /api/admin/user-reports | social_routes.js | v3.64 rider reports for admins (database) |
| WEB | POST | /api/me/nearby/adult | social_routes.js | Phase 1 Talk build 3: persisted 18+ confirmation for Nearby channel (database) |
| WEB | PUT | /api/me/friends-channel | social_routes.js | Phase 1 Talk build 3: Friends voice channel opt-in preference (database) |
| WEB | POST | /api/nearby/report | social_routes.js | Phase 1 Talk build 3: report Nearby rider + auto-disable 3/24h (database; optional block) |
| WEB | GET | /api/admin/nearby-disabled | social_routes.js | Phase 1 Talk build 3: list accounts with Nearby disabled for admin review (database) |
| WEB | POST | /api/admin/nearby-disabled/:userId/restore | social_routes.js | Phase 1 Talk build 3: admin restores Nearby access for an account (database; `hub.sendToUser` via mirror) |
| WEB | GET | /api/admin/chat-reports | chat.js | v3.64 reported chat messages for admins (database) |
| WEB | PATCH | /api/me/privacy/public-stats | social_routes.js | v3.64 show my ride totals to everyone (database; v3.62: older apps only, totals are public) |
| WEB | * | /api/friends/* | social_routes.js | friends, requests, suggestions (database; `hub.sendToUser` notices are relayed to VM1 by the mirror) |
| WEB | * | /api/blocks/* | social_routes.js | blocks (database) |
| WEB | GET | /api/join/friend/:code | social_routes.js | friend invite lookup (database) |
| WEB | GET | /api/convoys/:groupId/usernames | social_routes.js | `repo.getConvoyMeta` + users (database only; no room is loaded) |
| WEB | GET,POST | /api/crews | crew_routes.js | crews (database) |
| WEB | POST | /api/crews/invites/:inviteId/accept | crew_routes.js | database; notices relayed by the mirror |
| WEB | POST | /api/crews/invites/:inviteId/decline | crew_routes.js | database |
| WEB | GET,PATCH,DELETE | /api/crews/:crewId | crew_routes.js | database |
| WEB | GET | /api/crews/:crewId/invitable | crew_routes.js | database |
| WEB | POST | /api/crews/:crewId/invites | crew_routes.js | database |
| WEB | DELETE | /api/crews/:crewId/invites/:inviteId | crew_routes.js | database |
| WEB | POST | /api/crews/:crewId/leave | crew_routes.js | database |
| WEB | PATCH,DELETE | /api/crews/:crewId/members/:username | crew_routes.js | database |
| WEB | POST | /api/crews/:crewId/transfer | crew_routes.js | database |
| WEB | * | /api/crews/:crewId/polls/* | crew_routes.js | polls and votes (database) |
| WEB | * | /api/crews/:crewId/requests/* | community_routes.js | v3.60 join requests of private communities (database; notices relayed by the mirror) |
| WEB | GET | /api/crews/:crewId/requests | community_routes.js | database |
| WEB | GET,PUT | /api/crews/:crewId/join-rules | crew_routes.js | v3.62 club join conditions: members read, admin and co-admins set (database; switch clubJoinRules) |
| WEB | POST | /api/crews/:crewId/rules/accept | crew_routes.js | v3.62 I accept the club house rules (database; switch redesignV362) |
| WEB | PUT,DELETE | /api/crews/:crewId/chat/pin | crew_routes.js | v3.62 pin / unpin one club chat message, admin and co-admins (database; CREW_UPDATED relayed by the mirror; switch redesignV362) |
| WEB | GET | /api/crews/:crewId/eligibility | crew_routes.js | v3.62 do I meet the join conditions (database) |
| WEB | POST | /api/crews/:crewId/eligibility/remind | crew_routes.js | v3.62 remind me when I qualify (database; push CLUB_ELIGIBLE after a later ride) |
| WEB | GET | /api/crews/:crewId/leaderboard | road_cred_routes.js | v3.62 club road points board, privacy applied (database; switch roadCred) |
| WEB | GET | /api/crews/:crewId/road-cred | road_cred_routes.js | v3.62 club level, counters, challenges, awards (database) |
| WEB | GET | /api/me/road-cred | road_cred_routes.js | v3.62 my level, road points, patches, awards, unlocks (database) |
| WEB | GET | /api/me/road-cred/history | road_cred_routes.js | v3.62 road points logbook (database) |
| WEB | PUT | /api/me/road-cred/privacy | road_cred_routes.js | v3.62 who sees my riding (database; switch ridingPrivacy; older v3.62 builds, mapped to friendsSee) |
| WEB | PUT | /api/me/road-cred/pins | road_cred_routes.js | v3.62 pinned patches (database) |
| WEB | POST | /api/me/road-cred/reveal/:badgeId | road_cred_routes.js | v3.62 patch reveal seen (database) |
| WEB | PUT | /api/me/road-cred/equip | road_cred_routes.js | v3.62 unlocked looks (database) |
| WEB | GET | /api/me/challenges | road_cred_routes.js | v3.62 personal and club challenges (database) |
| WEB | POST | /api/me/challenges/:id/join | road_cred_routes.js | v3.62 join a challenge (database) |
| WEB | GET | /api/road-cred/values | road_cred_routes.js | v3.62 Road points values and level tables (static; switch roadCred) |
| WEB | GET | /api/riders/:username/card | road_cred_routes.js | v3.62 rider card as the viewer may see it (database) |
| WEB | POST,DELETE | /api/crews/:crewId/photo | community_routes.js | community picture (database) |
| WEB | POST,DELETE | /api/crews/:crewId/cover | community_routes.js | v3.62 club cover photo, admin and co-admins (database; switch redesignV362) |
| WEB | PUT | /api/crews/:crewId/cover/crop | community_routes.js | v3.62 club cover framing (database) |
| WEB | * | /api/crews/:crewId/rides/* | community_routes.js | v3.60 hosted community rides and interest answers (database) |
| WEB | GET,POST | /api/crews/:crewId/rides | community_routes.js | database |
| WEB | GET | /api/crews/:crewId/rides/:rideId | club_ride_routes.js | v3.62 club ride page for this viewer: meet point only for the host, managers and riders let in (database; switch clubRidesV2) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/ask | club_ride_routes.js | v3.62 ask to join / join / waitlist: conditions checked from verified riding (database; pushes CLUB_RIDE_REQUEST) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/take | club_ride_routes.js | v3.62 take the seat held for me from the waitlist (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/leave | club_ride_routes.js | v3.62 leave the ride / waitlist / request; frees a seat for the next one waiting (database) |
| WEB | GET | /api/crews/:crewId/rides/:rideId/requests | club_ride_routes.js | v3.62 host inbox: requests, waitlist, roster with checklist readiness (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/decide | club_ride_routes.js | v3.62 host lets a rider in / says not this time (database; linked trip plan) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/waitlist/promote | club_ride_routes.js | v3.62 host gives a waiting rider a seat (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/roster/role | club_ride_routes.js | v3.62 host sets Lead / Sweeper / Middle of the safety plan (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/roster/remove | club_ride_routes.js | v3.62 host removes a rider (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/message | club_ride_routes.js | v3.62 host message to riders: push + trip chat announcement (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/cancel | club_ride_routes.js | v3.62 cancel with a notice; the linked trip plan is cancelled (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/report | club_ride_routes.js | v3.62 report a ride; 3 reports hide a public ride until review (database) |
| WEB | GET | /api/explore/club-rides | club_ride_routes.js | v3.62 Explore "Club rides near you": public rides that passed review, area only, no rider names (database) |
| WEB | GET | /api/admin/club-rides/review | club_ride_routes.js | v3.62 web admin queue: a club's first public ride and reported rides (database) |
| WEB | POST | /api/admin/club-rides/:rideId/review | club_ride_routes.js | v3.62 web admin approves / rejects a public club ride (database, audit log) |
| WEB | GET | /api/crews/:crewId/ride-settings | crew_ride_hosting.js | v3.62 community rides: who can host, pillion seats, may I host / pick Public (database; switch communityRidesV2) |
| WEB | PUT | /api/crews/:crewId/ride-settings | crew_ride_hosting.js | v3.62 crew admins set who can host and pillion seats (database, audit log) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/crew-check | crew_ride_hosting.js | v3.62 crew admin publishes a member's ride or asks for a change (database; pushes) |
| WEB | GET | /api/crews/:crewId/rides/:rideId/seats | crew_ride_pillions.js | v3.62 pillion seats: counts, free seats I may ask for, my seat and pairs, riders looking, ride buddies (database; switch pillionSeatsV2) |
| WEB | PUT | /api/crews/:crewId/rides/:rideId/seats/mine | crew_ride_pillions.js | v3.62 how I come (solo / offer / own pillion / pillion) and my seat offer (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/:riderId/ask | crew_ride_pillions.js | v3.62 ask a rider for their free pillion seat, 18+ and safety ticks (database; push PILLION_ASK) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/decide | crew_ride_pillions.js | v3.62 the bike's rider (or the pillion for an offer) says yes / no (database; push PILLION_ANSWER) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/looking | crew_ride_pillions.js | v3.62 looking for a seat on / off (database; push PILLION_LOOKING) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/offer/:pillionId | crew_ride_pillions.js | v3.62 a rider offers their seat to someone looking (database; push PILLION_ASK) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/cancel | crew_ride_pillions.js | v3.62 either side cancels a seat; the pillion is told at once with other seats (database; push PILLION_CANCELLED) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/late | crew_ride_pillions.js | v3.62 pillion running late / can't come quick lines (database; pushes) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/no-show | crew_ride_pillions.js | v3.62 the rider marks a no-show at the pickup on ride day (database; pushes) |
| WEB | GET | /api/crews/:crewId/rides/:rideId/pillions | crew_ride_pillions.js | v3.62 host Pillions tab: every pair, riders looking, check-in, ride buddies (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/seats/remove | crew_ride_pillions.js | v3.62 host removes a pair (database; push PILLION_CANCELLED) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/checkin | crew_ride_pillions.js | v3.62 ride-day check-in at the meet, riders and pillions separately (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/kudos | crew_ride_pillions.js | v3.62 thank-you kudos with fixed tags after the ride, max 3 a day, no stars (database; Road points) |
| WEB | GET | /api/me/ride-buddy | crew_ride_pillions.js | v3.62 my ride buddy opt-in (Road captain and up) (database) |
| WEB | PUT | /api/me/ride-buddy | crew_ride_pillions.js | v3.62 opt in / out of helping new riders as a ride buddy (database) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/buddy/ask | crew_ride_pillions.js | v3.62 a beginner asks for a ride buddy (database; push RIDE_BUDDY) |
| WEB | POST | /api/crews/:crewId/rides/:rideId/buddy/decide | crew_ride_pillions.js | v3.62 the ride buddy says yes / no (database; push RIDE_BUDDY) |
| WEB | GET | /api/feed/communities | feed_routes.js | v3.62 community feed: posts of followed and joined communities, folded (database; switch communityFeed) |
| WEB | GET | /api/crews/:crewId/posts | feed_routes.js | v3.62 one community's posts (members; anyone for a public community) (database) |
| WEB | POST | /api/crews/:crewId/posts | feed_routes.js | v3.62 admins / co-admins post an update or photos; 3 notified posts a day, duplicates folded (database; push COMMUNITY_POST) |
| WEB | DELETE | /api/crews/:crewId/posts/:postId | feed_routes.js | v3.62 admins remove a community post (database) |
| WEB | GET | /api/crews/:crewId/follow | feed_routes.js | v3.62 follow state, level and follower count of a public community (database) |
| WEB | PUT | /api/crews/:crewId/follow | feed_routes.js | v3.62 follow / change level (Trips and posts, Trips only, Mute 30 days) (database) |
| WEB | DELETE | /api/crews/:crewId/follow | feed_routes.js | v3.62 unfollow a community (database) |
| WEB | POST | /api/crews/:crewId/report | feed_routes.js | v3.62 report a community (paid tour, money ask, spam...) (database) |
| WEB | GET | /api/me/follows/communities | feed_routes.js | v3.62 my community follows with notice levels (database) |
| WEB | GET | /api/me/community-notices | feed_routes.js | v3.62 community notices a day (database) |
| WEB | PUT | /api/me/community-notices | feed_routes.js | v3.62 rider lowers the daily community notice cap (database) |
| WEB | GET | /api/feed/riders | feed_routes.js | v3.62 rider feed: riders I follow, friends and me (database; switch riderFeed) |
| WEB | POST | /api/feed/rider-posts | feed_routes.js | v3.62 post a finished ride + route (ends hidden), photos or a route question (database) |
| WEB | DELETE | /api/feed/rider-posts/:postId | feed_routes.js | v3.62 delete my post (database) |
| WEB | GET | /api/riders/id/:userId/posts | feed_routes.js | v3.62 posts of one rider this viewer may see (database) |
| WEB | GET | /api/riders/id/:userId/follow | feed_routes.js | v3.62 rider follow state and follower count (database) |
| WEB | PUT | /api/riders/id/:userId/follow | feed_routes.js | v3.62 follow a rider (not a friend request, no positions) (database) |
| WEB | DELETE | /api/riders/id/:userId/follow | feed_routes.js | v3.62 unfollow a rider (database) |
| WEB | GET | /api/feed/posts/:postId | feed_routes.js | v3.62 one feed post (push taps) (database) |
| WEB | POST | /api/feed/posts/:postId/like | feed_routes.js | v3.62 like / thanks on a post (database) |
| WEB | GET | /api/feed/posts/:postId/comments | feed_routes.js | v3.62 comments / answers on a rider post (database) |
| WEB | POST | /api/feed/posts/:postId/comments | feed_routes.js | v3.62 comment or answer; phone numbers and links refused (database; push FEED_COMMENT) |
| WEB | DELETE | /api/feed/posts/:postId/comments/:commentId | feed_routes.js | v3.62 delete a comment (writer or the post's rider) (database) |
| WEB | POST | /api/feed/posts/:postId/comments/:commentId/report | feed_routes.js | v3.62 report a comment; 3 reports hide it (database) |
| WEB | POST | /api/feed/posts/:postId/report | feed_routes.js | v3.62 report a post; a minor hides it at once, 3 reports hide it (database) |
| WEB | GET | /api/feed/posts/:postId/route | feed_routes.js | v3.62 route of a ride post for Ride this route (database) |
| WEB | POST | /api/feed/posts/:postId/save | feed_routes.js | v3.62 save a ride post's route (database) |
| WEB | DELETE | /api/feed/posts/:postId/save | feed_routes.js | v3.62 remove a saved route (database) |
| WEB | GET | /api/me/saved-routes | feed_routes.js | v3.62 my saved routes (database) |
| WEB | POST | /api/feed/photos | feed_routes.js | v3.62 feed photo upload: EXIF / GPS stripped, 2 MB (database or object storage) |
| WEB | GET | /api/feed/photos/:photoId | feed_routes.js | v3.62 feed photo, only to riders who may see the post (database or object storage) |
| WEB | GET | /api/events | feed_routes.js | v3.62 Upcoming trips: community rides + operator trips as EventCards (database) |
| WEB | POST | /api/events/:crewId/:rideId/interest | feed_routes.js | v3.62 Interested on a future trip (database) |
| WEB | GET | /api/crews/:crewId/rides/:rideId/early-join | feed_routes.js | v3.62 early join settings for the host (database) |
| WEB | PUT | /api/crews/:crewId/rides/:rideId/early-join | feed_routes.js | v3.62 host sets / turns off early join (48 h, 60 % of seats) (database) |
| WEB | GET | /api/admin/feed/reports | feed_routes.js | v3.62 web admin: hidden posts and reported communities (database) |
| WEB | POST | /api/admin/feed/posts/:postId/review | feed_routes.js | v3.62 web admin restores or removes a hidden post (database) |
| WEB | POST | /api/admin/feed/comments/:commentId/review | feed_routes.js | v3.62 web admin restores or removes a comment hidden after 3 reports (database) |
| WEB | * | /api/communities/* | community_routes.js | v3.60 find / view / join communities (database) |
| WEB | * | /api/chats/* | chat.js | v3.60 friend and community chat, v3.64 trip chat and message reports; text only, 90 days (database; CHAT_MESSAGE relayed by the mirror) |
| WEB | GET | /api/chats | chat.js | database |
| WEB | GET | /api/me/plan-features | plans.js | v3.60 the rider's features and limits by plan (database, 30 s cache) |
| WEB | GET | /api/operators/application | operator_routes.js | the rider's operator application (database) |
| WEB | POST | /api/operators/apply | operator_routes.js | database, mailer |
| WEB | * | /api/clubs/* | operator_routes.js | club membership and broadcasts (database) |
| WEB | * | /api/rides/:slug/* | operator_routes.js | public ride sign-up (database; the join code comes from the stored ride meta) |
| WEB | GET | /api/operator-trips | operator_trip_routes.js | v3.62 Events "Operator trips" tab: public trips of verified operators, next departure each (database; switch operatorsV2) |
| WEB | * | /api/operator-trips/* | operator_trip_routes.js | v3.62 operator trip page, seat requests, pillion yes / no (friends only), waitlist, moves, weather move, interest, feedback, reports (database; the join code comes from the stored ride meta) |
| WEB | * | /api/operator-pages/* | operator_trip_routes.js | v3.62 verified business page, follow, report (database) |
| WEB | POST | /api/sms/receipts/:provider/:token | sos_sms.js | SMS delivery receipts: updates the stored send log only |
| WEB | * | /api/intel/* | intel/routes.js | road & safety intelligence: consent, event upload (queued to the database), layers read from stored cells (per-node read cache) |
| WEB | POST | /api/geo/link | routes.js | map link resolver (outbound HTTP, allow-listed hosts) |
| WEB | GET | /api/alltime-stats | admin_analytics.js | aggregates (database) |
| WEB | GET | /metrics | metrics.js | this node's own metrics (loopback / METRICS_ALLOW only; Caddy answers 404 publicly) |
| WEB | GET | /og/:kind/:key | og_renderer.js | Share Kit: dynamic 1200x630 Open Graph PNG link previews (@resvg/resvg-js) |
| WEB | GET | /download/ios | app.js | redirect |
| WEB | GET | /security.txt | app.js | static |
| WEB | GET | /.well-known/security.txt | app.js | static |
| WEB | GET | /trip/:tripId | app.js | ride summary page (its data comes from GET /api/trips/:tripId) |
| WEB | POST | /api/auth/* | routes.js | register / login / Google / guest: database + password hashing |
| WEB | POST | /api/pv | routes.js | page-view counter (database) |
| WEB | POST | /api/feedback | routes.js | website contact form (database) |
| WEB | GET | /api/me | routes.js | `auth.me` (database). The sliding token refresh is stateless |
| WEB | POST | /api/me/password | routes.js | database; VM1's account cache picks the change up within USER_GATE_TTL_MS (30 s) |
| WEB | GET,POST | /api/trips | routes.js | trip records (database) |
| WEB | GET,DELETE | /api/trips/:tripId | routes.js | trip records (database) |
| WEB | GET | /api/trips/:tripId/report | routes.js | stored report (database) |
| WEB | * | /api/trips/:tripId/feedback/* | membership_routes.js | reviews and review photos (database / object storage); eligibility reads the database only |
| WEB | GET | /api/trips/by-code/:code | trip_plan_routes.js | v3.64 planned trips: invite-link preview (database) |
| WEB | PATCH | /api/trips/:tripId | trip_plan_routes.js | v3.64 planned trips: edit a plan (database; pushes) |
| WEB | POST | /api/trips/:tripId/invite | trip_plan_routes.js | v3.64 planned trips: invite friends / a crew (database; pushes) |
| WEB | POST | /api/trips/:tripId/rsvp | trip_plan_routes.js | v3.64 planned trips: going / maybe / declined (database; pushes) |
| WEB | POST | /api/trips/:tripId/leave | trip_plan_routes.js | v3.64 planned trips: leave a plan (database) |
| WEB | POST | /api/trips/:tripId/cohost | trip_plan_routes.js | v3.64 planned trips: make a rider co-host (database) |
| WEB | POST | /api/trips/:tripId/cancel | trip_plan_routes.js | v3.64 planned trips: cancel a plan (database; pushes) |
| WEB | POST | /api/trips/:tripId/late | trip_plan_routes.js | v3.64 planned trips: running late (database; pushes) |
| WEB | POST | /api/trips/:tripId/message | trip_plan_routes.js | v3.64 planned trips: host message to riders (database; pushes) |
| WEB | PUT | /api/trips/:tripId/prefs | trip_plan_routes.js | v3.64 planned trips: mute / reminder switches (database) |
| WEB | POST | /api/cluster/heartbeat | cluster/routes.js | v3.57.9 cluster placement: node agent report (database) |
| WEB | GET | /api/cluster/caddy | cluster/routes.js | v3.57.9 cluster placement: the entrance's Caddy snippets (database) |
| WEB | GET | /api/admin/cluster | cluster/routes.js | v3.57.9 cluster placement: admin page (database) |
| WEB | * | /api/admin/cluster/* | cluster/routes.js | v3.57.9 cluster placement: admin page (database) |
| WEB | PUT | /api/trips/:tripId/checklist | trip_plan_routes.js | v3.57.7 pre-ride checklist: the host's items (database) |
| WEB | PUT | /api/trips/:tripId/checks | trip_plan_routes.js | v3.57.7 pre-ride checklist: a rider's ticks (database) |
| WEB | GET | /api/trip-templates | trip_planner_routes.js | v3.62 trip planner: built-in templates (static data) |
| WEB | GET | /api/planner/mine | trip_planner_routes.js | v3.62 trip planner: my hosted itineraries for Duplicate (database) |
| WEB | GET,PUT | /api/planner/:kind/:ownerId/:rideId | trip_planner_routes.js | v3.62 trip planner: the itinerary view / the host saves days, carry list, luggage (database; switch tripPlanner) |
| WEB | POST | /api/planner/:kind/:ownerId/:rideId/publish | trip_planner_routes.js | v3.62 trip planner: publish + one change notice push (database, push) |
| WEB | POST | /api/planner/:kind/:ownerId/:rideId/planb | trip_planner_routes.js | v3.62 trip planner: host / trip lead switches a day's Plan B (database, push) |
| WEB | POST | /api/planner/:kind/:ownerId/:rideId/duplicate | trip_planner_routes.js | v3.62 trip planner: copy a past trip's days, carry list, luggage (database) |
| WEB | POST | /api/planner/:kind/:ownerId/:rideId/nudge | trip_planner_routes.js | v3.62 trip planner: remind one rider of the carry list (database, push) |
| WEB | PUT | /api/planner/:kind/:ownerId/:rideId/checks | trip_planner_routes.js | v3.62 trip planner: a rider's carry-list ticks (database) |
| WEB | PUT | /api/planner/:kind/:ownerId/:rideId/days | trip_planner_routes.js | v3.62 trip planner: join for some days (database) |
| WEB | POST | /api/planner/:kind/:ownerId/:rideId/seen | trip_planner_routes.js | v3.62 trip planner: the rider read the change notice (database) |
| WEB | POST | /api/trips/:tripId/nudge | trip_plan_routes.js | v3.57.7 pre-ride checklist: the host reminds one rider (database; push) |
| WEB | GET | /api/convoys/:groupId/timeline | routes.js | `repo.listEvents` (rooms persist every RIDER_PERSIST_INTERVAL_MS) |
| WEB | GET | /api/convoys/:groupId/tracks | routes.js | `tracks.load` (database) |
| WEB | GET | /api/convoys/:groupId/summary | routes.js | database |
| WEB | GET | /api/convoys/:groupId/report | routes.js | database |
| WEB | GET | /api/convoys/:groupId/gpx | routes.js | `tracks.load` (database) |
| WEB | GET | /api/geo/search | routes.js | Photon/Nominatim proxy (own cache and polite queue per node) |
| WEB | GET | /api/geo/nearby-fuel | routes.js | OSM proxy |
| WEB | GET | /api/geo/poi-cells | routes.js | Map places by 0.05 degree cell (proxy and cache) |
| WEB | GET | /api/geo/roads | road_cells.js | round 7: road geometry by geohash-6 cell for curve / speed-limit prediction (Overpass proxy, geo_cache 30 days, gzip + ETag) |
| WEB | POST | /api/geo/limit-corrections | road_cells.js | round 7: one "wrong limit" vote (database; consenting riders) |
| WEB | GET | /api/geo/reverse | routes.js | Nominatim proxy |
| WEB | POST | /api/geo/route | routes.js | OSRM proxy |
| WEB | POST | /api/geo/weather | routes.js | Open-Meteo proxy |
| WEB | POST | /api/geo/weather/route | routes.js | v3.64 route weather for planning (weather proxy + cache, no rooms) |
| WEB | * | /api/subscription/* | subscription_routes.js | payments and plans (database, Razorpay). `hub.sendToUser` notices are relayed to VM1 sockets by the mirror |
| WEB | POST | /api/validate-coupon | subscription_routes.js | coupons (database) |
| WEB | GET | /api/checkout/order/:orderId | subscription_routes.js | signed web-checkout link (database) |
| WEB | POST | /api/verify-payment | subscription_routes.js | Razorpay signature check (database) |
| WEB | POST | /api/razorpay/callback | subscription_routes.js | Razorpay redirect (database) |
| WEB | * | /api/membership/* | membership_routes.js | memberships, orders, invites, webhook (database); except DELETE members/:id (LIVE) |
| WEB | GET | /api/public/* | membership_routes.js, admin_analytics.js | community stats / stories / usage / review photos (database, object storage) |
| WEB | GET | /api/community-stats | membership_routes.js | database |
| WEB | GET | /api/community-stories | membership_routes.js | database |
| WEB | GET | /api/usage-stats | admin_analytics.js | database |
| WEB | GET | /api/impact-stats | admin_analytics.js | database |
| WEB | GET | /api/me/warnings | admin_warnings.js | database |
| WEB | POST | /api/me/warnings/:id/ack | admin_warnings.js | database |
| WEB | GET | /api/features | feature_flags.js | feature switches snapshot |
| WEB | GET | /api/road-hazards/near | road_and_places.js | database |
| WEB | POST | /api/road-hazards/:hazardId/clear | road_and_places.js | database |
| WEB | POST | /api/places/reviews | road_and_places.js | database |
| WEB | POST | /api/places/reviews/:reviewId/photo | road_and_places.js | database / object storage |
| WEB | GET | /api/places/reviews | road_and_places.js | database |
| WEB | GET | /api/places/review-summary | road_and_places.js | database |
| WEB | GET | /api/places/reviews/:reviewId/photo/:photoId | road_and_places.js | database / object storage |
| WEB | POST | /api/places/stops | stop_intel.js | v3.64 a rider's stop (database) |
| WEB | POST | /api/places/stops/:stopId/reason | stop_intel.js | v3.64 "why did you stop here" (database) |
| WEB | GET | /api/places/suggest | stop_intel.js | v3.64 food / stay suggestions along a route (database; ride meta read from the database, no room) |
| WEB | POST | /api/places/reviews/:reviewId/report | stop_intel.js | v3.64 rider flags a review (database) |
| WEB | POST | /api/places/reviews/:reviewId/helpful | road_and_places.js | v3.62 helpful vote (database; switch reviewsV2) |
| WEB | DELETE | /api/places/reviews/:reviewId | road_and_places.js | v3.62 delete my review, undo within 10 s (database) |
| WEB | POST | /api/places/reviews/:reviewId/restore | road_and_places.js | v3.62 undo a delete (database) |
| WEB | GET | /api/me/place-reviews | road_and_places.js | v3.62 my reviews with helpful counts (database) |
| WEB | GET | /api/me/review-points | stop_intel.js | v3.64 review points (database) |
| WEB | GET | /api/admin/review-points | stop_intel.js | v3.64 points leaderboard (database) |
| WEB | * | /api/explore/* | explore.js | v3.59 riders' shared Explore routes (database) |
| WEB | POST | /api/road-risk/brakes | road_risk.js | database |
| WEB | GET | /api/road-risk/near | road_risk.js | database |
| WEB | POST | /api/diagnostics/submit | routes.js | database |
| WEB | * | /api/admin/jobs/* | jobs/index.js | round 8 job queue admin: depth per type, oldest age, workers, dead letters (retry / discard) - database only |
| WEB | * | /api/admin/* | routes.js, subscription_routes.js, membership_routes.js, admin_riders.js, email_marketing.js, push_campaigns.js, business/*.js ... | every other admin screen: payments, coupons, offers, pricing, payment gateway, memberships, reviews, feedback, diagnostics, audit, app builds, convoy history, page analytics, riders list / plan / coupon / e-mail, e-mail and push studios, templates, access mode, operators review, intelligence layers, Business analytics and Servers (database only; `/api/admin/business/servers` asks the peer node for its metrics over the VCN) |
| WEB | GET | /download | app.js | redirect |
| WEB | GET | /download/32bit | app.js | redirect |
| WEB | GET | /robots.txt | app.js | static |
| WEB | GET | /sitemap.xml | app.js | static |
| WEB | GET | /.well-known/assetlinks.json | app.js | static |
| WEB | GET | /status | app.js | static |
| WEB | GET | /community-stories | app.js | database |
| WEB | GET | /* | app.js, pages.js | website pages and static assets (public/), APKs |

## Known cross-node effects (by design, documented)

- Jobs: scheduled jobs run once across both VMs (src/job_lease.js). `guardian-push` and `convoy-auto-end`
  prefer the live node (they load rooms); everything else prefers web.
- `hub.sendToUser` from a WEB route (plan activated / revoked) or from the subscriptions job is relayed to the
  rider's socket on the other VM by the mirror (`U` frames). With the mirror link down it reaches only local
  sockets; riders then see the change on the next `/api/me`.
- The account cache (`UserGate`) is per node: a password change or admin action on VM2 reaches VM1 within
  USER_GATE_TTL_MS (30 s). Admin user actions are LIVE for that reason.
- Feature analytics counters are per node; `/api/admin/feature-analytics` shows VM1's (the ride features).
- Geo proxies keep a per-node polite queue: two nodes may each send up to 1 request/s to Nominatim from two IPs.
