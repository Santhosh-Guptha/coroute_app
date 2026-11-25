# v3.64 Device info for support: privacy policy and Play Data safety

## What the app sends (by default, not shown in the app)

At sign-in and app start, only when something changed (or at most once a week), the app sends
`POST /api/me/device-profile` with a small description of the phone:

| Field | Example | Why |
|---|---|---|
| platform, manufacturer, model | android, Google, Pixel 7 | Maker-specific background limits (screen-off tracking) |
| osVersion, sdkInt, cpuAbi | 15, 35, arm64-v8a | OS behaviour, crash triage |
| appVersion, appBuild | 3.64.0, 10036 | Which build a rider uses |
| locale, timeZone, tzOffsetMin | en_IN, IST, 330 | Times in support replies, wording |
| screenWidthDp/HeightDp, pixelRatio, textScale | 411, 914, 2.63, 1.0 | Layout problems |
| locationPermission, backgroundLocation, notificationPermission | always / whileInUse / denied | "Positions stop", "no alerts" |
| batteryOptimizationExempt, powerSaveMode, fullScreenIntent | false, true, true | Background and alarm problems |
| hasAccel, hasGyro | true | Crash detection capability |

**Never collected:** IMEI, serial number, Android ID, advertising ID, phone number, contacts, installed apps,
account names, location. The gateway whitelists the fields again on arrival and refuses any value that looks
like an identifier (`gateway/src/device_profile.js`).

**Where it is kept:** on the rider's session record (per install) and as the last profile on the account.
Visible only to the CoRoute admin (rider detail) and the support dossier tool. Deleted with the account.

## Privacy policy text (add under "Information we collect")

> **Device and app information.** To keep safety features working and to help when something goes wrong,
> the CoRoute app sends basic information about your phone: its maker and model, operating system version,
> app version, language and time zone, screen size, and whether CoRoute has location, background location and
> notification permission, battery-optimisation exemption and power-saving mode. We do not collect your phone's
> IMEI, serial number, advertising ID, phone number, contacts or list of apps. This information is used only for
> support and to fix problems, is visible only to the CoRoute support team, and is deleted when you delete your account.

## Google Play Data safety answers

- **App info and performance → Diagnostics:** Collected: Yes. Shared: No. Processed ephemerally: No.
  Required (users can't turn it off): Yes. Purpose: App functionality, Analytics (troubleshooting).
- **App info and performance → Crash logs:** unchanged (existing diagnostics upload).
- **Device or other IDs:** No (the install id / device key are random or keyed hashes used only for the
  ride lock; already declared as before if listed; this feature adds none).
- **Encrypted in transit:** Yes (HTTPS). **Users can request deletion:** Yes (account deletion).

## v3.64 ride diagnostics sent automatically (Settings > Diagnostics > "Send ride diagnostics automatically", default on)

**What:** after a ride of 10 minutes or more, the app sends that ride's diagnostics log (the same privacy-safe
log as "Send logs to CoRoute": no names, phone numbers, e-mails, messages, medical data or tokens; positions only
during the ride and rounded to about 100 m) plus one summary line: ride length, group size, GPS fix counts and
accuracy, how often the phone gave no speed, socket reconnects and the longest disconnection, app closed by the
phone, alerts shown by kind and how many while moving, crash / SOS counters, pushes received by kind and duplicates,
intercom frames played vs lost (moving / stopped), battery-saver / hot-phone states and speed timers.
**When:** about 2 minutes after the ride, only when the phone is not on a ride or SOS and on Wi-Fi or with enough
battery (otherwise later). Once per ride. The rider can turn it off at any time.
**Why:** to find and fix field problems (false alerts, stop alerts, speed shown as unavailable, repeated
notifications, background tracking stopping, intercom while riding).

Privacy policy addition (append to the "Device and app information" paragraph):
> After a ride of 10 minutes or more, the app can send a technical log of that ride (app performance numbers and
> events, no names or messages; locations rounded) to help us fix problems. You can turn this off in
> Settings > Diagnostics.

Google Play Data safety: covered by "App info and performance → Diagnostics" (Collected: Yes, Shared: No) and
"Location → Approximate location" for the rounded ride positions inside the log (Collected: Yes, Shared: No,
optional: users can turn the automatic send off). Purpose: App functionality, Analytics (troubleshooting).
