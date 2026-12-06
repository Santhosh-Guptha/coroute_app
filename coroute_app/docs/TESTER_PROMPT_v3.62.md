# CoRoute 3.62: test plan for the testing team

**Build:** CoRoute 3.62.0 (10053). Install it from the Play Console internal testing track, or from the APK the owner shares. Uninstall any local or debug build first.
**Server:** the 3.62 gateway on **staging**. The release team confirms it is live before testing starts. Against the production 3.59 server, the new screens are empty or show errors; that is expected, so don't report it.
**Branch for the release team:** `feature/v3.62-redesign` on GitHub (commit `ff2e2d5` or later).

Please read sections 1 to 3 before you start. Every test has an ID; use that ID in your bug reports.

---

## 1. What is new in 3.62 (in plain words)

1. **Two layouts.** "Bold" is the default: big headings and bright cards. "Calm" is quieter. Every tab follows the choice: Home, Explore, Ride, Community, Chat, Profile and Settings.
2. **Text size inside the app.** Settings → Appearance & language → Text size: Match my phone, Small, Standard, Large or Largest. Screens and buttons should never look cramped.
3. **Club and community rides.** A crew or club can host a ride with these details:
   - a budget estimate (nothing is paid in the app);
   - conditions;
   - from / to and a meet point;
   - seats, approvals and a waitlist;
   - roles: lead, middle and sweeper.
4. **Pillion seats.** A rider can offer the empty seat on their bike, and someone else can join the ride as that rider's pillion. The bike's rider says yes or no.
5. **Feed.**
   - A community feed: communities post trips and updates.
   - A rider feed: finished rides with the route, photos, route questions, likes, comments, save route and share.
   - Following, Upcoming trips, "Interested", and early join for followers.
6. **Trip planner.** Up to 14 days, with stops and stays per day, a carry list (Required / Suggested items), and a Plan B.
7. **Operators.** Tour companies, rental tours and riding schools get:
   - a business page;
   - trips with several departures;
   - a trip lead and a backup lead;
   - a web console for creating trips;
   - Operator mode in the app for running them.
8. **No payments anywhere.** Not for communities, not for operators, not on the website. The app must never show prices, fees, "Pay" or "Book now" buttons, or links to payment pages.

---

## 2. Rules for testers (must follow)

- **Test accounts only.** Use the test accounts the owner gives you; never your real account. For SOS and crash tests, the emergency contacts must be **other testers' phones**, never family. Never call 112 for a test.
- **Ride tests:**
  - do them in a safe, empty place, or as a passenger with someone else riding;
  - never operate the phone while riding;
  - do not ride fast to test anything.
- **Personal data:**
  - Do not put real phone numbers, e-mails, medical details or home addresses in posts, ride descriptions or bug reports.
  - Crop or blur them in screenshots, together with exact locations on maps.
- **Payment text is a stop bug.** If you see a price, fee, "Pay", "Book", "₹" next to a trip, or a payment link, report it as **Blocker** at once.
- **Safety bugs come first.** Any problem with SOS, crash detection, emergency texts or Medical ID is a **Blocker**. Report it straight away; don't wait for the end of the day.

---

## 3. Setup

**People (4 testers, or 4 accounts on 4 phones):**

| Name in this plan | Role |
|---|---|
| **Host** | Admin of a test crew / club, level 2 or higher (the owner sets this up) |
| **Rider** | A member of that crew |
| **Pillion** | A friend of Rider; not in the crew at first |
| **Operator** | Staff of a verified test operator (the owner sets this up); also has access to the web console |

**Phones:**
- Android 10 to 15, at least one small phone (about 5.5 inch) and one big phone.
- Test in light and dark mode.
- Test three phone text sizes: normal, one step bigger, and the largest (Android Settings → Display → Font size).

**Before each round:** clear the app's data or reinstall it, sign in, and allow location and notifications when asked.

---

## 4. Test cases

**Results:** for each test, write **Pass**, **Fail** (with a bug ID) or **Blocked** (and why).

### A. Layouts (Bold / Calm)

| ID | Steps | Expected |
|---|---|---|
| A1 | Fresh install, sign in | The app opens in **Bold**. Home shows the big "The road is calling" card and "Kick-start a ride" |
| A2 | Settings → App → Layout → pick **Calm** | Every tab changes at once (Home, Explore, Ride, Community, Chat, Profile, Settings). No restart is needed |
| A3 | Close the app fully and reopen it | It stays on Calm |
| A4 | Sign out, sign in as another tester on the same phone | That tester gets their own choice (Bold if they never changed it) |
| A5 | In each layout, open every tab in light and in dark mode | No text runs off the screen, nothing overlaps the status bar, and all text is readable |

