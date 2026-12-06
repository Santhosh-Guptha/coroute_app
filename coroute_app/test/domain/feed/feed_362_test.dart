// v3.62 community feed, rider feed, Upcoming trips, early join (owner, 6 Dec 2026): the pure rules and models.
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/domain/events/event_card.dart';
import 'package:coroute_app/domain/feed/feed_models.dart';
import 'package:coroute_app/domain/feed/feed_rules.dart';
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';

/// A straight 20 km line going north from (17.0, 78.0), one point every ~111 m.
List<(double, double)> _line({int n = 181}) => [for (var i = 0; i < n; i++) (17.0 + i * 0.001, 78.0)];

void main() {
  group('FeedText (same rules as the gateway feedText)', () {
    test('plain riding text passes; empty only when required', () {
      expect(FeedText.problem('Sunrise loop to Ananthagiri. Tea at the view point, 142 km.'), isNull);
      expect(FeedText.problem(''), isNull);
      expect(FeedText.problem('  ', required: true), 'Write something first.');
    });
    test('links, e-mails, phone numbers, handles and money asks are refused', () {
      expect(FeedText.problem('details at www.example.com'), contains('links'));
      expect(FeedText.problem('mail rider@example.com'), contains('links'));
      expect(FeedText.problem('call 98765 43210'), contains('phone'));
      expect(FeedText.problem('ping @meena_rides'), contains('handles'));
      expect(FeedText.problem('send money to the host'), contains('money'));
    });
    test('length limit uses characters, comments have their own', () {
      expect(FeedText.problem('a' * 501), 'Up to 500 characters.');
      expect(FeedText.problem('a' * 301, max: FeedLimits.commentMax), 'Up to 300 characters.');
      expect(FeedText.problem('a' * 300, max: FeedLimits.commentMax), isNull);
    });
    test('gateway reasons have plain words', () {
      expect(FeedWords.reasonText('NUMBER'), 'Please leave out phone numbers.');
      expect(FeedWords.reasonText('whatever'), 'Please change this text.');
    });
  });

  group('FeedRoutePrep (ends and private places never leave the phone)', () {
    test('the first and last kilometre are cut', () {
      final line = _line();
      final out = FeedRoutePrep.prepare(line, const []);
      expect(out, isNotEmpty);
      expect(out.first.$1, greaterThan(17.0 + 0.0089)); // ~1 km north of the start
      expect(out.last.$1, lessThan(17.18 - 0.0089));
    });
    test('points near a private place are cut too', () {
      final home = const PrivatePlace(label: 'Home', lat: 17.09, lng: 78.0, radiusM: 500);
      final out = FeedRoutePrep.prepare(_line(), [home]);
      expect(out.any((p) => PrivatePlaces.distanceM(p.$1, p.$2, home.lat, home.lng) < 500), isFalse);
    });
    test('too short to share = empty; payload rounds to 5 decimals', () {
      expect(FeedRoutePrep.prepare(_line(n: 15), const []), isEmpty);
      expect(FeedRoutePrep.payload(const [(17.1234567, 78.7654321)]), [
        [17.12346, 78.76543],
      ]);
      expect(FeedRoutePrep.km(_line()), closeTo(20, 0.2));
    });
  });

  group('Early join (48 h window, at most 60 % of the seats)', () {
    final now = DateTime(2026, 12, 6, 10);
    test('max seats is 60 % rounded down', () {
      expect(EarlyJoinRules.maxSeats(10), 6);
      expect(EarlyJoinRules.maxSeats(1), 0);
    });
    test('valid setup passes; each broken rule has its words', () {
      final opens = DateTime(2026, 12, 10, 20), every = DateTime(2026, 12, 12, 20), start = DateTime(2026, 12, 13, 5);
      String? p({DateTime? o, DateTime? e, int seats = 10, int early = 4, Set<String> g = const {'followers'}}) =>
          EarlyJoinRules.problem(opensAt: o ?? opens, everyoneAt: e ?? every, seats: seats, earlySeats: early, groups: g, startAt: start, now: now);
      expect(p(), isNull);
      expect(p(e: opens), contains('after'));
      expect(p(o: DateTime(2026, 12, 9, 20)), contains('48 hours'));
      expect(p(o: DateTime(2026, 12, 1)), anyOf(contains('past'), contains('48 hours')));
      expect(p(e: DateTime(2026, 12, 13, 6), o: DateTime(2026, 12, 12, 6)), contains('before it starts'));
      expect(p(early: 7), contains('1 to 6'));
      expect(p(seats: 1, early: 1), contains('too few'));
      expect(p(g: const {}), contains('who'));
    });
    test('group words read naturally', () {
      expect(EarlyJoinRules.groupWords(['followers']), 'followers');
      expect(EarlyJoinRules.groupWords(['followers', 'interested', 'past_riders']), 'followers, interested riders and past riders');
      expect(EarlyJoinRules.groupWords(const []), 'some riders');
    });
  });

  group('Blur boxes (manual plate blur on the phone)', () {
    test('boxes stay inside the photo and never get too small', () {
      final b = const BlurBox(0.9, 0.9, 0.3, 0.3).clamp();
      expect(b.left + b.width, lessThanOrEqualTo(1.0));
      expect(b.top + b.height, lessThanOrEqualTo(1.0));
      final tiny = const BlurBox(0.5, 0.5, 0.2, 0.1).resized(-1, -1);
      expect(tiny.width, BlurBox.minSide);
      expect(tiny.height, BlurBox.minSide);
      final moved = BlurBox.plate(0).moved(-5, -5);
      expect(moved.left, 0);
      expect(moved.top, 0);
    });
    test('new boxes step down and right so they do not hide each other', () {
      expect(BlurBox.plate(1).left, greaterThan(BlurBox.plate(0).left));
      expect(BlurBox.blockPx(30, 20), 6);
      expect(BlurBox.blockPx(240, 120), 10);
    });
  });

  group('Words', () {
    final now = DateTime(2026, 12, 6, 12);
    test('time ago, dates and labels', () {
      expect(FeedWords.ago(now.subtract(const Duration(minutes: 40)), now: now), '40 min');
      expect(FeedWords.ago(now.subtract(const Duration(hours: 2)), now: now), '2 h');
      expect(FeedWords.ago(now.subtract(const Duration(days: 1, hours: 2)), now: now), 'yesterday');
      expect(FeedWords.ago(DateTime(2026, 11, 20), now: now), '20 Nov');
      expect(FeedWords.when(DateTime(2026, 12, 13, 5, 30)), 'Sun 13 Dec, 5:30 am');
      expect(FeedWords.tile(DateTime(2026, 12, 13)), ('SUN', '13', 'DEC'));
      expect(FeedWords.kindLabel('long', 2), 'Long ride · 2 days');
      expect(FeedWords.seatsLeft(0), 'Full');
      expect(FeedWords.seatsLeft(1), '1 seat left');
      expect(FeedWords.pillionFree(null), '');
      expect(FeedWords.duration(250), '4 h 10 min');
      expect(FeedWords.km(142.4), '142 km');
      expect(FeedWords.initials('Deccan Riders Club'), 'DR');
      expect(FeedWords.postReportReasons['MINOR'], 'Shows a child or minor');
      expect(FeedWords.levelLabel(null), 'Trips only');
    });
  });

  group('Models (gateway feed_routes.js answers)', () {
    test('posts, folded lines, routes and linked trips parse', () {
      final items = FeedPost.listOf({
        'items': [
          {
            'postId': 'fp_0123456789abcdef',
            'scope': 'rider',
            'kind': 'RIDE',
            'text': 'Sunrise loop',
            'at': 1765000000000,
            'audience': 'followers',
            'photos': ['/api/feed/photos/fph_0123456789abcdef01234567'],
            'likeCount': 3,
            'liked': true,
            'author': {'userId': 'u_1', 'name': 'Meena'},
            'route': {
              'km': 142,
              'durationMin': 250,
              'points': [
                [17.1, 78.1],
                [17.2, 78.2],
              ],
            },
          },
          {'folded': true, 'count': 4, 'at': 1765000000000, 'crew': {'crewId': 'cr_deccan01', 'name': 'Deccan Riders Club'}},
          {'scope': 'crew'}, // no id: dropped
        ],
      });
      expect(items, hasLength(2));
      expect(items.first.hasRoute, isTrue);
      expect(items.first.who, 'Meena');
      expect(items.first.copyWith(liked: false, likeCount: 2).likeCount, 2);
      expect(items.last.folded, isTrue);
      expect(items.last.foldedCount, 4);
      final f = CommunityFollow.fromJson({'canFollow': true, 'following': true, 'level': 'MUTED', 'mutedUntil': 1765000000000, 'canPost': true, 'notifiedToday': 2});
      expect(f.mutedUntil, isNotNull);
      expect(f.notifiedToday, 2);
    });

    test('EventCard: community and operator cards; ids for opening', () {
      final cards = EventCard.listOf({
        'events': [
          {
            'eventId': 'crd_0123456789abcdef',
            'source': 'community',
            'title': 'Srisailam weekend',
            'startAt': DateTime(2026, 12, 13, 5).millisecondsSinceEpoch,
            'days': 2,
            'kind': 'long',
            'orgName': 'Deccan Riders Club',
            'left': 6,
            'interestedCount': 42,
            'earlyJoin': {'opensAt': 1, 'everyoneAt': 2, 'seats': 6, 'taken': 1, 'groups': ['followers'], 'phase': 'early', 'eligible': true},
            'open': {'type': 'clubRide', 'crewId': 'cr_deccan01', 'rideId': 'crd_0123456789abcdef'},
          },
          {'eventId': 'op_1', 'source': 'operator', 'title': 'Spiti tour', 'startAt': DateTime(2026, 12, 21).millisecondsSinceEpoch, 'open': {'type': 'operatorTrip', 'tripId': 'ot_1'}},
          {'eventId': 'bad', 'title': 'No date'},
        ],
      });
      expect(cards, hasLength(2));
      expect(cards.first.earlyJoin!.open, isTrue);
      expect(cards.first.earlyJoin!.left, 5);
      expect(cards.first.crewId, 'cr_deccan01');
      expect(cards.last.operator, isTrue);
      expect(cards.last.openType, 'operatorTrip');
      expect(cards.first.copyWith(myInterest: true, interestedCount: 43).interestedCount, 43);
    });

    test('EventFilter query: distance only with a fix (rounded to ~1 km); calendar per day', () {
      final now = DateTime(2026, 12, 6, 10); // a Sunday
      expect(const EventFilter().query(now: now), '');
      final q = const EventFilter(maxKm: 100, kind: 'long', pillion: true, source: 'operator').query(now: now, lat: 17.38512, lng: 78.48671);
      expect(q, contains('lat=17.39'));
      expect(q, contains('lng=78.49'));
      expect(q, contains('km=100'));
      expect(q, contains('pillion=1'));
      expect(q, contains('source=operator'));
      expect(const EventFilter(maxKm: 100).query(now: now), isNot(contains('km=')));
      final (from, to) = EventRange.weekend.window(now);
      expect(from, now);
      expect(to, DateTime(2026, 12, 7));
      final card = EventCard(eventId: 'e', source: 'community', title: 't', startAt: DateTime(2026, 12, 31, 6), days: 2);
      final by = EventCalendar.byDay([card], year: 2026, month: 12);
      expect(by.keys, [DateTime(2026, 12, 31)]);
      expect(EventCalendar.dayLabel(DateTime(2026, 12, 21), 4), '21 December, 4 trips');
      expect(EventCalendar.leadingBlanks(2026, 12), 1); // 1 Dec 2026 is a Tuesday
    });
  });

  group('Push routing and categories', () {
    test('feed pushes open the ride page, the club page or the post; never the planned trip path', () {
      for (final t in ['COMMUNITY_TRIP', 'COMMUNITY_TRIP_EARLY', 'COMMUNITY_TRIP_SEATS', 'COMMUNITY_TRIP_CHANGED']) {
        final r = PushRouting.routeFor(t, {'crewId': 'cr_deccan01', 'rideId': 'crd_0123456789abcdef'});
        expect(r.destination, PushDestination.crewPoll, reason: t);
        expect(r.rideId, 'crd_0123456789abcdef');
        expect(NotificationCategories.categoryOf(t), 'community');
        expect(PushRouting.knownTypes, contains(t));
      }
      expect(PushRouting.routeFor('COMMUNITY_POST', {'crewId': 'cr_deccan01', 'postId': 'fp_0123456789abcdef'}).destination, PushDestination.crewPoll);
      final c = PushRouting.routeFor('FEED_COMMENT', {'postId': 'fp_0123456789abcdef'});
      expect(c.destination, PushDestination.feedPost);
      expect(c.postId, 'fp_0123456789abcdef');
      expect(c.withAction('x').postId, 'fp_0123456789abcdef');
      expect(PushRouting.routeFor('FEED_COMMENT', {'postId': '../etc'}).destination, PushDestination.none);
      expect(NotificationCategories.categoryOf('FEED_COMMENT'), 'community');
      // The planned trips' TRIP_CHANGED is untouched.
      expect(NotificationCategories.categoryOf('TRIP_CHANGED'), 'rides');
    });
  });
}
