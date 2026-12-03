# Push notification catalogue (v3.64)

Every user-relevant event and how it reaches a phone whose app is closed. Source of truth in code:
`gateway/src/push_catalogue.js` (category, priority, TTL, quiet / lock rules), texts in the sending module,
app routing in `lib/domain/notify/push_routing.dart`, channels in `CoRouteMessagingService.kt`.

55 push types: 31 existed before this round (incl. the planned-trip pushes), 23 added in round 2, 1 (TRIP_CHAT) in round 3.

## Rules for every push
- One send path: `PushService.notifyUsers` (FCM data-only). Text = first names / usernames, ride and community
  names. Never a phone number, e-mail, medical detail or position (push.js filters data too).
- Preferences (`GET/PUT /api/me/notification-prefs`, `src/notification_prefs.js`): 9 categories, all on by default.
  Safety cannot be turned off. `lockOn` kinds (security, Ride started, regroup, trip cancelled) ignore the switch.
- Quiet hours (default ON, 22:00-05:00, rider's time zone): pushes arrive silently (`silent=1`, "Quiet hours"
  channel, no sound) unless `quietExempt` (safety, regroup, join request, lead change, live weather, 1 h trip
  reminder, Ride started, security). Planned-trip pushes keep their own quiet queue (src/trip_plans.js).
- Blocked: a push caused by a rider who blocked me / I blocked (`fromUserId`) is not sent.
- De-dup: the same `eventId` reaches a rider once per 10 min. Throttle: 30 pushes / 10 min per rider (not safety).
- Digests: route changes (10 min per ride) and "interested in your community ride" (30 min per ride) send the first
  at once and one summary at the end of the window ("Kiran and 3 more are interested").
- Live-ride pushes go only to riders with no live socket (`skipConnected`); the open app shows the event itself.
- Admin switch `pushNotifications` stops everything except safety (unchanged).

## Catalogue
Legend: E = existed, N = new now. Q = quiet-exempt, L = sent even when the category is off.