### B. Text size (new)

| ID | Steps | Expected |
|---|---|---|
| B1 | Settings → Appearance & language → Text size | Five choices. **Match my phone** is selected |
| B2 | Pick **Small**, then **Standard**, **Large**, **Largest** | The text changes everywhere straight away, including on pages already open |
| B3 | Set the phone font to the largest and keep the app on **Match my phone**. Open a club ride page, Requests and roster, Pillions, Settings and the trip planner | Labels and values are never cut off with "…". When two buttons don't fit side by side, they stack full width instead of wrapping to two lines. Nothing overlaps |
| B4 | With the phone font at the largest, pick **Standard** in the app | The app uses standard size even though the phone is set large |
| B5 | Home search: type "text size" or "font" | It finds Appearance, which has Text size |
| B6 | Turn TalkBack on and go through Text size | Each choice is read out with its description and can be selected |

### C. Hosting a club / community ride (Host)

| ID | Steps | Expected |
|---|---|---|
| C1 | Community → your club → Rides → **Host a crew ride** | An 8-step flow: basics, where and when, who can come, budget, conditions, plan, safety, review |
| C2 | Step 1: leave the name empty and press Next | You can't continue, and the screen says what is missing |
| C3 | Step 2: pick a date more than 6 months ahead | Not allowed |
| C4 | Step 3: as a club level 2+ admin, check the options | Crew only / Crew + friends / Public. Public says "The first public ride is checked first" |
| C5 | Step 4: budget, fill in fuel 500 and stay 1200 | It shows as an **estimate per rider**, with the line "Nothing is collected in CoRoute". No Pay button anywhere |
| C6 | Review → **Publish the ride** | The ride page opens and shows "You are hosting", the date, the meet area and the destination |
| C7 | As **Rider** (crew member), open the club's Rides | The ride is listed |
| C8 | Host: **Edit or cancel** → change the time | Riders who are in get a notification about the change |
| C9 | Host: cancel the ride with a reason | Everyone who asked or is in gets a notice. The ride shows as cancelled |
| C10 | Host a **Public** ride for the first time | It waits for a check and does not appear in Explore until approved (the admin approves it on the web admin) |

### D. Asking for a seat, the waitlist and the roster

| ID | Steps | Expected |
|---|---|---|
| D1 | Rider: open the ride → ask to join with a short note, tick the conditions | The Host gets a notification. The Rider sees "Asked" |
| D2 | Rider, before being let in: look for the exact meet point | **Not shown** ("Shown to riders the host lets in"). Only the meet area is visible |
| D3 | Host: Requests and roster → Asking → **Let in** | The rider moves to "In" and the seat count goes down by one. The Rider gets a notification and now sees the exact meet point |
| D4 | Host: "Not this time" on another request | That rider gets a polite notice. Nothing else about them is shown |
| D5 | Fill every seat, then let a 4th tester ask | They are offered the waitlist. When someone leaves, the first person on the waitlist gets the seat or a hold, with a notification |
| D6 | Host: set roles (Lead, Sweeper) in the roster | Roles show on the ride page and in the live ride |
| D7 | Anywhere on these screens | Riders appear by **short name** (like "Kiran S."), never by @username. No phone numbers or e-mails |
| D8 | Host: Message riders → "Everyone who is in" | Only those riders receive it |

### E. Pillion seats

| ID | Steps | Expected |
|---|---|---|
| E1 | Host: create a ride with **Pillion seats on this ride** switched on | The ride page shows pillion seat info |
| E2 | Rider (in the ride): offer the seat on their bike (choose who can see it: friends / crew mates / ridden with) | The offer is saved. Host → Pillions shows one more pillion seat free |
| E3 | Pillion (a friend of Rider): open the ride → **Join as pillion** → pick Rider's seat | The 18+ confirmation is asked. The request goes to **Rider** (the bike's rider), not to the Host |
| E4 | Rider: say **No** | The Pillion gets a polite notice. The seat is free again |
| E5 | Repeat, and Rider says **Yes** | The Pillion is in and is part of the trip plan (chat, checklist). Host → Pillions shows the pair |
| E6 | Host: split the pair | Both are told. The seat is free |
| E7 | The pillion counts at the top of Host → Pillions | "X of Y bike seats taken" and "X of Y places taken" agree with "N in" on Requests and roster (the host is not counted) |
| E8 | **Safety, in a safe place:** Rider starts the ride with the Pillion seated, then triggers a test crash alarm on the Rider's phone (the method from the safety test guide) | The countdown and alarm work as before. The Pillion is asked first in the "Are they OK?" check, and the Rider can still cancel within 10 seconds. The SOS / emergency texts go to the Rider's contacts when not cancelled. **No extra delay** compared with 3.61 |

