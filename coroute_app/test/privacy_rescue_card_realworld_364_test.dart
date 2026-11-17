// v3.64 real-world sweep (app side): privacy zones (10), rescue beacon (10), ride card (10).
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:coroute_app/domain/rescue/rescue_beacon_plan.dart';
import 'package:coroute_app/domain/share/ride_card.dart';

/// Point [m] metres north of (lat, lng).
(double, double) north((double, double) p, double m) => (p.$1 + m / 111195.0, p.$2);

void main() {
  const home = (12.9716, 77.5946);
  const homePlace = PrivatePlace(label: 'Home', lat: 12.9716, lng: 77.5946, radiusM: 500);

  group('v3.64 privacy zones', () {
    test('P1 starting at home: hidden from the first fix', () {
      final m = LivePrivacyMask();
      expect(m.update([homePlace], home.$1, home.$2, emergency: false), isTrue);
    });
    test('P2 riding out: visible again only after 50 m beyond the edge (no flicker tracing the border)', () {
      final m = LivePrivacyMask();
      m.update([homePlace], home.$1, home.$2, emergency: false);
      final edge = north(home, 520);
      expect(m.update([homePlace], edge.$1, edge.$2, emergency: false), isTrue, reason: 'inside the margin');
      final out = north(home, 560);
      expect(m.update([homePlace], out.$1, out.$2, emergency: false), isFalse);
    });
    test('P3 GPS wobble at the edge does not toggle hidden / visible', () {
      final m = LivePrivacyMask();
      m.update([homePlace], home.$1, home.$2, emergency: false);
      var flips = 0;
      var last = true;
      for (final d in <double>[490, 510, 495, 530, 505, 540, 515]) {
        final p = north(home, d);
        final h = m.update([homePlace], p.$1, p.$2, emergency: false);
        if (h != last) flips++;
        last = h;
      }
      expect(flips, 0);
    });
    test('P4 SOS at home: exact position shared at once', () {
      final m = LivePrivacyMask();
      m.update([homePlace], home.$1, home.$2, emergency: false);
      expect(m.update([homePlace], home.$1, home.$2, emergency: true), isFalse);
      expect(LivePrivacyMask.shared(false, home.$1, home.$2), home);
    });
    test('P5 after the SOS closes at home: hidden again', () {
      final m = LivePrivacyMask();
      m.update([homePlace], home.$1, home.$2, emergency: true);
      expect(m.update([homePlace], home.$1, home.$2, emergency: false), isTrue);
    });
    test('P6 no GPS fix (0,0) never reveals or moves anything', () {
      final m = LivePrivacyMask();
      m.update([homePlace], home.$1, home.$2, emergency: false);
      expect(m.update([homePlace], 0, 0, emergency: false), isTrue, reason: 'stays hidden');
    });
    test('P7 a corrupted saved-places file is ignored safely', () {
      expect(PrivatePlaces.decode('{not json'), isEmpty);
      expect(PrivatePlaces.decode('[{"a":"x","o":1},{"a":91,"o":0},{"a":0,"o":0}]'), isEmpty);
    });
    test('P8 at most three places; a fourth is refused', () {
      var list = <PrivatePlace>[];
      for (var i = 0; i < 3; i++) {
        list = PrivatePlaces.add(list, PrivatePlace(label: 'P$i', lat: 12 + i * 0.1, lng: 77))!;
      }
      expect(PrivatePlaces.add(list, const PrivatePlace(label: 'P4', lat: 13, lng: 77)), isNull);
    });
    test('P9 the trip route drops points inside the zone', () {
      final pts = [for (var d = 0.0; d <= 2000; d += 100) north(home, d)];
      final kept = PrivatePlaces.trim([homePlace], pts, (p) => p);
      expect(kept.every((p) => PrivatePlaces.distanceM(home.$1, home.$2, p.$1, p.$2) >= 500), isTrue);
    });
    test('P10 an odd radius in storage falls back to 300 m (never a 0 m "zone")', () {
      final p = PrivatePlace.fromJson({'l': 'X', 'a': 12.9, 'o': 77.5, 'r': 0});
      expect(p!.radiusM, 300);
    });
  });

  group('v3.64 rescue beacon (rider down, phone sounds and flashes)', () {
    const env = RescueEnv();
    int min(int m) => m * 60000;
    test('R1 never starts without an open SOS', () {
      expect(RescueBeaconPlan().start(RescueTrigger.crashUnanswered, 0, sosOpen: false), isFalse);
    });
    test('R2 crash unanswered: escalating siren for the first 2 minutes', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.crashUnanswered, 0, sosOpen: true);
      expect(p.tick(1000, env).phase, RescuePhase.escalating);
      expect(p.tick(min(3), env).phase, RescuePhase.dutyFast);
      expect(p.tick(min(16), env).phase, RescuePhase.dutySlow);
    });
    test('R3 the SOS is resolved anywhere: everything stops', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.crashUnanswered, 0, sosOpen: true);
      final out = p.tick(5000, const RescueEnv(sosOpen: false));
      expect(p.active, isFalse);
      expect(out.audio?.kind, RescueAudioKind.stop);
    });
    test('R4 battery under 10 %: reserve mode, no siren', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.sosUnresponsive, 0, sosOpen: true);
      final out = p.tick(1000, const RescueEnv(batteryPercent: 8));
      expect(out.phase, RescuePhase.reserve);
      expect(out.audio == null || out.audio!.kind != RescueAudioKind.siren, isTrue);
    });
    test('R5 battery 3 %: critical, pings at most every 3 minutes', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.sosUnresponsive, 0, sosOpen: true);
      const low = RescueEnv(batteryPercent: 3);
      expect(p.ping(1000, low), PingResult.accepted);
      expect(p.ping(min(2), low), PingResult.throttled);
      expect(p.ping(min(4), low), PingResult.accepted);
    });
    test('R6 charging at low battery: full siren again', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.sosUnresponsive, 0, sosOpen: true);
      expect(p.tick(1000, const RescueEnv(batteryPercent: 3, charging: true)).phase, RescuePhase.escalating);
    });
    test('R7 someone touching the screen (reading Medical ID): silence', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.crashUnanswered, 0, sosOpen: true);
      final out = p.tick(1000, const RescueEnv(touchedRecently: true));
      expect(out.audio == null || out.audio!.kind != RescueAudioKind.siren, isTrue);
    });
    test('R8 bystander "help is here": siren off, SOS stays open, beacon still findable', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.crashUnanswered, 0, sosOpen: true);
      expect(p.bystanderStop(5000), isTrue);
      expect(p.active, isTrue);
      expect(p.bystanderStop(6000), isFalse, reason: 'once');
    });
    test('R9 a responder ping works even when the beacon is not running (rider conscious, phone in a bag)', () {
      final p = RescueBeaconPlan();
      expect(p.ping(1000, env), PingResult.accepted);
      expect(p.ping(5000, env), PingResult.throttled);
    });
    test('R10 a second SOS later starts fresh after reset', () {
      final p = RescueBeaconPlan()..start(RescueTrigger.crashUnanswered, 0, sosOpen: true);
      p.stop(RescueStopReason.riderOk);
      p.reset();
      expect(p.start(RescueTrigger.manualStart, min(30), sosOpen: true), isTrue);
      expect(p.tick(min(30) + 1000, env).phase, RescuePhase.escalating);
    });
  });

  group('v3.64 ride card (shared on WhatsApp / Instagram)', () {
    List<LatLng> line(double km) => [for (var m = 0.0; m <= km * 1000; m += 50) LatLng(home.$1 + m / 111195.0, home.$2)];
    test('C1 the first and last 300 m are never drawn (home and destination hidden)', () {
      final pts = line(5);
      final t = RideCard.trimEnds(pts, {});
      final d0 = const Distance().as(LengthUnit.Meter, pts.first, t.points.first);
      final d1 = const Distance().as(LengthUnit.Meter, pts.last, t.points.last);
      expect(d0, greaterThanOrEqualTo(300));
      expect(d1, greaterThanOrEqualTo(300));
    });
    test('C2 a ride shorter than 700 m draws nothing', () => expect(RideCard.trimEnds(line(0.6), {}).points, isEmpty));
    test('C3 a privacy zone in the middle of the route becomes a gap, never a straight line through it', () {
      final pts = line(4);
      const mid = PrivatePlace(label: 'Work', lat: 12.9716 + 2000 / 111195.0, lng: 77.5946, radiusM: 300);
      final w = RideCard.withoutZones(pts, {}, (p) => PrivatePlaces.isNear([mid], p.latitude, p.longitude));
      expect(w.breaks, isNotEmpty);
      expect(w.points.any((p) => PrivatePlaces.isNear([mid], p.latitude, p.longitude)), isFalse);
    });
    test('C4 a signal gap near home does not reveal home', () {
      final pts = line(3);
      final t = RideCard.trimEnds(pts, {2});
      expect(const Distance().as(LengthUnit.Meter, pts.first, t.points.first), greaterThanOrEqualTo(300));
    });
    test('C5 safety line wording', () {
      expect(RideCard.safetyLine(sos: 0), 'No SOS on this ride');
      expect(RideCard.safetyLine(sos: null), isNull);
    });
    test('C6 hazards wording, singular and plural', () {
      expect(RideCard.hazardsText(1), '1 hazard logged');
      expect(RideCard.hazardsText(3), '3 hazards logged');
      expect(RideCard.hazardsText(-1), isNull);
    });
    test('C7 the card names the destination, never the start', () {
      expect(RideCard.routeLine(' Nandi Hills '), 'Ride to Nandi Hills');
      expect(RideCard.routeLine(''), '');
    });
    test('C8 score shown only when known', () {
      expect(RideCard.scoreOf(null, 'Ace'), isNull);
      expect(RideCard.scoreOf(87, 'Ace Rider')!.label, contains('Ace Rider'));
    });
    test('C9 a single point or empty route never crashes', () {
      expect(RideCard.trimEnds(const [], {}).points, isEmpty);
      expect(RideCard.trimEnds([LatLng(12, 77)], {}).points, hasLength(1));
    });
    test('C10 everything inside a zone: nothing drawn', () {
      final pts = line(0.3);
      final w = RideCard.withoutZones(pts, {}, (_) => true);
      expect(w.points, isEmpty);
    });
  });
}
