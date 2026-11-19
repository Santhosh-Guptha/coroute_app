# Profiles everywhere (v3.64)

Owner's ask: other riders can see profile pictures and cover photos, and wherever a person appears the app shows
their picture and a tap opens their profile.

## Decisions
- **One person card** for every API that shows another rider (`gateway/src/people.js`):
  `{userId?, username, displayName (first name only), avatarUrl | null, unavailable?}`.
  - A block either way, a deleted or a suspended account: `unavailable: true`, "Rider", no username, no picture,
    no profile.
  - `userId` is sent only where riders already share a ride, trip plan, crew or chat. Public lists such as place
    reviews and leaderboards never carry it, because ids are readable (`usr_<name>`).
  - Never e-mail, phone, medical details, emergency contacts, plan or positions.
- **Public profile**, shown to any signed-in rider who is not blocked:
  - Everyone sees: picture, cover, username, first name, "Rider since", crews in common (up to 3 names + count),
    mutual friends, and trips / km. A rider can hide the totals with **Show my ride totals to everyone**
    (`PATCH /me/privacy/public-stats`).
  - Friends (and the rider) also see riding hours, score, level and rides together.
  - Blocked by me: a bare card with Unblock. Blocked by them, unknown or suspended: 404.
- **Profile by id** (`GET /users/id/:userId/profile`) only with a shared context: friends or a request between us,
  or `?group=` / `?trip=` / `?crew=` that both belong to. Otherwise 404, so ids can't be used to map people.
- **Actions** come from the gateway (`actions`):
  - add_friend, accept_friend, cancel_request, message (friends), invite_to_trip, remove_friend, unblock, block,
    report.
  - Report (`POST /users/:username/report`): reasons abuse, unsafe_riding, fake_profile, inappropriate_photo,
    spam, other, plus an optional 300-character note. One per reason per day and 10 a day; admins list them at
    `GET /admin/user-reports`; erased with the account.
- **Images**: `/api/avatars/<id>` and `/api/covers/<id>`, `Cache-Control: private, max-age=86400, immutable`. A new
  upload gets a new id, so caches never show an old picture. Served only to signed-in riders, never to someone the
  owner blocked.
- **Over the live ride** a profile opens as a sheet (90% height); the cockpit stays underneath and the ride is never
  left. Elsewhere it opens as a full screen.
- **Map markers keep the bike** (3.55 design). The rider's picture is a 16 px circle in the name pill, never over
  the bike, so SOS / stale / stopped cues stay visible. In lists the safety ring (red on SOS) stays around the
  picture.

## App building blocks
- `lib/domain/social/person_ref.dart` (pure, tested in `test/person_ref_364_test.dart`) holds:
  - `PersonRef`: the person card;
  - `profilePath` (by username, or by id + context);
  - the open mode (sheet over the ride);
  - action order, report reasons and cover paths.
- `lib/presentation/widgets/person.dart` holds:
  - `openPersonProfile`;
  - `PersonAvatar` (at least 44 px to tap; semantics "Open X's profile");
  - `PersonTile`, `PersonChip`;
  - `GroupRiderAvatar` (a rider of the current ride by id, with the status ring kept).
- `RiderProfileScreen`, also reachable through `RiderProfileScreen.at(path:)`, has:
  - a cover header and the picture;
  - chips (relation, rider since, mutual friends) and crews in common;
  - totals, with friends-only extras;
  - rides together (friends);
  - actions: Add friend, Accept, Message, Invite to a trip (pick one of my plans), Remove friend, Unblock, Block,
    Report;
  - sheet mode.

## Audit: where people appear

| Place | Before | Now |
|---|---|---|
| Ride rider card (sheet over cockpit) | initials avatar; @username line opened a full screen | picture with status ring, tap opens the profile as a sheet; @username opens the sheet |
| Cockpit HUD group list | coloured initial | picture inside the rider's map colour (red ring on SOS); the row opens the rider card |
| Cockpit compact rider tiles (settings card) | initials | picture in the rider's colour |
| Host's rider management sheet | initials | picture, tap opens the profile sheet |
| Cockpit map markers | bike + name pill | bike + small picture in the name pill (photos loaded once per ride) |
| Trip plan page: riders | first names in text lines | Going / Maybe / Invited lists with pictures and @username; tap opens the profile (shared trip) |
| Trip invitation (link / push / code) | host first name | host picture (opens profile) + first name |
| Trip start sheet | dots + names | pictures with a status dot |
| Gateway trip detail / preview | `firstName` only | + `username`, `avatarUrl`, `unavailable`; `host` card (no id in the preview) |
| Crew chat bubbles | name above the bubble | writer's picture beside the first bubble of a run, opens the profile |
| Direct chat header | picture | picture opens the friend's profile |
| Chat list | picture | unchanged (the row opens the chat) |
| Crews: members, invites, ride invites | picture + profile (3.55) | unchanged (already pictures, opens profile) |
| Community feed / friends / requests / search / suggestions | picture + profile (3.55) | unchanged; the profile now shows the cover and more |
| Place reviews (place card) | first name | writer's picture + first name; tap opens the profile (`author` card, no id, discoverable riders only) |
| Leaderboard | usernames | rows open the profile |
| Trip report "Rode with" | initials | pictures with ride colours (past ride) |
| Ride replay / trip history dots | coloured dots | unchanged (map dots; too small for pictures) |
| `/convoys/:groupId/usernames` | username + picture | + first name; blocks either way hide the card |
| Public rides near me / safe contact | no identity (by design) | unchanged: strangers, no pictures or names |
| Guardians, emergency contacts | contacts, not app profiles | unchanged |
| Admin screens | admin user detail | unchanged (admins use the admin rider detail) |

## Device QA
1. Rider A uploads a picture and a cover. Rider B, not a friend, opens A from:
   - the ride card;
   - the trip page;
   - a place review;
   - the leaderboard;
   - a crew chat.

   B sees the cover, picture, first name, "Rider since" and trips / km.
2. A turns off "Show my ride totals to everyone": B no longer sees the totals. B becomes A's friend: totals, hours
   and score show.
3. A blocks B: B gets "This rider's profile isn't available" and no pictures of A anywhere. A sees B as "Blocked"
   with Unblock.
4. During a live ride, tap a rider's picture in the rider card: the profile opens as a sheet; closing it returns to
   the cockpit with the ride running. An SOS rider still has the red ring and the red bike cue on the map.
5. Report from a profile: the reason sheet works, a second report with the same reason the same day is accepted
   quietly, and the admin list (`/admin/user-reports`) shows it.
6. Invite to a trip from a profile: pick a plan; the rider gets the invitation push.
7. Poor network: lists show initials and swap to pictures when they load; the map pills show names only until the
   pictures load.