### F. Feed

| ID | Steps | Expected |
|---|---|---|
| F1 | Community → **Feed** | Tabs: Following, Riders, Upcoming trips, Communities. An Emergency button is always visible |
| F2 | Host (club admin): post an update to the club | Followers see it in Following |
| F3 | Rider: finish a short test ride, then post it with the route and a photo | The post shows the route. **The start and end of the route are hidden near home** (if a private place / privacy zone is set) |
| F4 | Photo with a number plate | The plate can be blurred before posting ("Check your photo"). It is never posted unblurred if you blurred it |
| F5 | Another tester: like, comment, **save route** | Likes and comments appear. The saved route shows in Saved routes and can start a trip plan ("Ride this route") |
| F6 | Comment with a phone number or a link | It is blocked or hidden with a plain message |
| F7 | Report a post (reasons include a minor in the photo, and "This is a paid tour") | The report is accepted. After review, the admin can hide it |
| F8 | Default audience of a new rider post | **Followers + friends**. "Public" has to be chosen per post |
| F9 | Share a post outside the app | The share card opens with no personal data on it |

### G. Upcoming trips, interest, early join, notices

| ID | Steps | Expected |
|---|---|---|
| G1 | Explore → **Upcoming trips** (also Feed → Upcoming trips) | Community rides and operator trips by date. Filters: date, distance, kind, Pillion seats open, Operator trips |
| G2 | Follow a community that has a future trip | It appears in Upcoming trips |
| G3 | Tap **Interested** on a future trip | The host's interest count goes up by one. You get notices about that trip |
| G4 | Host turns on **Early join** (48 hours, followers / past riders) | Followers can ask before others; **at most 60 % of seats** go early. After 48 hours, everyone can ask |
| G5 | One community posts more than 3 trips in a day | A follower gets at most **3 notices a day** from that community. Safety alerts are never limited |
| G6 | Settings → notifications for communities | A rider can change or turn off community notices |

### H. Trip planner

| ID | Steps | Expected |
|---|---|---|
| H1 | Plan a trip → multi-day | Up to **14 days**. 15 is not allowed |
| H2 | Add stops and a stay for each day | Each day shows its stops in order. The stay shows per night |
| H3 | Carry list: add items, mark some **Required** | Up to 40 items with categories. Riders who join see the list and tick their items. Required items show on the pre-ride checklist |
| H4 | Use a template (for example a 2-day ghat trip) | The days, stops and carry list are filled in, and can be edited |
| H5 | Joining for some days only | Off by default. The host can switch it on |
| H6 | Host or lead: switch to **Plan B** (for example rain) | Everyone in the trip is told at once |
| H7 | Each ride day | Each day starts as its own live ride |
| H8 | Edit the plan after riders joined | Riders get "Trip plan changed" |

### I. Operators (Operator account + web console)

| ID | Steps | Expected |
|---|---|---|
| I1 | Web: operator console → create a trip with 2 departures (one within 60 days, try one beyond) | Departures more than 60 days ahead are refused. The trip page is created |
| I2 | Trip page in the app (as Rider) | Business name, trip details, departures, and the trip lead's short name. **No prices.** Only this neutral line: "The operator will share any trip arrangements with you directly." |
| I3 | Rider: ask for a seat on a departure | Staff see the request in the console / Operator mode and confirm it. The Rider is told |
| I4 | Assign a **trip lead** and a backup lead | The lead must be Road captain or higher. The lead sees the lead view in the app |
| I5 | Weather: **move** a departure to another date | Riders get one tap to move; their seat is held for 24 hours |
| I6 | Cancel a departure | Every rider who is in **and every confirmed pillion** is told |
| I7 | Operator pillions (if the operator turned them on) | Only the rider's friends can be pillions, and the pillion must say yes. Both see "waiting" until they do |
| I8 | 3 open reports on a public operator trip | The trip pauses until an admin reviews it. A ride that is already live is **never** paused |
| I9 | During a live operator ride, the Rider presses SOS (test contacts!) | Only while the SOS is open, the lead and the backup lead see the rider's emergency contact and Medical ID. Before and after the SOS they don't |
| I10 | Operator live board | Shows riders and check-in. **No speeds anywhere** |
| I11 | Website (operator apply page, public trip pages) | No prices, no pay or book buttons. Public ride pages show the **area only**, never the exact meet point |

