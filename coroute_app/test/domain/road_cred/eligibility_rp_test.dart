// v3.62 club join conditions (allowed keys only, no safety conditions) and the Road points ledger (plain reasons,
// safety never costs points). Pure Dart.
import 'package:coroute_app/domain/road_cred/badges.dart';
import 'package:coroute_app/domain/road_cred/club_eligibility.dart';
import 'package:coroute_app/domain/road_cred/road_cred_levels.dart';
import 'package:coroute_app/domain/road_cred/rp_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('join rules', () {
    test('toJson writes only the contract fields', () {
      const r = JoinRules(minLevel: 2, minKm: 1000, minRides: 10, badgeIds: ['ghats_explorer'], leadMinLevel: 4, allowApprovalOverride: true);
      expect(r.toJson().keys.toSet(), {'minLevel', 'minKm', 'minRides', 'badgeIds', 'leadMinLevel', 'allowApprovalOverride'});
    });

    test('fromJson drops anything that is not an allowed condition', () {
      final r = JoinRules.fromJson({
        'minLevel': 3,
        'noSos': true,
        'maxCrashes': 0,
        'minAvgSpeed': 80,
        'bloodGroup': 'O+',
        'badgeIds': ['sweeper', 'Bad Id!', 7],
      });
      expect(r.toJson(), {'minLevel': 3, 'badgeIds': ['sweeper'], 'allowApprovalOverride': true});
    });

    test('epic and legendary patches cannot be required', () {
      const catalogue = [
        RiderBadge(id: 'sweeper', tier: BadgeTier.rare, state: BadgeState.locked),
        RiderBadge(id: 'long_road', tier: BadgeTier.legendary, state: BadgeState.locked),
        RiderBadge(id: 'fifth_sweep', tier: BadgeTier.epic, state: BadgeState.locked),
      ];
      expect(JoinRules.problem(const JoinRules(badgeIds: ['sweeper']), catalogue), isNull);
      expect(JoinRules.problem(const JoinRules(badgeIds: ['long_road']), catalogue), contains('surprise'));
      expect(JoinRules.problem(const JoinRules(badgeIds: ['fifth_sweep']), catalogue), isNotNull);
    });

    test('preview lines', () {
      const r = JoinRules(minLevel: 2, minKm: 1000, minRides: 10, badgeIds: ['ghats_explorer']);
      expect(r.previewLines(badgeNames: {'ghats_explorer': 'Ghats explorer'}), ['Road rider and up', '1,000 km', '10 finished rides', 'Ghats explorer']);
    });
  });

  group('eligibility', () {
    test('allowed keys only: SOS, crash, alert, speed and medical keys are dropped', () {
      final r = EligibilityResult.fromJson({
        'qualifies': false,
        'met': [
          {'key': 'minLevel', 'ok': true},
          {'key': 'noSos', 'ok': true},
          {'key': 'crashFree', 'ok': true},
        ],
        'missing': [
          {'key': 'minKm', 'need': 4000, 'have': 3660},
          {'key': 'avgSpeed', 'need': 80, 'have': 60},
          {'key': 'missingAlerts', 'need': 0, 'have': 2},
          {'key': 'medical', 'need': 'O+'},
        ],
      });
      expect([for (final m in r.met) m.key], ['minLevel']);
      expect([for (final m in r.missing) m.key], ['minKm']);
      expect(r.countLine, '1 of 2 met');
      expect(r.headline, 'Almost there, 340 km to go');
      expect(r.missing.single.youLine, '3,660 so far · 340 km to go');
      for (final k in [...r.met, ...r.missing].map((c) => c.key)) {
        expect(JoinKeys.isAllowed(k), isTrue, reason: k);
      }
    });

    test('a club where every listed condition was dropped still never says "qualifies" from bad keys', () {
      final r = EligibilityResult.fromJson({'qualifies': true, 'missing': [{'key': 'minRides', 'need': 10, 'have': 4}]});
      expect(r.qualifies, isFalse);
    });

    test('met rows without a need get a key-only label, or the need from the rules', () {
      final r = EligibilityResult.fromJson({
        'qualifies': true,
        'met': [{'key': 'minLevel', 'ok': true}, {'key': 'minKm', 'ok': true}, {'key': 'badge:sweeper', 'ok': true}],
      });
      expect([for (final m in r.met) m.label(badgeNames: const {'sweeper': 'Sweeper'})], ['Rider level', 'Verified km', 'Sweeper patch']);
      const rules = JoinRules(minLevel: 2, minKm: 1000);
      expect(r.met[0].withNeedFrom(rules).label(), 'Road rider or above');
      expect(r.met[1].withNeedFrom(rules).label(), '1,000 verified km');
    });

    test('badge keys: badge:<id> and badgeIds with a need', () {
      expect(JoinKeys.normalise('badge:ghats_explorer'), 'badge:ghats_explorer');
      expect(JoinKeys.normalise('badgeIds', need: 'sweeper'), 'badge:sweeper');
      expect(JoinKeys.normalise('km'), 'minKm');
      expect(JoinKeys.normalise('sos'), isNull);
    });

    test('evaluate on the phone: board "You qualify 4 of 4"; lead level kept separate', () {
      const rules = JoinRules(minLevel: 2, minKm: 1000, minRides: 10, badgeIds: ['ghats_explorer'], leadMinLevel: 4);
      final r = ClubEligibility.evaluate(rules,
          level: 3, counters: const RiderCounters(km: 3660, rides: 41, groupRides: 27, ledOrSwept: 3), earnedBadgeIds: {'ghats_explorer'});
      expect(r.qualifies, isTrue);
      expect(r.countLine, '4 of 4 met');
      expect(r.headline, 'You qualify');
      expect(r.lead!.ok, isFalse);
      expect(r.lead!.label(), 'Road captain or above');
      expect(r.met.first.youLine, "You're a Pack rider");
    });

    test('evaluate: "2 of 3 met, almost there, 340 km to go"', () {
      final r = ClubEligibility.evaluate(const JoinRules(minLevel: 3, minKm: 4000, minRides: 10),
          level: 3, counters: const RiderCounters(km: 3660, rides: 41), earnedBadgeIds: const {});
      expect(r.countLine, '2 of 3 met');
      expect(r.headline, 'Almost there, 340 km to go');
    });
  });

  group('Road points ledger', () {
    test('every reason has a plain label; unknown ids never show raw', () {
      for (final r in RpReason.values) {
        expect(r.label, isNot(contains('_')));
        expect(r.label, isNotEmpty);
      }
      expect(RpReason.labelFor('ride_finished'), 'Finished ride');
      expect(RpReason.labelFor('some_new_reason'), 'Road points');
    });

    test('safety never costs points: only a takeback with its reason may be negative', () {
      expect(RpEntry.fromJson({'id': '1', 'reason': 'ride_finished', 'delta': -50}), isNull);
      expect(RpEntry.fromJson({'id': '2', 'reason': 'sos_used', 'delta': -20}), isNull);
      // A takeback without its text is kept (ride totals must match) and shown as "Fair play".
      expect(RpEntry.fromJson({'id': '3', 'reason': 'takeback', 'delta': -10})!.label, 'Fair play');
      final t = RpEntry.fromJson({'id': '4', 'reason': 'takeback', 'delta': -10, 'text': 'Duplicate check-in'})!;
      expect(t.amount, '−10');
      expect(t.label, 'Duplicate check-in · Fair play');
    });

    test('ride with an SOS still earns its finish points', () {
      final e = RpEntry.fromJson({'id': '5', 'reason': 'ride_finished', 'delta': 50, 'rideId': 'G1', 'ref': 'sos'})!;
      expect(e.amount, '+50');
    });

    test('flat entries are grouped by ride, newest first', () {
      final p = RpHistoryPage.fromJson({
        'entries': [
          {'id': 'a', 'reason': 'ride_finished', 'delta': 50, 'rideId': 'R1', 'at': 100},
          {'id': 'b', 'reason': 'club_ride', 'delta': 20, 'rideId': 'R1', 'at': 110},
          {'id': 'c', 'reason': 'invite_rode', 'delta': 70, 'at': 90},
          {'id': 'd', 'reason': 'ride_finished', 'delta': 50, 'rideId': 'R2', 'at': 300},
        ],
        'next': 'cursor1',
      });
      expect(p.groups.map((g) => g.rideId).toList(), ['R2', 'R1', null]);
      expect(p.groups[1].total, 70);
      expect(p.nextBefore, 'cursor1');
    });

    test('no money words in labels', () {
      final money = RegExp(r'(price|buy|purchase|payment|coupon|discount|₹|INR|prize|cash)', caseSensitive: false);
      for (final r in RpReason.values) {
        expect(money.hasMatch(r.label), isFalse, reason: r.label);
      }
    });
  });
}
