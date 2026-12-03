// v3.62 wave 3 Home, Explore and trips rules (pure Dart): the Home card layout and modes, the next patch tease, the
// RSVP words mapped to the existing wire values, the My trips filter, and the Explore feed and filter choices.
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/domain/explore/explore_config.dart';
import 'package:coroute_app/domain/explore/explore_feed_v362.dart';
import 'package:coroute_app/domain/home/home_layout_v362.dart';
import 'package:coroute_app/domain/ride/ride_kind.dart';
import 'package:coroute_app/domain/road_cred/badges.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/domain/trips/trips_v362.dart';

void main() {
  group('HomeLayout', () {
    test('defaults show every card in the built-in order', () {
      expect(HomeLayout.defaults.visible, HomeCard.values);
      expect(HomeLayout.defaults.isDefault, isTrue);
    });

    test('fromJson drops unknown and duplicate cards and appends missing ones', () {
      final l = HomeLayout.fromJson({
        'order': ['bike', 'nope', 'bike', 'stats'],
        'hidden': ['crews', 'zzz'],
      });
      expect(l.order.first, HomeCard.bike);
      expect(l.order[1], HomeCard.stats);
      expect(l.order.toSet(), HomeCard.values.toSet());
      expect(l.order.length, HomeCard.values.length);
      expect(l.hidden, {HomeCard.crews});
      expect(l.visible.contains(HomeCard.crews), isFalse);
      expect(HomeLayout.fromJson('garbage'), HomeLayout.defaults);
    });

    test('move and show round-trip through JSON', () {
      final l = HomeLayout.defaults.move(HomeCard.bike, -1).setShown(HomeCard.stats, false);
      final i = l.order.indexOf(HomeCard.bike);
      expect(i, HomeCard.values.indexOf(HomeCard.bike) - 1);
      expect(l.shows(HomeCard.stats), isFalse);
      expect(HomeLayout.fromJson(l.toJson()), l);
      // Moving past the ends does nothing.
      expect(HomeLayout.defaults.move(HomeCard.values.first, -1), HomeLayout.defaults);
      expect(HomeLayout.defaults.move(HomeCard.values.last, 1), HomeLayout.defaults);
    });
  });

  group('HomeModes', () {
    final now = DateTime(2026, 12, 3, 9);
    test('a live ride wins, then a trip today, then a new rider', () {
      final today = DateTime(2026, 12, 3, 18).millisecondsSinceEpoch;
      final tomorrow = DateTime(2026, 12, 4, 6).millisecondsSinceEpoch;
      expect(HomeModes.pick(rideActive: true, nextTripAt: today, rides: 0, hasTrips: true, now: now), HomeMode.rideActive);
      expect(HomeModes.pick(rideActive: false, nextTripAt: today, rides: 5, hasTrips: true, now: now), HomeMode.rideToday);
      expect(HomeModes.pick(rideActive: false, nextTripAt: tomorrow, rides: 5, hasTrips: true, now: now), HomeMode.normal);
      expect(HomeModes.pick(rideActive: false, rides: 0, hasTrips: false, now: now), HomeMode.newRider);
      expect(HomeModes.pick(rideActive: false, rides: 1, hasTrips: false, now: now), HomeMode.normal);
    });

    test('T-minus text', () {
      expect(HomeModes.tMinus(now.add(const Duration(hours: 2, minutes: 10)).millisecondsSinceEpoch, now), '2 h 10 m');
      expect(HomeModes.tMinus(now.add(const Duration(minutes: 45)).millisecondsSinceEpoch, now), '45 m');
      expect(HomeModes.tMinus(now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch, now), 'Now');
    });
  });

  group('next patch', () {
    test('the unearned patch with the most progress; a tie goes to the rarer tier; mystery names stay hidden', () {
      const a = RiderBadge(id: 'a', tier: BadgeTier.common, state: BadgeState.progress, name: 'Chai stop', done: 1, total: 3);
      const b = RiderBadge(id: 'b', tier: BadgeTier.epic, state: BadgeState.progress, name: 'Secret', done: 2, total: 6);
      const c = RiderBadge(id: 'c', tier: BadgeTier.rare, state: BadgeState.earned, name: 'Done', done: 3, total: 3);
      expect(nextPatch([a, b, c])?.id, 'b');
      expect(nextPatchTitle(b), 'Next patch: ??? · Epic');
      expect(nextPatch([c]), isNull);
      expect(nextPatch(const []), isNull);
    });
  });

  group('RSVP words', () {
    test('map to the existing going / maybe / declined wire values', () {
      expect(RsvpChoice.countMeIn.label, 'Count me in');
      expect(RsvpChoice.weatherPlaysNice.label, 'If the weather plays nice');
      expect(RsvpChoice.notThisTime.label, 'Not this time');
      expect(rsvpWire(RsvpChoice.countMeIn.rsvp), 'going');
      expect(rsvpWire(RsvpChoice.weatherPlaysNice.rsvp), 'maybe');
      expect(rsvpWire(RsvpChoice.notThisTime.rsvp), 'declined');
      for (final c in RsvpChoice.values) {
        expect(RsvpChoice.of(c.rsvp), c);
      }
      expect(RsvpChoice.of(TripRsvp.none), isNull);
    });
  });

  group('TripsFilter', () {
    TripSummary t(String id, {RideKind kind = RideKind.together, String role = 'rider', String rsvp = 'going'}) =>
        TripSummary.fromJson({'tripId': id, 'name': id, 'rideKind': kind.wire, 'myRole': role, 'myRsvp': rsvp});
    final trips = [t('TRP-A', role: 'host'), t('TRP-B', kind: RideKind.destination), t('TRP-C', rsvp: 'maybe'), t('TRP-D', role: 'invited', rsvp: 'invited')];

    test('kind and my part, with a count for the badge', () {
      expect(TripsFilter.none.count, 0);
      expect(TripsFilter.none.apply(trips).length, 4);
      final host = TripsFilter.none.copyWith(part: TripPart.host);
      expect(host.apply(trips).map((x) => x.tripId), ['TRP-A']);
      expect(host.count, 1);
      final dest = host.copyWith(kind: RideKind.destination, part: TripPart.any);
      expect(dest.apply(trips).map((x) => x.tripId), ['TRP-B']);
      expect(dest.copyWith(clearKind: true).kind, isNull);
      expect(TripsFilter.none.copyWith(part: TripPart.maybe).apply(trips).map((x) => x.tripId), ['TRP-C']);
    });

    test('when tags and T-minus', () {
      final now = DateTime(2026, 12, 3, 9);
      TripSummary at(DateTime d, [String status = 'PLANNED']) => TripSummary.fromJson({'tripId': 'TRP-X', 'status': status, 'scheduledAt': d.millisecondsSinceEpoch});
      expect(tripWhenTag(at(DateTime(2026, 12, 3, 18)), now), 'Today');
      expect(tripWhenTag(at(DateTime(2026, 12, 4, 6)), now), 'Tomorrow');
      expect(tripWhenTag(at(DateTime(2026, 12, 7, 6)), now), 'In 4 days');
      expect(tripWhenTag(at(DateTime(2026, 12, 3, 18), 'LIVE'), now), 'Live now');
      expect(tripWhenTag(TripSummary.fromJson({'tripId': 'TRP-Y'}), now), 'Draft');
      expect(tripTMinus(at(DateTime(2026, 12, 4, 3)), now), 'T-minus 18 h to wheels up');
      expect(tripTMinus(at(DateTime(2026, 12, 3, 8)), now), isNull);
    });

    test('v3.62 QA: the when tag and T-minus count the same calendar days', () {
      TripSummary at(DateTime d) => TripSummary.fromJson({'tripId': 'TRP-X', 'status': 'PLANNED', 'scheduledAt': d.millisecondsSinceEpoch});
      // Thursday 3 Dec, 10:15 for a Monday 7 Dec 5:30 AM ride: 3 days 19 h away, but 4 calendar days.
      final mon = at(DateTime(2026, 12, 7, 5, 30));
      for (final now in [DateTime(2026, 12, 3, 10, 15), DateTime(2026, 12, 3, 22, 15), DateTime(2026, 12, 3, 0, 1)]) {
        expect(tripWhenTag(mon, now), 'In 4 days', reason: '$now');
        expect(tripTMinus(mon, now), 'T-minus 4 days to wheels up', reason: '$now');
      }
      // Two calendar days but only 32 h away: still days, the same count as the tag.
      expect(tripWhenTag(at(DateTime(2026, 12, 5, 6)), DateTime(2026, 12, 3, 22)), 'In 2 days');
      expect(tripTMinus(at(DateTime(2026, 12, 5, 6)), DateTime(2026, 12, 3, 22)), 'T-minus 2 days to wheels up');
      // Tomorrow, even 30 h away: hours.
      expect(tripWhenTag(at(DateTime(2026, 12, 4, 23)), DateTime(2026, 12, 3, 17)), 'Tomorrow');
      expect(tripTMinus(at(DateTime(2026, 12, 4, 23)), DateTime(2026, 12, 3, 17)), 'T-minus 30 h to wheels up');
      expect(TripPlanRules.calendarDaysUntil(DateTime(2027, 1, 1, 0, 5), DateTime(2026, 12, 31, 23, 55)), 1);
      expect(TripPlanRules.calendarDaysUntil(DateTime(2026, 12, 2, 23), DateTime(2026, 12, 3, 1)), -1);
      expect(TripPlanRules.chip(mon, DateTime(2026, 12, 3, 10, 15)), 'In 4 days');
    });
  });

  group('Explore feed and filter', () {
    test('prefs sanitise, cap moods at 5, reorder and hide sections', () {
      final p = ExploreFeedPrefs.fromJson({
        'moods': ['a', 'b', 'a', 'c', 'd', 'e', 'f'],
        'rangeKm': 100,
        'order': ['categories', 'bogus', 'featured'],
        'hidden': [ExploreSectionId.riderRoutes, ExploreSectionId.suggest],
      });
      expect(p.moods, ['a', 'b', 'c', 'd', 'e']);
      expect(p.rangeKm, 100);
      expect(p.order.take(2), ['categories', 'featured']);
      expect(p.order.toSet(), exploreFeedSections.toSet());
      expect(p.hidden, {ExploreSectionId.riderRoutes});
      expect(ExploreFeedPrefs.fromJson(p.toJson()), p);
      expect(p.toggleMood('z').moods.length, 5);
      expect(p.toggleMood('a').moods, ['b', 'c', 'd', 'e']);
      expect(ExploreFeedPrefs.fromJson({'rangeKm': 123}).rangeKm, isNull);
      final moved = ExploreFeedPrefs.defaults.move(ExploreSectionId.categories, -1);
      expect(moved.order.indexOf(ExploreSectionId.categories), exploreFeedSections.indexOf(ExploreSectionId.categories) - 1);
      expect(ExploreFeedPrefs.defaults.setShown(ExploreSectionId.featured, false).visible.contains(ExploreSectionId.featured), isFalse);
      expect(ExploreFeedPrefs.defaults.isDefault, isTrue);
    });

    test('mood chips: picked moods first, then the admin order; gone categories dropped', () {
      const cats = [ExploreCategory('breakfast', 'Breakfast'), ExploreCategory('ghats', 'Ghats'), ExploreCategory('night', 'Night')];
      final p = const ExploreFeedPrefs(moods: ['night', 'gone']);
      expect(p.chips(cats).map((c) => c.id), ['night', 'breakfast', 'ghats']);
    });

    test('filter: range, kinds and most rider routes', () {
      const near = Destination(id: 'd1', name: 'Near', region: '', lat: 17.40, lng: 78.48, category: DestinationCategory.breakfast);
      const far = Destination(id: 'd2', name: 'Far', region: '', lat: 16.08, lng: 78.86, category: DestinationCategory.weekend, tags: [DestinationCategory.ghats]);
      final ranked = ExploreRanking.rank(const [near, far], lat: 17.385, lng: 78.4867);
      expect(ranked.first.destination.id, 'd1');
      expect(ExploreFilter.none.apply(ranked, const {}).length, 2);
      expect(const ExploreFilter(rangeKm: 50).apply(ranked, const {}).map((r) => r.destination.id), ['d1']);
      expect(const ExploreFilter(kinds: {'ghats'}).apply(ranked, const {}).map((r) => r.destination.id), ['d2']);
      expect(const ExploreFilter(sort: ExploreSort.mostRoutes).apply(ranked, const {'d2': 4, 'd1': 1}).map((r) => r.destination.id), ['d2', 'd1']);
      expect(const ExploreFilter(rangeKm: 50, kinds: {'x'}, sort: ExploreSort.mostRoutes).count, 3);
      // Without a location every place is kept (the range cannot rule it out).
      final noFix = ExploreRanking.rank(const [near, far]);
      expect(const ExploreFilter(rangeKm: 25).apply(noFix, const {}).length, 2);
    });
  });
}
