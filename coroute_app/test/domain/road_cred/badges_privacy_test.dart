// v3.62 patches (mystery rules, pins) and "who sees my riding" (Visible, hidden stays hidden). Pure Dart.
import 'package:coroute_app/domain/road_cred/badges.dart';
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:coroute_app/domain/road_cred/road_cred_models.dart';
import 'package:flutter_test/flutter_test.dart';

RiderBadge _b(String id, BadgeTier t, BadgeState s, {String? name = 'Name', bool pinned = false}) => RiderBadge(id: id, tier: t, state: s, name: name, pinned: pinned);

void main() {
  group('mystery patches', () {
    test('unearned epic and legendary never show a name, even if one is sent', () {
      for (final tier in [BadgeTier.epic, BadgeTier.legendary]) {
        for (final state in [BadgeState.locked, BadgeState.progress]) {
          final b = RiderBadge.fromJson({'id': 'long_road', 'tier': tier.wire, 'state': state.wire, 'name': 'Long road gold', 'hint': 'Something waits past 15,000 km'})!;
          expect(b.isMystery, isTrue);
          expect(b.name, isNull);
          expect(b.displayName, '???');
          expect(b.hint, 'Something waits past 15,000 km');
          expect(b.titleWithTier, '??? · ${tier.label}');
        }
      }
    });

    test('earned epic shows its name; common and rare in progress show names', () {
      expect(RiderBadge.fromJson({'id': 'x', 'tier': 'legendary', 'state': 'earned', 'name': 'Long road gold'})!.displayName, 'Long road gold');
      expect(RiderBadge.fromJson({'id': 'y', 'tier': 'rare', 'state': 'progress', 'name': 'Ghats explorer', 'progress': {'done': 2, 'total': 3}})!.progressLine, '2 of 3');
      expect(RiderBadge.fromJson({'id': 'z', 'tier': 'common', 'state': 'locked'})!.displayName, '???');
    });

    test('a pinned flag on an unearned patch is ignored', () {
      expect(RiderBadge.fromJson({'id': 'a', 'tier': 'common', 'state': 'progress', 'pinned': true})!.pinned, isFalse);
    });
  });

  group('pins', () {
    final badges = [
      _b('a', BadgeTier.common, BadgeState.earned),
      _b('b', BadgeTier.rare, BadgeState.earned),
      _b('c', BadgeTier.rare, BadgeState.earned),
      _b('d', BadgeTier.epic, BadgeState.earned),
      _b('e', BadgeTier.common, BadgeState.progress),
    ];

    test('at most 3, earned only, no repeats', () {
      expect(BadgePins.maxPins, 3);
      expect(BadgePins.sanitize(['a', 'a', 'e', 'b', 'c', 'd'], badges), ['a', 'b', 'c']);
    });

    test('toggle: full at 3, refused for unearned, unpin works', () {
      var r = BadgePins.toggle(['a', 'b', 'c'], 'd', badges);
      expect(r.full, isTrue);
      expect(r.pins, ['a', 'b', 'c']);
      r = BadgePins.toggle(['a'], 'e', badges);
      expect(r.refused, isTrue);
      r = BadgePins.toggle(['a', 'b', 'c'], 'b', badges);
      expect(r.pins, ['a', 'c']);
      r = BadgePins.toggle(r.pins, 'd', badges);
      expect(r.pins, ['a', 'c', 'd']);
    });
  });

  group('riding privacy', () {
    test('default is club members for every item', () {
      final p = RidingPrivacy.fromJson(null);
      for (final i in RidingItem.values) {
        expect(p.of(i), RidingAudience.club);
      }
      expect(RidingPrivacy.fromJson({'level': 'everyone', 'badges': 'bogus'}).badges, RidingAudience.club);
      expect(RidingPrivacy.fromJson({'level': 'everyone'}).toJson().keys.toSet(), {'level', 'roadPoints', 'badges', 'awards', 'rideStats'});
    });

    test('audiences resolve literally; I always see my own', () {
      const club = RidingViewer(sharesClub: true);
      const friend = RidingViewer(isFriend: true);
      expect(RidingPrivacy.canSee(RidingAudience.everyone, RidingViewer.stranger), isTrue);
      expect(RidingPrivacy.canSee(RidingAudience.club, club), isTrue);
      expect(RidingPrivacy.canSee(RidingAudience.club, friend), isFalse);
      expect(RidingPrivacy.canSee(RidingAudience.friends, friend), isTrue);
      expect(RidingPrivacy.canSee(RidingAudience.friends, club), isFalse);
      expect(RidingPrivacy.canSee(RidingAudience.me, const RidingViewer(sharesClub: true, isFriend: true)), isFalse);
      for (final a in RidingAudience.values) {
        expect(RidingPrivacy.canSee(a, RidingViewer.self), isTrue);
      }
    });

    test('apply gives a value or hidden, never a zero', () {
      final p = RidingPrivacy.defaults.copyWith(RidingItem.roadPoints, RidingAudience.me);
      final v = p.apply(RidingItem.roadPoints, 2140, const RidingViewer(sharesClub: true));
      expect(v.isHidden, isTrue);
      expect(v.valueOrNull, isNull);
      expect(v.toJson((x) => x), {'hidden': true});
      expect(p.apply(RidingItem.roadPoints, 2140, RidingViewer.self).valueOrNull, 2140);
    });
  });

  group('hidden stays hidden', () {
    test('Visible.parse: {hidden:true}, missing and unreadable are hidden', () {
      int? n(Object? v) => v is num ? v.toInt() : null;
      expect(Visible.parse({'hidden': true}, n).isHidden, isTrue);
      expect(Visible.parse(null, n).isHidden, isTrue);
      expect(Visible.parse('abc', n).isHidden, isTrue);
      expect(Visible.parse(0, n), const Visible<int>.shown(0));
    });

    test('rider card: hidden items stay hidden and medical / home fields are never read', () {
      final card = RiderCard.fromJson({
        'username': 'meera.rides',
        'displayName': 'Meera P',
        'level': {'n': 4, 'name': 'Road captain'},
        'roadPoints': 640,
        'badges': {'hidden': true},
        'awards': [
          {'id': 'aw1', 'title': 'Sweeper of the month', 'period': 'Nov'},
        ],
        'rideStats': {'hidden': true, 'km': 9999},
        'bloodGroup': 'O+',
        'medical': {'allergies': 'x'},
        'home': {'lat': 17.1, 'lng': 78.2},
      })!;
      expect(card.level.valueOrNull!.name, 'Road captain');
      expect(card.roadPoints.valueOrNull, 640);
      expect(card.badges.isHidden, isTrue);
      expect(card.rideStats.isHidden, isTrue);
      expect(card.awards.valueOrNull!.single.title, 'Sweeper of the month');
    });

    test('leaderboard: hidden points are unranked and never 0', () {
      final rows = LeaderboardRow.listFrom({
        'members': [
          {'username': 'arjun', 'level': 5, 'roadPoints': 480, 'badgesCount': 12, 'rank': 1},
          {'username': 'sai.r', 'level': 5, 'roadPoints': {'hidden': true}, 'badgesCount': 12, 'rank': null},
          {'username': 'priya', 'level': 2, 'roadPoints': 240, 'badgesCount': {'hidden': true}, 'rank': 7},
        ],
      });
      expect(rows[0].rankLabel, '#1');
      expect(rows[1].roadPoints.isHidden, isTrue);
      expect(rows[1].roadPoints.valueOrNull, isNull);
      expect(rows[1].rank, isNull);
      expect(rows[1].rankLabel, '–');
      expect(rows[2].badgesCount.isHidden, isTrue);
    });
  });

  // v3.62: the gateway now sends the real line (`detail`) for an earned Epic / Legendary patch.
  group('earned patch line from the gateway', () {
    test('the server detail wins once earned; the phone map stays the fallback', () {
      final earned = RiderBadge.fromJson({'id': 'km5000', 'tier': 'epic', 'state': 'earned', 'name': 'Five thousand', 'hint': 'Rode past 5,000 km', 'detail': 'Rode past 5,000 km on CoRoute'})!;
      expect(earned.detail, 'Rode past 5,000 km on CoRoute');
      expect(earned.detailLine, 'Rode past 5,000 km on CoRoute');
      expect(earned.copyWith(revealSeen: true).detailLine, 'Rode past 5,000 km on CoRoute');
      // An older gateway: no detail, teaser hint: the phone's own line.
      final old = RiderBadge.fromJson({'id': 'km5000', 'tier': 'epic', 'state': 'earned', 'name': 'Five thousand', 'hint': 'Something waits past 5,000 km'})!;
      expect(old.detailLine, 'Rode past 5,000 km');
      // A new patch from a newer gateway the phone has no line for: the server line.
      final fresh = RiderBadge.fromJson({'id': 'new_epic', 'tier': 'legendary', 'state': 'earned', 'hint': 'Something waits', 'detail': 'Crossed three states'})!;
      expect(fresh.detailLine, 'Crossed three states');
      // A teaser sent as detail by mistake is never shown as the real line.
      final teaser = RiderBadge.fromJson({'id': 'km5000', 'tier': 'epic', 'state': 'earned', 'hint': 'Something waits past 5,000 km', 'detail': 'Something waits past 5,000 km'})!;
      expect(teaser.detailLine, 'Rode past 5,000 km');
    });

    test('a mystery patch never shows a detail, even if one is sent', () {
      for (final state in [BadgeState.locked, BadgeState.progress]) {
        final b = RiderBadge.fromJson({'id': 'km5000', 'tier': 'epic', 'state': state.wire, 'hint': 'Something waits past 5,000 km', 'detail': 'Rode past 5,000 km'})!;
        expect(b.detail, isEmpty);
        expect(b.detailLine, 'Something waits past 5,000 km');
      }
      // Built directly with a detail: still the teaser while a mystery.
      const direct = RiderBadge(id: 'km5000', tier: BadgeTier.epic, state: BadgeState.progress, hint: 'Something waits past 5,000 km', detail: 'Rode past 5,000 km');
      expect(direct.detailLine, 'Something waits past 5,000 km');
    });
  });

  group('looks', () {
    test('equip only unlocked items of the right kind', () {
      const unlocks = [
        RoadUnlock(id: 'rust', kind: UnlockKind.stampInk, name: 'Rust stamp ink', unlocked: true),
        RoadUnlock(id: 'gold', kind: UnlockKind.cockpitTheme, name: 'Captain cockpit', unlocked: false),
      ];
      expect(Equipped.canEquip(UnlockKind.stampInk, 'rust', unlocks), isTrue);
      expect(Equipped.canEquip(UnlockKind.cockpitTheme, 'gold', unlocks), isFalse);
      expect(Equipped.canEquip(UnlockKind.shareCard, 'rust', unlocks), isFalse);
      expect(Equipped.canEquip(UnlockKind.shareCard, null, unlocks), isTrue);
    });
  });
}
