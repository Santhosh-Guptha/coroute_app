// v3.62 Road cred levels (CONTRACT_v3.62.md "Levels"): the ladders, next-level needs, levels never go down, no speed
// input, and SOS / crashes never lower a club's level. Pure Dart.
import 'package:coroute_app/domain/road_cred/road_cred_levels.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rider ladder', () {
    test('names and order match the contract', () {
      expect([for (final r in RoadLevels.rider) r.name], ['Rookie', 'Road rider', 'Pack rider', 'Road captain', 'Tour master', 'Legend']);
      expect([for (final r in RoadLevels.club) r.name], ['Garage crew', 'Weekend pack', 'Highway crew', 'Touring club', 'Iron brigade', 'Legends club']);
    });

    test('each level needs the levels below it (merged needs)', () {
      expect(RoadLevels.rider[4].needs, {'km': 15000, 'rides': 50, 'groupRides': 20, 'ledOrSwept': 5, 'multiDay': 3});
      expect(RoadLevels.rider[5].needs, {'km': 40000, 'rides': 150, 'groupRides': 20, 'ledOrSwept': 25, 'multiDay': 3});
      // Plenty of km but too few group rides: stays at 2.
      expect(RoadLevels.computeRider(const RiderCounters(km: 50000, rides: 200, groupRides: 5, ledOrSwept: 40, multiDay: 9)), 2);
    });

    test('thresholds', () {
      expect(RoadLevels.computeRider(const RiderCounters()), 1);
      expect(RoadLevels.computeRider(const RiderCounters(km: 499, rides: 5)), 1);
      expect(RoadLevels.computeRider(const RiderCounters(km: 500, rides: 5)), 2);
      expect(RoadLevels.computeRider(const RiderCounters(km: 2000, rides: 5, groupRides: 20)), 3);
      expect(RoadLevels.computeRider(const RiderCounters(km: 5000, rides: 50, groupRides: 20, ledOrSwept: 5)), 4);
      expect(RoadLevels.computeRider(const RiderCounters(km: 15000, rides: 50, groupRides: 20, ledOrSwept: 5, multiDay: 3)), 5);
      expect(RoadLevels.computeRider(const RiderCounters(km: 40000, rides: 150, groupRides: 20, ledOrSwept: 25, multiDay: 3)), 6);
    });

    test('board golden: Pack rider, 1,340 km to Road captain, plus 9 rides and 2 led or swept', () {
      final s = RoadLevels.riderStatus(const RiderCounters(km: 3660, rides: 41, groupRides: 27, ledOrSwept: 3));
      expect(s.n, 3);
      expect(s.title, 'Level 3 · Pack rider');
      expect(s.next!.name, 'Road captain');
      expect(s.next!.headline, '1,340 km to Road captain');
      expect(s.next!.subline, 'Plus 9 rides and 2 led or swept');
      expect([for (final x in s.next!.unmet) x.label], ['Verified km', 'Rides', 'Led or swept']);
    });

    test('top level has no next', () {
      final s = RoadLevels.riderStatus(const RiderCounters(km: 40000, rides: 150, groupRides: 20, ledOrSwept: 25, multiDay: 3));
      expect(s.n, 6);
      expect(s.isTop, isTrue);
    });

    test('levels never go down: max(computed, levelHigh)', () {
      final s = RoadLevels.riderStatus(const RiderCounters(km: 100, rides: 1), levelHigh: 4);
      expect(s.n, 4);
      expect(s.name, 'Road captain');
      expect(s.next!.name, 'Tour master');
      expect(RoadLevels.riderStatus(const RiderCounters(km: 600, rides: 6), levelHigh: 1).n, 2);
    });

    test('no speed input: speed fields are ignored and are not counters', () {
      final plain = RiderCounters.fromJson({'km': 3660, 'rides': 41, 'groupRides': 27, 'ledOrSwept': 3});
      final withSpeed = RiderCounters.fromJson({
        'km': 3660, 'rides': 41, 'groupRides': 27, 'ledOrSwept': 3,
        'topSpeedKmh': 180, 'avgSpeedKmh': 95, 'speed': 200, 'speedingEvents': 0, 'sosCount': 2, 'crashes': 1,
      });
      expect(withSpeed.toJson(), plain.toJson());
      expect(RoadLevels.computeRider(withSpeed), RoadLevels.computeRider(plain));
      expect(RiderCounters.keys.any((k) => k.toLowerCase().contains('speed')), isFalse);
      expect(plain.toJson().keys.toSet(), {'km', 'rides', 'groupRides', 'ledOrSwept', 'multiDay'});
    });

    test('broken counters read as 0, never negative', () {
      final c = RiderCounters.fromJson({'km': -5, 'rides': 'x', 'groupRides': double.nan});
      expect(c.toJson().values.every((v) => v == 0), isTrue);
    });

    test('server level JSON', () {
      final s = LevelStatus.fromJson({
        'n': 3,
        'name': 'Pack rider',
        'next': {
          'n': 4,
          'name': 'Road captain',
          'needs': [
            {'key': 'km', 'have': 3660, 'need': 5000},
            {'key': 'rides', 'have': 41, 'need': 50},
            {'key': 'ledOrSwept', 'have': 3, 'need': 5},
            {'key': 'groupRides', 'have': 27, 'need': 20},
          ],
        },
      })!;
      expect(s.next!.headline, '1,340 km to Road captain');
      expect(s.next!.subline, 'Plus 9 rides and 2 led or swept');
      expect(LevelStatus.fromJson({'n': 0}), isNull);
    });

    test('thousands format', () {
      expect(fmtThousands(0), '0');
      expect(fmtThousands(999), '999');
      expect(fmtThousands(1340), '1,340');
      expect(fmtThousands(500000), '500,000');
    });
  });

  group('club ladder', () {
    test('board golden: Highway crew, next Touring club', () {
      const c = ClubCounters(groupRides: 86, km: 31200, multiDay: 2, allHomeRate: 0.94);
      final s = RoadLevels.clubStatus(c);
      expect(s.n, 3);
      expect(s.name, 'Highway crew');
      final unmet = {for (final x in s.next!.unmet) x.key: x.gap};
      expect(unmet, {'groupRides': 64, 'km': 18800, 'multiDay': 3});
    });

    test('levels 2 and up need 90% all home', () {
      expect(RoadLevels.computeClub(const ClubCounters(groupRides: 10, allHomeRate: 0.89)), 1);
      expect(RoadLevels.computeClub(const ClubCounters(groupRides: 10, allHomeRate: 0.90)), 2);
      // No countable ride yet (all had an SOS or a crash): safety never holds a club back.
      expect(RoadLevels.computeClub(const ClubCounters(groupRides: 10)), 2);
      expect(RoadLevels.clubStatus(const ClubCounters(groupRides: 5, allHomeRate: 0.5), levelHigh: 3).n, 3);
    });

    test('all-home share leaves SOS and crash rides out of the top and the bottom', () {
      final base = [
        for (var i = 0; i < 9; i++) const ClubRideOutcome(riders: 6, checkedInHome: 6),
        const ClubRideOutcome(riders: 6, checkedInHome: 5),
      ];
      expect(RoadLevels.clubAllHomeRate(base), closeTo(0.9, 1e-9));
      // SOS and crash rides (even ones where not everyone checked in) never lower the share.
      final withSafety = [
        ...base,
        const ClubRideOutcome(riders: 6, checkedInHome: 2, hadSos: true),
        const ClubRideOutcome(riders: 4, checkedInHome: 0, hadCrash: true),
      ];
      expect(RoadLevels.clubAllHomeRate(withSafety), RoadLevels.clubAllHomeRate(base));
      expect(RoadLevels.clubAllHomeRate(const [ClubRideOutcome(riders: 3, checkedInHome: 0, hadSos: true)]), isNull);
    });

    test('a missing-rider alert does not count against all home when the rider checked in later', () {
      final r = RoadLevels.clubAllHomeRate(const [ClubRideOutcome(riders: 5, checkedInHome: 5, missingAlerts: 2)]);
      expect(r, 1.0);
    });

    test('adding an SOS or crash ride never lowers the club level', () {
      final rides = [for (var i = 0; i < 10; i++) const ClubRideOutcome(riders: 4, checkedInHome: 4)];
      final before = RoadLevels.computeClub(ClubCounters(groupRides: 10, allHomeRate: RoadLevels.clubAllHomeRate(rides)));
      final after = RoadLevels.computeClub(ClubCounters(
        groupRides: 11,
        allHomeRate: RoadLevels.clubAllHomeRate([...rides, const ClubRideOutcome(riders: 4, checkedInHome: 1, hadSos: true)]),
      ));
      expect(after, greaterThanOrEqualTo(before));
    });
  });
}
