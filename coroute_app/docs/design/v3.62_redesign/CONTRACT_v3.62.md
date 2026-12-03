# v3.62 contract: Road cred, privacy, club join conditions, reviews

The gateway and the app both build against this file. If something here proves wrong, fix this file first and note why.
The design canvas is "CoRoute v3.62 Redesign" ; its board files and `canvas.json` are in this folder, which is the only copy.

## Switches (admin feature flags; default ON since 3 Dec 2026, owner; built default OFF)

| Key | What it turns on |
|---|---|
| `roadCred` | Road points, levels, patches, awards, challenges, unlocks, club levels; `/api/me/road-cred*`, `/api/riders/:u/card` |
| `ridingPrivacy` | per-item "who sees my riding" (used by `roadCred` views) |
| `clubJoinRules` | club join conditions and the eligibility check |
| `reviewsV2` | rider chips, helpful votes, delete with undo, my reviews, stay fields, route filters, report reason |
| `redesignV362` | the new screens and the riding voice in the app (old screens stay when off) |

The app reads them through `FeatureFlagsService` like `advisoryAlertToggles`. The gateway uses `feature_flags.js` `f(...)`, default on (the `{ defaultOn: false }` option was removed on 3 Dec 2026).

## Hard rules (tests must pin them)

- Never money, prices or prizes. Points are "bragging rights only". The Play app must keep `dart tool/play_policy_scan.dart` at 0 hits.
- Speed never earns anything, and no counter uses speed.
- Safety never costs anything. SOS, crashes, Calm Alerts and missing-rider checks never lower points, levels or club records, and are never a join condition. Rides with SOS or a crash still earn their finish points.
- Medical data and exact home locations are never part of any of these responses.
- Join conditions may only use: level, verified km, finished rides, earned badge ids (Common or Rare only), and "min level to lead".

## Levels (computed from verified counters, never stored by hand)

Rider counters: `km` (verified ride km), `rides` (finished rides), `groupRides`, `ledOrSwept`, `multiDay` (multi-day trips finished).

