# Approved scenario list (owner said "proceed", 2026-11-19): fuel, speed/response, real-world safety

Root cause of the reported fuel bug: no fuel sensor; range = tank x mileage - km since last marked fill. With no fill
marked, or km ridden outside a CoRoute ride not counted, it keeps showing a full tank (405 km); the "1.8 km pump" is just
the nearest pump, not a need-based pick. Decision: ask the gauge level at ride start when uncertain + detect fill-ups at
pumps (no always-on background tracking: battery + Play background-location review).

## A. Fuel
A1 Fuel level at ride start: if last fill old/unknown, ask once with a 1-tap gauge (Full / 3/4 / 1/2 / 1/4 / Reserve).
A2 Count all riding km: every ride's km (also before Start) lowers fuel left.
A3 Auto fill-up detection: 2-12 min stop at a known pump then riding off asks "Filled up? Full tank / amount / skip".
A4 Group fuel stop counts as a fill for everyone who stopped there.
A5 Reserve switch: "On reserve" sets range to reserve km and shows nearest pumps ahead.
A6 Range as a band ("about 60-80 km"), wider when uncertain.
A7 Learn real mileage from full-to-full fills, odd values rejected.
A8 Riding style and terrain (fast, ghat climbs, traffic) shrink range, shown to the rider.
A9 Warn only when range < 1.5 x distance to next reliable pump ahead, or < 50 km.
A10 Pumps ahead on route/direction, with distance and open-now where known.
A11 Long empty stretch: "fill here: next pump 70 km, you have ~60 km".
A12 Night: prefer 24 h pumps or warn the next may be closed.
A13 No route: suggest pumps by direction of travel within range.
A14 Offline: pumps along the route saved before the ride.
A15 Fuel type kept apart (petrol, diesel, CNG; EV shows chargers and battery %).
A16 Group lowest range: host sees "Kiran ~30 km"; group fuel stop fits the rider with the least.
A17 No alert spam: once per level (low, urgent, critical), voice only for urgent, none during SOS.
A18 Bike change in Garage switches the fuel profile.
A19 Bike profile not filled: simple mode asks only "full tank range in km" once.
A20 Ignored warning: escalate only if range keeps falling and the pump is passed ("turn back, 3 km").

## B. Speed and response
B1 Cold start: Home < 1.5 s, nothing heavy before first frame.
B2 Cockpit open: map + own position < 1 s using last known position.
B3 Map 60 fps: throttle markers, track, route redraws; minimal layers.
B4 Every tap reacts < 100 ms (pressed state + haptic) even while waiting for network.
B5 Optimistic updates (start, pause, RSVP, chat, invites) with rollback on failure.
B6 Position to group < 1 s on good data; slow-link mode on 2G/3G with smaller packets.
B7 Socket reconnect ~10 s after signal returns, backoff, queued updates in order.
B8 Screen off: positions every 1-2 s; GPS watchdog, keep-alive, battery exemption prompt.
B9 OEM app killers (Xiaomi, Oppo, Vivo, Samsung): detect kills, show per-brand steps.
B10 Doze / battery saver: detect, one-time tip, high-priority path for safety signals.
B11 Battery < 8 % per hour riding; lower GPS when parked, off when no live ride.
B12 Hot phone / low battery: reduce map quality and GPS rate, never safety features.
B13 Memory: cap tile, avatar and track caches; no leaks on long rides.
B14 Images: small avatar sizes, cached, initials first.
B15 First run: download map near you in the background without blocking.
B16 Pushes: high priority only for safety and ride started; tap opens the screen < 1 s.
B17 Background jobs batched while charging or on Wi-Fi, never during an SOS.
B18 Measure it: in-app timers (start-up, cockpit open, position delay, reconnect) uploaded with diagnostics.

## C. Real-world safety
C1 Crash with phone in pocket, tank bag, mount or backpack: per-placement sensitivity.
C2 Phone drops while parked: not a crash (no speed before, no motion pattern).
C3 Speed breakers, potholes, off-road: no false alerts; countdown with big Cancel and voice.
C4 Crash with no signal: SMS fallback, retried when signal returns, last good position.
C5 Crash with screen locked or app killed: native service still detects and runs the countdown.
C6 Rider unconscious: countdown ends -> contact and group alerted, siren for people nearby.
C7 Rider down in group: nearby riders alerted with distance; host gets "stop and regroup".
C8 Rider falls behind or vanishes: no update for X min while others move -> host alerted, escalates.
C9 Phone dies mid-ride: at 5 % send last position + "battery dying" to group and contact.
C10 SOS from lock screen, power button or helmet button (3 presses), without unlocking.
C11 Accidental SOS: 5 s undo, false-alarm close, contacts told it was a mistake.
C12 SOS while paused, before start or alone: always reaches contacts and 112 info.
C13 SOS with music, Focus mode or a call: alarm cuts through, music pauses.
C14 Medical ID on lock screen for responders, removed after the ride, never public.
C15 Night riding and fatigue: long-ride and late-hour prompts, break at the next stop.
C16 Overspeed and dangerous stretches: warnings before known accident spots and sharp bends.
C17 Bad weather ahead (heavy rain, fog, strong wind): warning and advice to stop.
C18 Riding alone into remote areas: offer live location to my contact with a check-in timer.
C19 Animals/obstacles reported by others: road warnings with confirm / not there.
C20 Emergency numbers by state/location (112, 108, 100) + nearest hospital.
C21 Theft/tow while parked: optional motion alert when the bike moves without the rider.
C22 Practice mode: monthly safety drill shows the crash and SOS flow works on this phone.

Many of these exist already: each item is checked first ("exists / partial / missing"), then completed.
