# Play Store permissions & Data safety (release checklist)

Source of truth: `android/app/src/main/AndroidManifest.xml` and `ios/Runner/Info.plist`.
Keep this file in step with them. Last reviewed: 2026-12-01.

## 1. Android permissions

| Permission | Why CoRoute needs it | Asked when | Play Console action |
|---|---|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | Convoy sync, SOS delivery, map tiles; network type for tile cache and the phone check | Install time | none |
| `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | Live position for the group; exact place in an SOS / crash alert | Onboarding, phone check | none |
| `ACCESS_BACKGROUND_LOCATION` | Keep sharing if Android restarts CoRoute in the background during a ride | After the in-app prominent disclosure (permissions screen, phone check fix) | **Location permissions declaration + video** (see 4) |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION` | Ride service (type `location`): GPS, convoy link and crash detection with the screen off | Ride start | **Foreground service declaration: location** |
| `FOREGROUND_SERVICE_MICROPHONE` | Same service gets type `microphone` only while the intercom is on (started in the foreground, RECORD_AUDIO granted) | Intercom on | **Foreground service declaration: microphone** |
| `RECORD_AUDIO` | Push-to-talk / hands-free intercom, on-device voice commands, short voice notes (sent to the ride group, not stored), and the 1 s microphone check (nothing kept) | First Talk, Voice command setup, phone check | none |
| `MODIFY_AUDIO_SETTINGS`, `BLUETOOTH_CONNECT` | Route voice alerts and intercom to a Bluetooth helmet headset (SCO) | Phone check / settings | none |
| `BLUETOOTH_ADVERTISE`, `BLUETOOTH_SCAN` (`neverForLocation`); `BLUETOOTH`, `BLUETOOTH_ADMIN` (maxSdk 30) (round 10 rescue beacon; shared with the offline mesh) | A down rider's phone advertises a 5-byte rescue id under CoRoute's rescue UUID (no name, no position) after an unanswered crash alarm / SOS; responders' phones scan for that UUID only, during another rider's open SOS (docs/features_355/rescue_beacon.md) | Android 12+ "Nearby devices": from the finder screen ("Allow microphone and nearby devices") and wherever the mesh asks; it must be granted BEFORE a crash for the victim side. Android 11-: install time (scan uses the existing location permission) | none (Data safety: nothing collected or shared; processed on the device) |
| `NEARBY_WIFI_DEVICES` (`neverForLocation`, Android 13+) | Nearby Connections Wi-Fi upgrade for phone-to-phone Close talk (`directVoice`, no location derived or collected) | Android 13+ "Nearby devices" when Close talk / Nearby Connections starts | none (Data safety: no location collected) |

## 2. Opt-in Nearby Riders Channel & Three-Way Voice Data Safety Note
- **Three-Way Voice Close path (`directVoice`)**: uses Google Nearby Connections (`P2P_CLUSTER`, `BLUETOOTH_*` / `NEARBY_WIFI_DEVICES`) with zero extra location permission requests; voice packets are encrypted with the group ride key (`cv1_`).
- **Opt-in Nearby Riders Channel (`nearbyChannel`)**: OFF by default per ride, requires persisted 18+ confirmation and 7-day account age, and turns off automatically on ride end, disconnect, SOS, or safety check. Server-side approximate location (`~2 km` grid cell matching via `NEARBY_POSITION`) runs ephemerally in RAM only while opted in; exact coordinates are never stored on disk or sent to peers (peers only see first name, optional public bike type, and `"under 1 km"` / `"about X km"`). Audio is never recorded or stored, even on reports. Play Console Data safety: Approximate location — Ephemeral, App functionality, Safety & communications.