| Level | Name | Needs |
|---|---|---|
| 1 | Rookie | nothing |
| 2 | Road rider | km ≥ 500 and rides ≥ 5 |
| 3 | Pack rider | km ≥ 2000 and groupRides ≥ 20 |
| 4 | Road captain | km ≥ 5000 and rides ≥ 50 and ledOrSwept ≥ 5 |
| 5 | Tour master | km ≥ 15000 and multiDay ≥ 3 (plus level 4's needs) |
| 6 | Legend | km ≥ 40000 and rides ≥ 150 and ledOrSwept ≥ 25 (plus level 5's needs) |

- Each level also requires all of the levels below it.
- Levels never go down: store `levelHigh`, and show max(computed, levelHigh).

Club counters: `groupRides`, `km` (sum of members' verified km on club rides), `multiDay`, `allHomeRate` (share of club group rides where every rider checked in all home; rides with SOS or a crash are left out of both the top and the bottom of that share).

| Level | Name | Needs |
|---|---|---|
| 1 | Garage crew | new |
| 2 | Weekend pack | groupRides ≥ 10 |
| 3 | Highway crew | groupRides ≥ 50 and km ≥ 10000 |
| 4 | Touring club | groupRides ≥ 150 and km ≥ 50000 and multiDay ≥ 5 |
| 5 | Iron brigade | groupRides ≥ 400 and km ≥ 150000 |
| 6 | Legends club | groupRides ≥ 1000 and km ≥ 500000 |

- Levels 2 and up also need allHomeRate ≥ 0.90.
- Decision assumed: missing-rider alerts do not count against all-home when that rider later checked in.

## Road points (RP ledger)

Each entry is `{ id, username, at, delta, reason, rideId?, ref? }`. Reasons and default values (admin can change them):
`ride_finished +50`, `pack_together +20`, `checkins_on_time +10`, `hosted +40`, `full_pack +25`, `checklist_done +15`, `helped_rider +60` (only when the helped rider confirms), `invite_rode +70` (only after the invitee's first finished ride), `club_ride +20`, `review +10`, `review_photo +5`, `review_helpful +1` (max 10 a day), `kudos_received +5` (max 3 a day per receiver), `vote_award +10`, `setup_step +5..20`, `takeback -n` (duplicates or hidden reviews; reason text shown).

- Daily cap: 300 RP from reviews, kudos and helpful votes combined.
- Ride reasons are idempotent per `(username, rideId, reason)`.

## Badges (patches)

- Catalogue item: `{ id, tier: common|rare|epic|legendary, name, hint, rule }`.
- A rider's badge: `{ id, state: earned|progress|locked, progress:{done,total}, earnedAt, revealSeen, pinned }`.
- Locked and in-progress epic or legendary badges are sent WITHOUT `name` (the mystery "???"); only `hint` and `tier` are sent.
- At most 3 pinned badges.

## Privacy per item

- Setting: `riding.privacy = { level, roadPoints, badges, awards, rideStats }`. Each value is one of `everyone|club|friends|me`; the default is `club`.
- When a viewer may not see an item, the server sends `{ hidden: true }` for it, never a blank and never the value.
- Ranking: a rider who hides `roadPoints` is listed with `rank: null` for others; the rider still sees their own rank.

## Endpoints (all under `/api`; classify each in `deploy/route_split.md`, all WEB)

| Method and path | Returns / does |
|---|---|
| `GET /me/road-cred` | `{ level:{n,name,next:{n,name,needs:[{key,have,need}]}}, roadPoints, streakWeeks, counters, badges[], awards[], unlocks[], equipped, privacy }` |
| `GET /me/road-cred/history?before=` | ledger page, grouped by `rideId` |
| `PUT /me/road-cred/privacy` | body = the privacy object |
| `PUT /me/road-cred/pins` | `{ badgeIds: [≤3] }` |
| `POST /me/road-cred/reveal/:badgeId` | marks `revealSeen` |
| `PUT /me/road-cred/equip` | `{ shareCard?, stampInk?, cockpitTheme?, profileFrame? }`, only for unlocked items |
| `GET /me/challenges`, `POST /me/challenges/:id/join` | personal and club challenges with progress |
| `GET /riders/:username/card` | a rider card as the viewer may see it (privacy applied) |
| `GET /crews/:id/leaderboard?period=week\|month\|all` | every member: `{ username, level?, roadPoints?, badgesCount?, rank? }` with `{hidden:true}` where hidden |
| `GET /crews/:id/road-cred` | club level, counters, challenges, awards |
| `PUT /crews/:id/join-rules` | admin only: `{ minLevel?, minKm?, minRides?, badgeIds?[], leadMinLevel?, allowApprovalOverride }` |
| `GET /crews/:id/eligibility` | `{ qualifies, met:[{key,ok}], missing:[{key,need,have?}] }` (`have` only for the asking rider) |
| `POST /crews/:id/eligibility/remind` | subscribe to "remind me when I qualify" (push type `club_eligible`) |
| `POST /places/reviews/:id/helpful` | one per rider per review, daily cap |
| `DELETE /places/reviews/:id` | soft delete; undone by `POST /places/reviews/:id/restore` within 10 s |
| `GET /me/place-reviews` | my reviews with `helpfulCount` |
| `POST /places/reviews/:id/report` | adds an optional `reason: fake\|rude\|contact\|wrong_place\|other` |
| `GET /places/suggest?…&bikeParking=1&toilets=1&openLate=1&stays=1` | route filters |

Review chips (new ids): `rider_friendly`, `open_late`, `covered_parking`, `gear_drying`, `hot_water`, `quiet`, `fuel_quality`, `shade`, `worth_stop`, `good_for_pack`. `covered_parking` also counts as a bike-friendly chip. The money-worded chip `good_value` gets the label "Worth the stop" in new apps; its old id stays readable.

New push types (`push_catalogue.js`): `patch_earned`, `level_up`, `club_eligible`, `award_won`.

## Gateway build notes (3 Dec 2026): changes and decisions made while building

These change or pin down the text above. Each says why.

- **Switch off = 404.** Every new route answers `404 { code: FEATURE_OFF, feature }` while its switch is off; the build prompt asked for 404 so the app treats the screens as not there yet. Routes under `/places` still answer 403 first while `placeReviews` is off, and routes under `/crews` answer 403 first while `crews` is off (existing guards).
- **Push type ids are UPPER_CASE:** `PATCH_EARNED`, `LEVEL_UP`, `AWARD_WON` (category `reviews`, "Reviews and points") and `CLUB_ELIGIBLE` (category `social`). `push.js` only accepts `^[A-Z][A-Z_]{2,31}$`, like every other push type. Data carries ids and names only.
- **Ledger idempotency is keyed on `userId`, not `username`.** A rider can change their username (`PATCH /me/username`), and the report can be rebuilt after late uploads. Ride reasons are idempotent per `(userId, rideId, reason)`; other reasons per `(userId, reason, ref)`. Responses carry `username` only, never a userId. `rideId` is the ride's `groupId`, so one ride groups in the history.
- **New reason `challenge_done`** (value from the challenge, e.g. +200). The design shows challenge points; they were missing from the reason list.
- **Point values are fixed in `road_cred.js` `POINTS` for now.** An admin editor for them is not built yet.
- **Verified km** means km from a track the server analysed (`statsSource: server`), with each ride capped at 3,000 km. A phone-only ride still counts as a finished ride, but adds no verified km. No speed check is used to judge a track: a speed check would make speed an input.
- **Finished ride:** the rider rode at least 1 km in the ride. **Group ride:** two or more riders rode at least 1 km. **Led or swept:** LEAD or SWEEPER (final role, or a `ROLE_CHANGED` event) on a group ride only; a solo ride's creator is not counted as leading. **Multi-day:** the ride reached trip day 2 (`tripDay >= 2`, set by the overnight halt).
- **Ride facts are recorded while `roadCred` is off**, so turning it on does not start from zero. Points, patch and level pushes, challenge rewards and awards only happen while it is on.
- **Ride points:** `pack_together` = a group ride where the rider reached the destination; `checkins_on_time` = the rider reached every planned stop (no time or speed is judged); `hosted` = the host of a group ride; `full_pack` = the host, and everyone reached the destination; `club_ride` = the ride belongs to a club (a crew ride invite, or an operator club ride) and the rider is a member; `checklist_done` = every item of the planned trip's checklist is ticked. `helped_rider`, `invite_rode`, `kudos_received`, `vote_award` and `setup_step` have values and caps in the ledger, but no caller yet.
- **All home.** A club ride counts as "all home" when every rider reached the destination (`destinationAllReachedAt`). Rides without a destination are counted neither way. Rides with an SOS or a crash (SOS, possible incident, incident check) are left out of both sides. No counted rides gives a share of 1.
- **Who sets join rules:** the admin **and co-admins** (`PUT /crews/:id/join-rules`), as the build prompt asked. This also applies to operator club crews. Allowed keys: exactly `minLevel`, `minKm`, `minRides`, `badgeIds` (Common or Rare ids, up to 5), `leadMinLevel` and `allowApprovalOverride` (default true). Any other key is refused with `400 BAD_JOIN_RULE`. A key that names safety, medical data, speed or the rider score (for example `sosCount`, `crashCount`, `medicalId`, `bloodGroup`, `maxSpeed`, `avgSpeedKmh`, `riderScore`) is refused with `400 FORBIDDEN_CONDITION`.
- **Where join rules apply:** `POST /communities/:id/join` (public and private) and `POST /clubs/join` (code or link). If the conditions are not met and `allowApprovalOverride` is true, the join becomes a join request (`202 { status: REQUESTED, reason: not_eligible, missing }`), even for a public community. Otherwise the join is refused with `403 { code: not_eligible, missing }`. Invites sent by the admins and approved requests skip the rules: the admins' own choice is the override. `leadMinLevel` is returned as `canLead` but is not enforced in live ride roles, because that is the live node's path.
- **Eligibility response** also carries `rules`, `member`, `canLead` and `allowApprovalOverride`. Badge conditions show as `key: "badge:<id>"`. Eligibility uses the rider's true counters, whatever their privacy settings, and the numbers go only to the rider who asked.
- **Privacy while `ridingPrivacy` is off:** every item reads as the default (`club`), and `PUT /me/road-cred/privacy` answers 404. The setting is stored on the user document (`ridingPrivacy`).
- **Rider card badges:** others see earned patches only, never a mystery or in-progress patch.
- **Awards (monthly, per club, computed from club ride records):** Sweeper of the month (most club rides swept), Pack host of the month (most club rides hosted) and Always there (most club rides ridden). A tie goes to whoever reached the count first. A month is settled once it has closed, and the winners get `AWARD_WON`. The current month shows the leaders unsettled.
- **Club challenge:** "20 group rides with everyone home this month" replaces the design's "zero missing-rider alerts", which would make a safety check cost something.
- **Reviews v2:** helpful votes allow one per rider per review, never on your own review, and up to 30 votes a rider can give a day. The writer gets +1 RP, capped at 10 a day. A delete is soft (`status DELETED`) and is hard-removed after 10 s; restore within 10 s brings it back with its points. Route filters on `/places/suggest`: `bikeParking` (bike_parking, covered_parking, safe_parking), `toilets` (clean_toilets, toilets), `openLate` (open_late), and `stays` adds stays. A report `reason` outside the list is refused with 400 while `reviewsV2` is on. The default `good_value` chip label is now "Worth the stop" in all three languages.

## Gateway build notes, round 2 (4 Dec 2026): the gaps the wave 1 and wave 2 screens need

Built behind the existing switches. New routes answer `404 { code: FEATURE_OFF, feature }` while their switch is off. New fields on existing answers are left out while the switch is off, and new request fields are ignored. All routes are WEB (`deploy/route_split.md`). No new push types: changes reach members as the existing `CREW_UPDATED` with `event: SETTINGS`. Tests: `gateway/test/club_redesign_362.test.js`.

### Endpoints

| Method and path | Switch | Who | Body / returns |
|---|---|---|---|
| `GET /crews/:id/join-rules` | clubJoinRules | members (non-member: 404) | `{ ok, crewId, rules: { minLevel?, minKm?, minRides?, badgeIds?, leadMinLevel?, allowApprovalOverride, updatedAt } \| null, allowApprovalOverride, canEdit }` |
| `PATCH /crews/:id` (club fields) | redesignV362 | admin and co-admins, operator clubs too | `{ look?, city?, houseRules?, requireRulesAccept? }` (shapes below). The answer's `crew` carries the club fields. Name, description, visibility and `membersCanCreatePolls` stay admin-only (`CLUB_MANAGED` for operator clubs). A body that mixes old and new fields needs the admin. |
| `POST /crews/:id/cover?zoom=&x=&y=` | redesignV362 | admin and co-admins | raw `image/jpeg\|png\|webp` bytes, up to 2 MB (413 `PHOTO_TOO_LARGE`, 415 `UNSUPPORTED_PHOTO`). The framing goes in the query because the body is the picture. 201 `{ ok, cover }`. The previous cover is removed. |
| `PUT /crews/:id/cover/crop` | redesignV362 | admin and co-admins | `{ zoom, x, y }` (or `{ crop: {…} }`). Reframes the cover without uploading it again. 409 `NO_COVER` when there is no cover. |
| `DELETE /crews/:id/cover` | redesignV362 | admin and co-admins | `{ ok, cover: null }` |
| `POST /crews/:id/rules/accept` | redesignV362 | any member | `{ ok, rulesAcceptedAt, rulesAccepted: true, rulesUpdatedAt }`; 409 `NO_RULES` |
| `PUT /crews/:id/chat/pin` | redesignV362 | admin and co-admins | `{ messageId }` → `{ ok, pinned }`. One pin at a time: a new pin replaces the old one. 404 when the message is not in this club's chat or has expired. |
| `DELETE /crews/:id/chat/pin` | redesignV362 | admin and co-admins | `{ ok, pinned: null }` |
| `GET /communities/discover?q=&city=&sort=` | redesignV362 (else both are ignored) | anyone | `sort` = `members` (default, the old order) \| `active` \| `friends` \| `new`; any other value → 400 `BAD_SORT`. Each row gains `look`, `city` and `coverUrl`, plus `friendsHere` and `ridesLast30Days` for public clubs and my own clubs only. The answer gains `{ city, sort }`. |
| `GET /crews/:id/requests` | clubJoinRules (eligibility), redesignV362 (rulesAccepted) | admin and co-admins | each row gains `eligibility: { meets, of, qualifies }` (only when the club has join rules) and `rulesAccepted` (bool) |
| `GET /crews/:id/road-cred` | roadCred | members | gains `roadPoints: { total, month, countedMembers, hiddenMembers }`. `level` was already there. |
| `GET /road-cred/values` | roadCred | signed in | `{ ok, values: [{ reason, points, variable, label, perDayMax, inDailyCap, ride }], dailyCap: { points: 300, reasons[] }, riderLevels: [{ n, name, needs }], clubLevels: [...], note }`. `needs` is cumulative: it includes every level below. |
| `POST /places/reviews` | reviewsV2 (else ignored) | the writer | gains `stay: { roomForRiders?, bikesSlept?, stayAgain? }`; the review views return `stay` while the switch is on |

### Shapes

- **Look:** `look = { stampInk: teal|rust|gold|null, ringText: string ≤ 28 \| null, accent: sunrise|monsoon|night|null }`.
  - A PATCH merges with the stored look. `look: null` resets it.
  - Unknown keys or values are refused with 400 `BAD_LOOK` and `key`.
  - `ringText` longer than 28, or failing the public text filter, is refused with 400 `RING_TEXT` and a `reason` (`TOO_LONG`, `NUMBER`, `LINK` or `LANGUAGE`).
  - The stamp inks equal the road_cred `UNLOCKS` stampInk ids; a test keeps them equal. Accents are the Club_EditClub board's names.
- **City:** a new stored field, `city` (≤ 40 characters, public text filter; 400 `BAD_CITY`).
  - Crews had no city before, so the discover city filter matches `crew.city` (case-insensitive, contains).
  - An operator club without a city falls back to its description ("… in <city>").
- **House rules:**
  - PATCH takes `houseRules: [string]`: 0 to 10 rules, each 1 to 140 characters, in order, checked with `public_ride.cleanText` (no phone numbers, e-mails, links, @handles or bad words). `requireRulesAccept` is a bool.
  - Errors are 400 `BAD_RULE` with `reason` (`NUMBER`, `LINK`, `TOO_LONG`, `LANGUAGE` or `EMPTY`) and `index`, and 400 `TOO_MANY_RULES`.
  - Stored as `houseRules = { rules[], requireAccept, updatedAt, updatedBy }`. `updatedAt` moves only when the text changes, so turning `requireAccept` on or off keeps the existing acceptances.
- **GET /crews/:id `crew`** (redesignV362) gains:
  - `look`, `city`;
  - `cover: { url, crop: { zoom, x, y }, updatedAt } | null`;
  - `houseRules: { rules[], requireAccept, updatedAt }`;
  - `rulesAcceptedAt`, and `rulesAccepted` (accepted at or after `houseRules.updatedAt`);
  - `canEditClub`.

  Member rows carry `rulesAcceptedAt` for the admin and co-admins only. The answer gains `pinned: { messageId, text, at, from: { username, displayName, avatarUrl }, pinnedAt, pinnedBy } | null`. `GET /crews` rows also carry the club fields. `GET /communities/:id` `community` gains `look`, `city`, `coverUrl` and `houseRules` for anyone who can find the club: the rules are public text so a rider can read them before joining.
- **Cover framing:** `{ zoom 1..8, x 0..1, y 0..1 }`, where x and y are the centre of the frame as a share of the picture. The default is `{ 1, 0.5, 0.5 }`. A value out of range gets 400 `BAD_CROP`.
  - Stored in the `avatars` collection (kind `crew_cover`, the club id as owner) with the same cleaner as the club picture, which removes EXIF and GPS. Up to 2048 px per side, because a cover is wide.
  - Served by `/api/avatars/:id`. Removed when the club is deleted.
- **Stay answers:**
  - `roomForRiders`: `plenty | tight | none`;
  - `bikesSlept`: `inside_covered | open_watched | street`;
  - `stayAgain`: `yes | maybe | no`.

  Every key is optional. An unknown key or value, or `stay` on a review whose category is not `stay`, gets 400 `BAD_STAY` (with `key`). Leaving `stay` out of an edit keeps the stored answers; `stay: null` removes them.

### Decisions (and why)

- **Accepting house rules to join.** When `requireAccept` is on and the club has rules, `POST /communities/:id/join` needs `{ acceptRules: true }`. Otherwise it answers 409 `RULES_NOT_ACCEPTED` with `houseRules`.
  - The join-condition refusal (403 `not_eligible`) comes first.
  - Acceptance is stored on the member, or on the join request; approving the request carries it to the member.
  - Invites and `/clubs/join` (operator codes) do not ask: an admin's invite is their own choice, like join rules. The app can still ask afterwards with `POST /rules/accept`.
  - While `redesignV362` is off, rules are never enforced.
- **Pin permission:** the admin and co-admins, the same riders who can already delete any message in the club chat.
  - Stored on the chat document (`pinned: { messageId, by, at }`).
  - A pinned message that is deleted, or expires after 90 days, reads as `null` and is cleared.
  - The pin also shows in `GET /chats/:chatId/messages` → `chat.pinned`. It is hidden from a rider who blocked, or was blocked by, its writer.
- **Discover privacy:** friend and ride counts are worked out only for public clubs and clubs I am in. Counting inside a private club would reveal who is in it and when it rides. Those rows get no counts and sort last for `friends` and `active`. `active` means hosted rides in the last 30 days, not cancelled. There is no `closest` sort: clubs have no stored location.
- **"Meets N of M":** counts only (`meets`, `of`, `qualifies`), never the rider's km, rides, level or points, whatever their privacy settings.
- **Club Road points total:** the sum over members whose `roadPoints` audience is `club` or `everyone`. Members who show them only to friends or to themselves are left out for every viewer, including themselves: a per-viewer sum would let anyone work out a hidden number by subtraction. `hiddenMembers` says how many were left out.
- **Values table:** built from `road_cred.js` `POINTS`, `REASON_TEXT` and `CAPS`, and a test pins it to `POINTS`. `challenge_done` and `takeback` are `variable: true` with `points: null`. `setup_step` shows its default of 5.
- **Open questions:**
  - Should a club's stamp ink be gated by level? The Club_EditClub board says "Unlocked: Rust ink". Not built: any listed ink is accepted.
  - The Rev_StayReview board shows "+25 RP" for a stay review. There is no such reason in `POINTS`; a stay review earns the normal `review` points.