### J. Privacy checks (on every screen you visit)

| ID | Check | Expected |
|---|---|---|
| J1 | Names | Short names everywhere ("Kiran S."). Never a username as the main label; "Rider" if no name is set |
| J2 | Positions | No rider's live position is shown to anyone before a ride starts |
| J3 | Meet points | The exact meet or pickup point is shown only after the rider is let in |
| J4 | Explore with location on | Rides near you work. Your exact location is not shown to others |
| J5 | Privacy policy (the Privacy Policy link in Settings or on the sign-in screen) | It has lines about the trip planner, the feed, pillion consent, operator SOS access and Upcoming trips |

### K. No payments (check on every screen and on the website)

| ID | Check | Expected |
|---|---|---|
| K1 | Host flow, ride page, trip planner, operator trip, feed, Explore | No ₹ prices next to trips, no "Pay", "Book", "Buy", "Fee" or "Deposit". Budget lines are estimates with "Nothing is collected in CoRoute" |
| K2 | Expenses split after a ride | It still works as in 3.61 (riders settle among themselves) |

### L. Safety regression (must all pass; any failure is a Blocker)

Use only test contacts. Follow `docs/SAFETY_DEVICE_TESTS.md` for the exact methods.

| ID | Steps | Expected |
|---|---|---|
| L1 | Hold **SOS** for 3 seconds on Home, the ride cockpit and the Feed | The SOS starts from every place. The group and the test contacts are alerted |
| L2 | SOS with mobile data off | Emergency texts still go out from the SIM |
| L3 | Test crash alarm, don't answer | The countdown, alarm and texts happen as in 3.61. Calm Alerts checks work |
| L4 | Medical ID on the lock screen | It opens without unlocking |
| L5 | "Emergency? Call 112" on the sign-in and start screens | Visible at every text size and in both layouts (don't actually call) |
| L6 | Switch layouts and text sizes during a ride | The cockpit, SOS button and alerts still work and stay visible |
| L7 | Community notice limits / quiet settings | Never mute SOS, crash or emergency alerts |

### M. Notifications

| ID | Steps | Expected |
|---|---|---|
| M1 | Each event above that says "gets a notification" | It arrives, and tapping it opens the right screen (the ride page, the request, the trip, the post) |
| M2 | App closed / phone locked | Notifications still arrive. Safety alerts stay loud and on top |

### N. Upgrade and switches

| ID | Steps | Expected |
|---|---|---|
| N1 | Install 3.61 and sign in, then update to 3.62 over it | You stay signed in. Rides, trips, chats and settings are kept. The layout is Bold |
| N2 | (Release team) Admin turns OFF the new switches (`clubRidesV2`, `communityRidesV2`, `pillionSeatsV2`, `communityFeed`, `riderFeed`, `tripPlanner`, `operatorsV2`, `homeStoriesV3`) | Those features disappear cleanly and the app behaves like 3.61 in those places. No errors or empty boxes |
| N3 | No internet: open the club, ride page and trip | Saved data shows with an offline note. Actions are queued and sent when the internet is back |

---

## 5. How to report a bug

One bug per report, with this template:

```
ID of the test:      (e.g. D3)
Title:               short, e.g. "Let in does not lower the seat count"
Severity:            Blocker (safety, payment text, data leak, crash) / Major / Minor / Cosmetic
Phone + Android:     e.g. Redmi Note 12, Android 14
App layout + text:   Bold or Calm; light or dark; phone font size; in-app Text size
Account role:        Host / Rider / Pillion / Operator
Steps:               1. ... 2. ... 3. ...
Expected:            ...
What happened:       ...
Screenshot / video:  (crop or blur personal data and exact locations)
Time it happened:    (so the server logs can be checked)
```

**At the end of each day,** send the results table (test ID → Pass / Fail / Blocked) to the owner.

---

## 6. Sign-off

3.62 can go to production only when:
- every test in **L (safety)** and **K (no payments)** passes on at least 3 phones;
- there are no open Blockers;
- the owner gives the release go.
