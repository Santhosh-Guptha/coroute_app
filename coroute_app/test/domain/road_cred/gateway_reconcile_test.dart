// v3.62 STEP 0: the app's parsers read the gateway's answers as built (gateway/src/road_cred.js, road_cred_routes.js,
// crew_routes.js eligibility, push_catalogue.js), not the shapes the app first assumed.
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/road_cred/club_eligibility.dart';
import 'package:coroute_app/domain/road_cred/road_cred_models.dart';
import 'package:coroute_app/domain/road_cred/rp_ledger.dart';
import 'package:coroute_app/domain/road_cred/rp_values.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('history: entries without ids are kept, gateway text is the label, the cursor is the number', () {
    final p = RpHistoryPage.fromJson({
      'ok': true,
      'groups': [
        {
          'rideId': 'GRP-1',
          'at': 300,
          'total': 60,
          'entries': [
            {'at': 300, 'delta': 50, 'reason': 'ride_finished', 'text': 'Finished ride'},
            {'at': 299, 'delta': -10, 'reason': 'takeback', 'text': 'Duplicate check-in'},
            {'at': 298, 'delta': 200, 'reason': 'challenge_done', 'text': 'Challenge done: Ride 3 sunrise routes this month'},
            {'at': 297, 'delta': -5, 'reason': 'takeback', 'text': 'Fair play: points taken back'},
          ],
        },
      ],
      'next': 297,
    });
    expect(p.groups.single.entries, hasLength(4));
    expect(p.groups.single.entries.map((e) => e.id).toSet(), hasLength(4), reason: 'distinct stand-in ids');
    expect(p.nextBefore, '297');
    final e = p.groups.single.entries;
    expect(e[0].label, 'Finished ride');
    expect(e[1].label, 'Duplicate check-in · Fair play');
    expect(e[2].label, startsWith('Challenge done'));
    expect(e[3].label, 'Fair play: points taken back');
    expect(RpReason.parse('challenge_done'), RpReason.challengeDone);
  });

  test('history: an empty page is the end', () {
    expect(RpHistoryPage.fromJson({'groups': [], 'next': null}).nextBefore, isNull);
    expect(RpHistoryPage.fromJson({'groups': [], 'next': 5}).nextBefore, isNull);
  });

  test('unlocks: `slot` is the kind, names come from ids, back to plain sends the default id', () {
    final s = RoadCredSummary.fromJson({
      'level': {'n': 3, 'name': 'Pack rider'},
      'unlocks': [
        {'slot': 'stampInk', 'id': 'rust', 'unlocked': true, 'hint': 'Level 3'},
        {'slot': 'shareCard', 'id': 'gold_thread', 'unlocked': false, 'hint': 'Level 5'},
        {'slot': 'cockpitTheme', 'id': 'night', 'unlocked': false, 'hint': 'common patch'},
      ],
      'equipped': {'shareCard': 'classic', 'stampInk': 'teal', 'cockpitTheme': 'default', 'profileFrame': 'none'},
    })!;
    expect(s.unlocks, hasLength(3));
    expect(s.unlocks[0].name, 'Rust stamp ink');
    expect(s.unlocks[1].name, 'Gold thread share card');
    expect(s.unlocks[1].needLine, 'Unlocks at Level 5');
    expect(s.unlocks[2].needLine, 'Unlocks with a common patch');
    expect(Equipped.body(UnlockKind.stampInk, null), {'stampInk': 'teal'});
    expect(s.equipped.wornId(UnlockKind.profileFrame), 'none');
  });

  test('rider card: the `card` wrapper, earned patches without a state, award lines', () {
    final c = RiderCard.fromJson({
      'ok': true,
      'card': {
        'username': 'meera.rides',
        'level': {'n': 4, 'name': 'Road captain'},
        'roadPoints': 640,
        'badges': [
          {'id': 'km5000', 'tier': 'epic', 'name': 'Five thousand', 'earnedAt': 1, 'pinned': true},
        ],
        'awards': [
          {'id': 'sweeper_of_month', 'name': 'Sweeper of the month', 'crewName': 'Deccan Riders', 'month': '2026-11', 'line': 'Swept 4 club rides'},
        ],
        'rideStats': {'km': 9000, 'rides': 80, 'groupRides': 40, 'ledOrSwept': 7},
      },
    })!;
    expect(c.username, 'meera.rides');
    final b = c.badges.valueOrNull!.single;
    expect(b.earned, isTrue);
    expect(b.displayName, 'Five thousand');
    expect(b.pinned, isTrue);
    final a = c.awards.valueOrNull!.single;
    expect(a.note, 'Swept 4 club rides');
    expect(a.crewName, 'Deccan Riders');
    expect(a.monthLabel, 'Nov');
    expect(c.rideStats.valueOrNull!.groupRides, 40);
  });

  test('club awards: the holder may be hidden', () {
    final club = ClubRoadCred.fromJson({
      'level': {'n': 2, 'name': 'Weekend pack'},
      'awards': [
        {'id': 'sweeper_of_month', 'name': 'Sweeper of the month', 'month': '2026-12', 'settled': false, 'rider': {'hidden': true}},
        {'id': 'pack_host_of_month', 'name': 'Pack host of the month', 'month': '2026-11', 'settled': true, 'rider': {'username': 'arjun', 'line': 'Hosted 3 club rides'}},
      ],
    })!;
    expect(club.awards[0].rider!.isHidden, isTrue);
    expect(club.awards[0].settled, isFalse);
    expect(club.awards[1].rider!.valueOrNull!.username, 'arjun');
  });

  test('challenges: endsInDays, reward, club ids and done', () {
    final list = RoadChallenge.listFrom({
      'challenges': [
        {'id': 'sunrise_3', 'scope': 'me', 'title': 'Ride 3 sunrise routes this month', 'rp': 200, 'joined': true, 'done': true, 'progress': {'done': 3, 'total': 3}, 'endsInDays': 1},
        {'id': 'club_all_home_20', 'scope': 'club', 'title': 'Club: 20', 'progress': {'done': 13, 'total': 20}, 'endsInDays': 12, 'reward': 'Tight pack club patch', 'crewId': 'c1', 'crewName': 'Deccan Riders'},
        {'id': 'club_all_home_20', 'scope': 'club', 'title': 'Club: 20', 'progress': {'done': 2, 'total': 20}, 'endsInDays': 12, 'crewId': 'c2', 'crewName': 'Other'},
      ],
    });
    expect(list[0].endsLine(0), 'Ends in 1 day');
    expect(list[0].completed, isTrue);
    expect(list[0].rewardRp, 200);
    expect(list[1].rewardBadgeName, 'Tight pack club patch');
    expect(list[1].crewId, 'c1');
    expect(list[1].endsLine(0), 'Ends in 12 days');
    expect(list[1].key, isNot(list[2].key));
  });

  test('eligibility: met lists every check once, needs come from rules, canLead, badge have 1/0', () {
    final r = EligibilityResult.fromJson({
      'ok': true,
      'crewId': 'c1',
      'member': false,
      'rules': {'minLevel': 3, 'minKm': 4000, 'badgeIds': ['ghats_explorer'], 'leadMinLevel': 4, 'allowApprovalOverride': false},
      'qualifies': false,
      'met': [
        {'key': 'minLevel', 'ok': true},
        {'key': 'minKm', 'ok': false},
        {'key': 'badge:ghats_explorer', 'ok': true},
      ],
      'missing': [
        {'key': 'minKm', 'need': 4000, 'have': 3660},
      ],
      'canLead': false,
      'allowApprovalOverride': false,
    });
    expect(r.met.map((c) => c.key), ['minLevel', 'badge:ghats_explorer']);
    expect(r.missing.single.key, 'minKm');
    expect(r.total, 3, reason: 'a failing check is not counted twice');
    expect(r.met.first.label(), 'Pack rider or above');
    expect(r.headline, 'Almost there, 340 km to go');
    expect(r.lead!.ok, isFalse);
    expect(r.lead!.need, 4);
    expect(r.allowApprovalOverride, isFalse);
    expect(r.member, isFalse);
    expect(const EligibilityCheck(key: 'badge:x', ok: true, need: 1, have: 1).youLine, 'On your card');
    expect(const EligibilityCheck(key: 'badge:x', ok: false, need: 1, have: 0).youLine, 'Not earned yet');
  });

  test('push: the four UPPER_CASE Road cred types route and have categories', () {
    expect(PushRouting.knownTypes, containsAll(['PATCH_EARNED', 'LEVEL_UP', 'AWARD_WON', 'CLUB_ELIGIBLE']));
    for (final t in ['PATCH_EARNED', 'LEVEL_UP', 'AWARD_WON']) {
      expect(PushRouting.routeFor(t, {'badgeId': 'sunrise'}).destination, PushDestination.roadCred, reason: t);
      expect(NotificationCategories.categoryOf(t), 'reviews');
    }
    expect(PushRouting.routeFor('CLUB_ELIGIBLE', {'crewId': 'c1'}).destination, PushDestination.crewPoll);
    expect(PushRouting.routeFor('CLUB_ELIGIBLE', const {}).destination, PushDestination.crewInvites);
    expect(NotificationCategories.categoryOf('CLUB_ELIGIBLE'), 'social');
  });

  test('point values mirror the gateway POINTS, and no way to earn uses speed', () {
    expect(RpValues.of(RpReason.rideFinished), 50);
    expect(RpValues.of(RpReason.packTogether), 20);
    expect(RpValues.of(RpReason.hosted), 40);
    for (final w in RpValues.ways) {
      expect('${w.title} ${w.sub}'.toLowerCase(), isNot(contains('speed')));
      expect('${w.title} ${w.sub}'.toLowerCase(), isNot(contains('alert')), reason: 'a safety check never costs a point');
    }
  });
}
