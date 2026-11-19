import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/data/models/emergency_roster.dart';
import 'package:coroute_app/domain/map/map_around_me.dart';
import 'package:coroute_app/domain/safety/emergency_texts.dart';
import 'package:coroute_app/domain/safety/solo_timer_check_in.dart';

const int t0 = 1700000000000;
const int min = 60000;

void main() {
  group('B15 map around me: when it runs', () {
    MapAroundMeDecision d({
      bool enabled = true,
      int last = 0,
      double? lastLat,
      double? lastLng,
      bool busy = false,
      double? lat = 17.44,
      double? lng = 78.38,
      String net = 'wifi',
      bool mobile = false,
      int battery = 80,
      bool charging = false,
      int now = t0,
    }) =>
        MapAroundMe.decide(
          enabled: enabled,
          nowMs: now,
          lastRunMs: last,
          lastLat: lastLat,
          lastLng: lastLng,
          safetyBusy: busy,
          lat: lat,
          lng: lng,
          network: net,
          mobileAllowed: mobile,
          batteryPct: battery,
          charging: charging,
        );

    test('first run on Wi-Fi with a position: runs', () => expect(d().shouldRun, isTrue));
    test('setting off, ride/SOS, no position, no network: never', () {
      expect(d(enabled: false).skip, MapAroundMeSkip.off);
      expect(d(busy: true).skip, MapAroundMeSkip.safetyBusy);
      expect(d(lat: null, lng: null).skip, MapAroundMeSkip.noLocation);
      expect(d(lat: 0, lng: 0).skip, MapAroundMeSkip.noLocation);
      expect(d(net: 'none').skip, MapAroundMeSkip.noNetwork);
    });
    test('mobile data only when allowed; low battery only when charging', () {
      expect(d(net: 'mobile').skip, MapAroundMeSkip.mobileData);
      expect(d(net: 'mobile', mobile: true).shouldRun, isTrue);
      expect(d(battery: 25).skip, MapAroundMeSkip.lowBattery);
      expect(d(battery: 25, charging: true).shouldRun, isTrue);
      expect(d(battery: -1).shouldRun, isTrue, reason: 'unknown battery does not block');
    });
    test('monthly, or sooner after moving far', () {
      final last = t0 - 5 * 24 * 3600000;
      expect(d(last: last, lastLat: 17.44, lastLng: 78.38).skip, MapAroundMeSkip.notDue);
      expect(d(last: last, lastLat: 16.5, lastLng: 80.6).shouldRun, isTrue, reason: '~280 km away');
      expect(d(last: t0 - 31 * 24 * 3600000, lastLat: 17.44, lastLng: 78.38).shouldRun, isTrue);
    });
    test('tiles: wide zooms first, capped, all valid', () {
      final tiles = MapAroundMe.tiles(17.44, 78.38);
      expect(tiles, isNotEmpty);
      expect(tiles.length, lessThanOrEqualTo(MapAroundMe.maxTiles));
      expect(tiles.first.$1, 9);
      expect(tiles.map((t) => t.$1).toSet(), containsAll([9, 12, 15]));
      for (final t in tiles) {
        final n = 1 << t.$1;
        expect(t.$2 >= 0 && t.$2 < n && t.$3 >= 0 && t.$3 < n, isTrue);
      }
      expect(tiles.toSet().length, tiles.length, reason: 'no duplicates');
      final small = MapAroundMe.tiles(17.44, 78.38, cap: 300);
      expect(small.length, lessThanOrEqualTo(300));
      expect(small.map((t) => t.$1).toSet(), contains(9), reason: 'context zooms kept when shrinking');
    });
  });

  group('C18 check-in timer (solo, no destination)', () {
    test('offered only on a solo ride with no destination and a contact; once per ride', () {
      expect(SoloTimerCheckIn.eligible(solo: true, hasDestination: false, hasContact: true), isTrue);
      expect(SoloTimerCheckIn.eligible(solo: false, hasDestination: false, hasContact: true), isFalse, reason: 'group ride');
      expect(SoloTimerCheckIn.eligible(solo: true, hasDestination: true, hasContact: true), isFalse, reason: 'ETA check-in instead');
      expect(SoloTimerCheckIn.eligible(solo: true, hasDestination: false, hasContact: false), isFalse);
      final c = SoloTimerCheckIn();
      expect(c.shouldOffer('g1'), isTrue);
      expect(c.shouldOffer('g1'), isFalse);
      expect(SoloTimerCheckIn.cleanMinutes(45), 60);
    });

    test('remind 5 min before, ask, last call, missed after 10 min', () {
      final c = SoloTimerCheckIn()..arm(nowMs: t0, minutes: 60);
      SoloTimerAction? at(int m, {bool riding = false, bool emergency = false}) =>
          c.tick(nowMs: t0 + m * min, ridingNow: riding, emergency: emergency);
      expect(at(30), isNull);
      expect(at(55), SoloTimerAction.remind);
      expect(at(56), isNull);
      expect(at(60), SoloTimerAction.ask);
      expect(at(64), isNull);
      expect(at(65), SoloTimerAction.lastCall);
      expect(at(69), isNull);
      expect(at(70), SoloTimerAction.missed);
      expect(c.missedCount, 1);
      expect(at(80), isNull, reason: 'texted once');
      expect(c.imOk(t0 + 81 * min), isTrue, reason: 'contacts get "checked in, OK"');
      expect(c.phase, SoloTimerPhase.armed);
      expect(c.dueAtMs, t0 + 141 * min);
    });

    test("I'm OK starts a new period; riding along at the time counts as a check-in", () {
      final c = SoloTimerCheckIn()..arm(nowMs: t0, minutes: 30);
      expect(c.tick(nowMs: t0 + 30 * min, ridingNow: false, emergency: false), SoloTimerAction.ask);
      expect(c.imOk(t0 + 31 * min), isFalse);
      expect(c.dueAtMs, t0 + 61 * min);
      expect(c.tick(nowMs: t0 + 61 * min, ridingNow: true, emergency: false), isNull);
      expect(c.phase, SoloTimerPhase.armed);
      expect(c.dueAtMs, t0 + 91 * min);
    });

    test('never asks or texts during an SOS; continues after it', () {
      final c = SoloTimerCheckIn()..arm(nowMs: t0, minutes: 30);
      expect(c.tick(nowMs: t0 + 30 * min, ridingNow: false, emergency: true), isNull);
      expect(c.tick(nowMs: t0 + 50 * min, ridingNow: false, emergency: true), isNull);
      expect(c.missedCount, 0);
      expect(c.tick(nowMs: t0 + 51 * min, ridingNow: false, emergency: false), SoloTimerAction.ask);
    });

    test('missed check-in text: its own incident, kind C, never closes an SOS, once per missed check-in', () {
      final l = EmergencyTextLedger.empty();
      const contacts = [RosterContact(name: 'Mom', phone: '+919000000001'), RosterContact(name: 'Dad', phone: '+919000000002')];
      expect(l.planAlert(incident: 'sos-1', contacts: contacts, body: 'SOS', nowMs: t0), hasLength(2));
      final body = EmergencyTexts.missedCheckIn(name: 'Ravi', lat: 17.44, lng: 78.38, at: DateTime(2026, 11, 19, 18, 5), everyMin: 60);
      expect(body, contains('missed their 60-minute check-in'));
      expect(body, contains('not an SOS'));
      expect(body, contains('Last position'));
      final jobs = l.planNotice(incident: 'chk-g1-1', kind: EmergencyTextKind.checkIn, contacts: contacts, body: body, nowMs: t0 + 1000);
      expect(jobs, hasLength(2));
      expect(jobs.first.kind, EmergencyTextKind.checkIn);
      expect(jobs.first.id, startsWith('chk-g1-1|C|'));
      expect(l.openIncident, 'sos-1');
      expect(l.planNotice(incident: 'chk-g1-1', kind: EmergencyTextKind.checkIn, contacts: contacts, body: body, nowMs: t0 + 2000), isEmpty);
      expect(l.planNotice(incident: 'chk-g1-2', kind: EmergencyTextKind.checkIn, contacts: contacts, body: body, nowMs: t0 + 3000), hasLength(2));
      expect(EmergencyTextKind.fromLetter('C'), EmergencyTextKind.checkIn);
      expect(EmergencyTexts.checkInOk(name: 'Ravi', at: DateTime(2026, 11, 19, 18, 20)), contains('is OK'));
    });
  });
}
