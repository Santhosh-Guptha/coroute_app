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
