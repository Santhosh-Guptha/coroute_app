import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/fuel/fuel_level.dart';
import 'package:coroute_app/domain/fuel/fuel_reroute_advisor.dart';
import 'package:coroute_app/domain/safety/fuel_profile.dart';
import 'package:coroute_app/domain/safety/fuel_range.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';

// v3.64 fuel round (docs/scenarios_fuel_perf_safety_v364.md A1-A20, docs/fuel_v364.md).

const t0 = 1795000000000;
const lat0 = 17.40, lng0 = 78.40;

TrackPoint fix(int s, double km) => TrackPoint(lat: lat0 + km / 111.0, lng: lng0, ts: t0 + s * 1000, speedKmh: 40, accuracyM: 5);

/// Rides [km] north in 100 m steps, 10 s apart, starting at [startS].
int ride(FuelRangeTracker t, {required double fromKm, required double km, required int startS}) {
  var s = startS;
  for (var d = 0.0; d <= km + 1e-9; d += 0.1) {
    t.onFix(fix(s, fromKm + d));
    s += 10;
  }
  return s;
}

const profile = FuelProfile(capacityL: 13.5, mileageKmL: 30, reserveL: 1.5, bufferKm: 20); // 405 km tank

void main() {
  group('the reported "405 km" bug', () {
    test('before: a new tracker per ride showed a full tank again; now the km carry over', () {
      // Confirmed full at t0, ride 120 km.
      final carried = FuelRangeTracker();
      expect(carried.refuel(profile, t0, full: true), isTrue);
      final s = ride(carried, fromKm: 0, km: 120, startS: 1);
      // The old code made a fresh tracker at the next ride start: it knew nothing of the 120 km.
      final oldBehaviour = FuelRangeTracker();
      expect(oldBehaviour.usableKm(profile), isNull);
      // Next ride (an hour later): the same tracker continues.
      carried.newRide(t0 + s * 1000 + 3600000);
      ride(carried, fromKm: 120, km: 50, startS: s + 3600);
      final usable = carried.usableKm(profile)!;
      expect(usable, closeTo(405 - 170 - (1.5 * 30 + 20), 1.5)); // 170 km ridden, reserve + buffer kept
      expect(carried.gapRides, 0, reason: 'a 1 h break is not a missed ride');
    });

    test('never confirmed: no number, the gauge is asked, the chip says "Set fuel level"', () {
      final t = FuelRangeTracker();
      ride(t, fromKm: 0, km: 5, startS: 1);
      expect(t.usableKm(profile), isNull);
      final conf = fuelConfidence(confirmedAtMs: t.lastFillAt, hasBaseline: t.confirmedFor(profile), gapRides: 0, gpsUncertain: false, nowMs: t0);
      expect(conf, FuelConfidence.unknown);
      expect(needsGaugeAsk(confirmedAtMs: t.lastFillAt, hasBaseline: false, gapRides: 0, nowMs: t0), isTrue);
      expect(fuelChipText(band: null, confidence: conf, nextPumpKm: 1.8), 'Set fuel level');
    });

    test('a pump 1.8 km ahead with 400 km left is not a reason to warn (A9)', () {
      expect(fuelLowByNeed(usableKm: 400, nextReliablePumpKm: 1.8), isFalse);
      expect(fuelNeedFor(usableKm: 400, fullRangeKm: 405, nextReliablePumpKm: 1.8), FuelNeed.none);
      final d = decideFuelReroute(usableKm: 400, marginKm: 65, fullRangeKm: 405,
          candidates: const [FuelCandidate(id: 'p', name: 'HP', lat: 0, lng: 0, reachKm: 1.8)], coverageKm: 50);
      expect(d.kind, FuelRerouteKind.none);
    });
  });

  group('gauge, reserve, band (A1, A5, A6)', () {
    test('gauge levels in km; reserve gives the reserve km', () {
      expect(kmAtGauge(GaugeLevel.full, fullRangeKm: 405, reserveKm: 45), 405);
      expect(kmAtGauge(GaugeLevel.half, fullRangeKm: 405, reserveKm: 45), 202.5);
      expect(kmAtGauge(GaugeLevel.reserve, fullRangeKm: 405, reserveKm: 45), 45);
      expect(kmAtGauge(GaugeLevel.reserve, fullRangeKm: 300, reserveKm: 0), 30); // simple mode without a reserve value
      expect(GaugeLevelX.parse('quarter'), GaugeLevel.quarter);
    });

    test('a gauge answer confirms the level (litres mode); reserve means nothing left before the reserve', () {
      final t = FuelRangeTracker();
      expect(t.refuel(profile, t0, currentL: 13.5 * 0.5), isTrue);
      expect(t.usableKm(profile), closeTo(202.5 - 65, 0.01));
      expect(t.refuel(profile, t0 + 1000, currentL: profile.reserveL), isTrue);
      expect(t.usableKm(profile), 0);
    });

    test('band: narrow when just confirmed, wider with km, lopsided after a missed ride', () {
      final fresh = fuelBand(usableKm: 300, confidence: FuelConfidence.confirmed, kmSinceConfirm: 0, fullRangeKm: 405)!;
      expect(fresh.text, 'about 300 km');
      final later = fuelBand(usableKm: 100, confidence: FuelConfidence.confirmed, kmSinceConfirm: 240, fullRangeKm: 405)!;
      expect(later.text, 'about 78-122 km');
      final gap = fuelBand(usableKm: 100, confidence: FuelConfidence.estimated, kmSinceConfirm: 0, gapRides: 1, fullRangeKm: 405)!;
      expect(100 - gap.lowKm, greaterThan(gap.highKm - 100));
      expect(fuelBand(usableKm: 100, confidence: FuelConfidence.unknown, kmSinceConfirm: 0), isNull);
      expect(fuelChipText(band: later, confidence: FuelConfidence.confirmed, nextPumpKm: 12), 'Fuel about 78-122 km · pump 12 km');
      expect(fuelChipText(band: const FuelBand(0, 0), confidence: FuelConfidence.confirmed, onReserve: true), 'Fuel: on reserve');
      expect(fuelChipText(band: null, confidence: FuelConfidence.unknown, ev: true), 'Set battery level');
    });
  });

  group('rides the app did not see (A2)', () {
    test('a break over 2 h counts a possibly missed ride; the gauge is asked again after 12 h; a fill clears it', () {
      final t = FuelRangeTracker();
      t.refuel(profile, t0, full: true);
      final s = ride(t, fromKm: 0, km: 10, startS: 1);
      final next = t0 + s * 1000 + 30 * 3600000; // the next day
      t.newRide(next);
      expect(t.gapRides, 1);
      expect(fuelConfidence(confirmedAtMs: t.lastFillAt, hasBaseline: true, gapRides: t.gapRides, gpsUncertain: false, nowMs: next),
          FuelConfidence.estimated);
      expect(needsGaugeAsk(confirmedAtMs: t.lastFillAt, hasBaseline: true, gapRides: t.gapRides, nowMs: next), isTrue);
      expect(needsGaugeAsk(confirmedAtMs: t.lastFillAt, hasBaseline: true, gapRides: t.gapRides, nowMs: next, askedAtMs: next - 3600000), isFalse,
          reason: 'skipped an hour ago: not again for 6 h');
      t.filledUp(next + 1);
      expect(t.gapRides, 0);
    });

    test('the first fix of a new ride is not a jump or a GPS gap (no false "uncertain")', () {
      final t = FuelRangeTracker();
      t.refuel(profile, t0, full: true);
      final s = ride(t, fromKm: 0, km: 2, startS: 1);
      t.newRide(t0 + s * 1000 + 600000);
      t.onFix(fix(s + 600, 30)); // 28 km away from the last fix, 10 min later
      expect(t.uncertain, isFalse);
      expect(t.riddenM, closeTo(2000, 150));
    });

    test('json keeps the missed-ride count and the boundary', () {
      final t = FuelRangeTracker()..refuel(profile, t0, full: true);
      t.newRide(t0 + 5 * 3600000);
      final back = FuelRangeTracker.fromJson(t.toJson())!;
      expect(back.gapRides, 1);
      back.newRide(t0 + 5 * 3600000 + 60000);
      expect(back.gapRides, 1, reason: 'boundary restored: a minute later is not another break');
    });
  });

  group('need, direction, night (A9, A12, A13)', () {
    test('need-based low line', () {
      expect(fuelLowByNeed(usableKm: 49), isTrue);
      expect(fuelLowByNeed(usableKm: 70), isFalse);
      expect(fuelLowByNeed(usableKm: 70, nextReliablePumpKm: 50), isTrue);
      expect(fuelLowByNeed(usableKm: 80, nextReliablePumpKm: 50), isFalse);
    });

    test('no route: pumps in the direction of travel only', () {
      const north = PumpNear(id: 'n', name: 'North', lat: lat0 + 0.05, lng: lng0);
      const south = PumpNear(id: 's', name: 'South', lat: lat0 - 0.02, lng: lng0);
      const east = PumpNear(id: 'e', name: 'East', lat: lat0, lng: lng0 + 0.05);
      final a = pumpsByHeading(lat: lat0, lng: lng0, headingDeg: 0, pumps: const [north, south, east], maxKm: 50);
      expect(a.map((p) => p.pump.id), ['n']);
      final standing = pumpsByHeading(lat: lat0, lng: lng0, pumps: const [north, south, east], maxKm: 50);
      expect(standing.first.pump.id, 's');
      expect(pumpsByHeading(lat: lat0, lng: lng0, headingDeg: 0, pumps: const [north], maxKm: 3), isEmpty);
    });

    test('night: 24 h pumps first when close, and a note for one with unknown hours', () {
      const a = PumpAhead(PumpNear(id: 'a', name: 'A', lat: 0, lng: 0), 3, 0);
      const b = PumpAhead(PumpNear(id: 'b', name: 'B', lat: 0, lng: 0, open24h: true), 7, 0);
      expect(preferOpenAtNight([a, b], localHour: 23).first.pump.id, 'b');
      expect(preferOpenAtNight([a, b], localHour: 14).first.pump.id, 'a');
      expect(nightPumpNote(localHour: 23, pickOpen24h: false), isNotNull);
      expect(nightPumpNote(localHour: 23, pickOpen24h: true), isNull);
      expect(nightPumpNote(localHour: 12, pickOpen24h: false), isNull);
      final d = decideFuelReroute(usableKm: 30, marginKm: 15, fullRangeKm: 300, localHour: 23, candidates: const [
        FuelCandidate(id: 'x', name: 'Unknown hours', lat: 0, lng: 0, reachKm: 4),
        FuelCandidate(id: 'y', name: 'Open 24h', lat: 0, lng: 0, reachKm: 6, openNow: true),
      ]);
      expect(d.station!.id, 'y');
      final day = decideFuelReroute(usableKm: 30, marginKm: 15, fullRangeKm: 300, localHour: 23, candidates: const [
        FuelCandidate(id: 'x', name: 'Unknown hours', lat: 0, lng: 0, reachKm: 4),
      ]);
      expect(day.message, contains('may be closed'));
    });
  });

  group('alerts, escalation, fills (A3, A4, A17, A20)', () {
    test('each level once, spoken only from urgent, nothing during an emergency', () {
      final l = FuelAlertLedger();
      expect(l.decide(FuelAlertLevel.low, emergencyOpen: false), (show: true, speak: false));
      expect(l.decide(FuelAlertLevel.low, emergencyOpen: false).show, isFalse);
      expect(l.decide(FuelAlertLevel.urgent, emergencyOpen: true).show, isFalse);
      expect(l.decide(FuelAlertLevel.urgent, emergencyOpen: false), (show: true, speak: true));
      expect(l.decide(FuelAlertLevel.none, emergencyOpen: false).show, isFalse);
      expect(l.decide(FuelAlertLevel.low, emergencyOpen: false).show, isTrue, reason: 'a fill re-arms');
    });

    test('passed pump: "turn back" once, only when nothing ahead is reachable and it is within reach', () {
      final w = PassedPumpWatch()..watch(id: 'p', name: 'IOCL Shamshabad', lat: lat0 + 0.01, lng: lng0);
      expect(w.onFix(lat: lat0, lng: lng0, usableKm: 15, marginKm: 15, otherReachableAhead: false), isNull);
      expect(w.onFix(lat: lat0 + 0.0095, lng: lng0, usableKm: 15, marginKm: 15, otherReachableAhead: false), isNull);
      final msg = w.onFix(lat: lat0 + 0.02, lng: lng0, usableKm: 14, marginKm: 15, otherReachableAhead: false);
      expect(msg, contains('Turn back: IOCL Shamshabad is 1.3 km behind'));
      expect(w.onFix(lat: lat0 + 0.03, lng: lng0, usableKm: 13, marginKm: 15, otherReachableAhead: false), isNull);
      final other = PassedPumpWatch()..watch(id: 'p', name: 'X', lat: lat0 + 0.01, lng: lng0);
      other.onFix(lat: lat0 + 0.0095, lng: lng0, usableKm: 15, marginKm: 15, otherReachableAhead: true);
      expect(other.onFix(lat: lat0 + 0.02, lng: lng0, usableKm: 14, marginKm: 15, otherReachableAhead: true), isNull);
    });

    test('amount in rupees or litres, refused when it cannot fit the tank', () {
      expect(litresFromAmount(rupees: 500, pricePerLitre: 105), 4.8);
      expect(litresFromAmount(litres: 6), 6);
      expect(litresFromAmount(litres: 30, tankL: 13.5), isNull);
      expect(litresFromAmount(rupees: 0), isNull);
    });

    test('a group fuel stop counts for a rider who stopped there', () {
      expect(groupStopCountsAsFill(stopLat: lat0, stopLng: lng0, riderLat: lat0 + 0.0005, riderLng: lng0, stoppedMs: 4 * 60000), isTrue);
      expect(groupStopCountsAsFill(stopLat: lat0, stopLng: lng0, riderLat: lat0 + 0.005, riderLng: lng0, stoppedMs: 4 * 60000), isFalse);
      expect(groupStopCountsAsFill(stopLat: lat0, stopLng: lng0, riderLat: lat0, riderLng: lng0, stoppedMs: 30000), isFalse);
    });
  });
}