| Type | Who | When | Tap opens | Buttons | Channel | Flags | St |
|---|---|---|---|---|---|---|---|
| GROUP_SOS / _RESOLVED | riders of the ride without a socket | SOS raised / closed | Home (ride restores) | - | SOS alerts (alarm) / Group alerts | Q L, urgent | E |
| RIDE_INVITE | invited friend / crew member | invited to a live ride | Ride invite | - | Ride invites (high) | | E |
| RIDE_JOIN_REQUEST | ride owner + ride head | a rider asks to join | Live ride | - | Ride updates | Q | N |
| RIDE_REGROUP | riders (not the caller) | regroup called | Live ride | - | Ride updates | Q L | N |
| RIDE_LEAD_CHANGED | the new ride head | lead handed over | Live ride | - | Ride updates | Q | N |
| RIDE_ROLE_CHANGED | the rider whose role changed (manual) | role set | Live ride | - | Ride updates | | N |
| RIDE_ROUTE_CHANGED | riders (not the editor) | stop added / route edited | Live ride | - | Ride updates | digest 10 min | N |
| RIDE_PAUSED / RIDE_RESUMED | riders | pause / resume | Live ride | - | Ride updates | | N |
| RIDE_WEATHER | riders | material weather change ahead (rain, storm, cold, wind, fog) | Live ride | - | Ride updates | Q | N |
| RIDE_ENDED | riders | ride ended | Ride history (summary, rate the ride) | - | Ride updates | | N |
| TRIP_INVITE ... TRIP_MESSAGE (14) | see docs/trip_plans_api_v364.md | planned trips | Trip page | per type | Trip plans | own quiet queue; STARTED / CANCELLED L | E |
| CHAT_MESSAGE | the other chat member(s) | message (not while riding) | Chat | - | Messages | | E |
| TRIP_CHAT | trip chat writers (host, co-hosts, going, maybe), not the writer | trip chat message (not while riding; not when the trip is muted; never across a block) | Trip page + trip chat | - | Trip plans | digest 10 min per trip | N |
| FRIEND_REQUEST | the rider asked | request | Friends | Accept / Not now | Friends | | E (buttons N) |
| FRIEND_ACCEPTED | the requester | accepted | Friends | - | Friends | | E |
| CREW_INVITE | invitee | community invite | Communities | Accept / Not now | Friends | | E (buttons N) |
| CREW_JOIN_REQUEST / _APPROVED | admins / the rider | join request / approved | Community | - | Friends | | E |
| CREW_ROLE_CHANGED | the member | made admin / role changed | Community | - | Friends | | N |
| CREW_REMOVED | the member | removed from a community | Communities | - | Friends | | N |
| CREW_DELETED | members | community closed | Communities | - | Friends | | N |
| CLUB_ELIGIBLE | a rider who asked "remind me when I qualify" (v3.62) | a finished ride makes the rider meet the club's join conditions | Club page | - | Friends | | N |
| POLL_CREATED | members | new poll | Community | - | Community rides | | E |
| CREW_RIDE_NEW | members | new community ride | Community | - | Community rides | | E |
| CREW_RIDE_ANSWER | organiser | a rider is interested | Community | - | Community rides | digest 30 min | N |
| CREW_RIDE_CANCELLED | riders who were interested | ride cancelled | Community | - | Community rides | | N |
| REVIEW_MODERATED | review writer | review hidden / shown again (points taken back / returned) | My profile | - | Reviews and points | | N |
| PATCH_EARNED | the rider (v3.62 road cred) | a new patch is earned | Patch reveal | - | Reviews and points | | N |
| LEVEL_UP | the rider (v3.62) | a new rider level | Levels | - | Reviews and points | | N |
| AWARD_WON | the winner (v3.62) | a club month closes and the rider won a monthly award | Awards | - | Reviews and points | | N |
| SECURITY_NEW_DEVICE | account owner | sign-in on a new device (not the first) | Account (sessions) | - | Account and security | Q L | N |
| SECURITY_PASSWORD_CHANGED / _EMAIL_CHANGED | account owner | changed | Account | - | Account and security | Q L | N |
| SECURITY_MFA_CHANGED | account owner | 2-step on / off | Account | - | Account and security | Q L | N |
| SECURITY_RECOVERY_USED | account owner | recovery code used | Account | - | Account and security | Q L | N |
| SECURITY_ACCOUNT_LOCKED | account owner | too many wrong sign-ins | Account | - | Account and security | Q L | N |
| EMAIL_CONFIRM_REMINDER | older unconfirmed accounts | 5 days and 1 day before the 7-day grace ends | Home (banner) | - | Account and security | | N |
| DIAG_LOG_REQUEST | the rider | support asked for the app log | Home | - | Account and security | | E |
| SUBSCRIPTION_ACTIVATED / _EXPIRING / _EXPIRED / _REVOKED | the rider | plan changes (neutral text, no price, no "renew") | plan re-read | - | Plan reminders | | E |
| APP_UPDATE | phones on an older known build | admin raises "latest build" (once per build) | Play Store page | - | News and updates | | N |
| NEWS | opted-in riders | admin campaign | admin-chosen target | - | News kinds channels | | E |

## Considered, not pushed (and why)
- Rider joined / left a live ride, low battery, separated, overspeed: shown live in the cockpit; a push for each
  would be noise. Separation / stopped-for-long already raise in-app group alerts and SOS escalation.
- "How was it?" stop review prompt: detected on the phone (stop_dwell.dart); shown in the app after the stop,
  not a server push (the server never sees the stop until the rider reports it).
- Review points earned: shown at once in the review thank-you; a push would repeat it (moderation pushes say
  when points are taken back or returned).
- Community posts, likes, replies, mentions: no such feature in the app (communities have rides, polls, chat).
- Emergency contact changed: the contact is a phone number outside the app; the account owner gets the
  security e-mail. Guardian alerts use the separate guardian channel (src/guardian_push.js, unchanged).
- Payment success / failure: Play policy keeps payment talk out of the app; the plan notices above are neutral
  and the website / e-mail handles payments.
- Operator bookings: operator console notices (web); riders get the club broadcast as NEWS.

## Device QA
1. Settings > Notifications: Safety switch is locked; turn Community off, then a community poll sends nothing.
2. Quiet hours 22:00-05:00: a friend request at 23:00 arrives without sound on "Quiet hours"; a regroup call or a
   group SOS still rings.
3. Friend request notification: Accept answers it and opens Friends; Not now declines.
4. Community invite notification: Accept joins.
5. App closed, in a ride: owner gets "X asked to join"; riders get Regroup, Paused / moving again, a weather
   warning, "Your role is now sweeper", and "<ride> ended. Your ride summary is ready".
6. Change password on the website: the phone gets "Password changed" (also at night, with sound).
7. Admin sets latest build higher: a phone on the older build gets "CoRoute update available" once; the tap opens
   the Play Store.
8. Older unconfirmed account: reminders 5 days and 1 day before the deadline.
9. Android 13+ with notifications denied: the Notifications screen shows "Turn on notifications".
10. Block a friend: their chat messages no longer push.
