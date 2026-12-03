// v3.62 reviews: chips per place type, the money-free "Worth the stop", report reasons, delete undo window, and the
// "Later" list (7 days, at most 3) with the unchanged nudge rules (under 5 km/h only, never during SOS). Pure Dart.
import 'package:coroute_app/domain/places/place_dwell.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/places/review_later.dart';
import 'package:coroute_app/domain/places/review_v2.dart';
import 'package:coroute_app/domain/places/ride_end_reviews.dart';
import 'package:flutter_test/flutter_test.dart';

PendingPlaceReview _p(String id, {int at = 1000}) => PendingPlaceReview.fromPrompt(
      PlaceReviewPrompt(place: PlacePoi(id: id, lat: 17.0, lng: 78.0, category: PoiCategory.food, tags: {'name': 'Place $id'}), dwellMin: 22, atMs: at),
      rideId: 'R1',
    );

void main() {
  group('chips per place type', () {
    List<String> ids(String cat) => [for (final c in ReviewChipsV2.forCategory(cat)) c.id];

    test('each type shows its own chips plus the two on every type', () {
      expect(ids('food'), ['tasty', 'clean_toilets', 'bike_parking', 'rider_friendly', 'quick', 'open_late', 'worth_stop', 'good_for_pack']);
      expect(ids('stay'), ['covered_parking', 'gear_drying', 'hot_water', 'rider_friendly', 'quiet', 'worth_stop', 'good_for_pack']);
      expect(ids('fuel'), ['fuel_quality', 'air_pump', 'clean_toilets', 'worth_stop', 'good_for_pack']);
      expect(ids('ev'), ids('fuel'));
      expect(ids('viewpoint'), ['safe_parking', 'shade', 'worth_stop', 'good_for_pack']);
      expect(ids('heritage'), ids('viewpoint'));
      expect(ReviewChipsV2.kindOfPoi(PoiCategory.stay), ReviewPlaceKind.stay);
    });

    test('every new contract id is offered somewhere', () {
      final all = {for (final k in ReviewPlaceKind.values) for (final c in ReviewChipsV2.forKind(k)) c.id};
      expect(all.containsAll(ReviewChipsV2.newIds), isTrue);
    });

    test('good_value is read as "Worth the stop" and sent as worth_stop; never a money word', () {
      expect(ReviewChipsV2.labelFor('good_value'), 'Worth the stop');
      expect(ReviewChipsV2.toSend(['good_value', 'worth_stop', 'hot_water', 'tasty'], 'stay'), ['worth_stop', 'hot_water']);
      final money = RegExp(r'(value|price|cheap|deal|buy|₹|discount|offer)', caseSensitive: false);
      for (final k in ReviewPlaceKind.values) {
        for (final c in ReviewChipsV2.forKind(k)) {
          expect(money.hasMatch(c.label), isFalse, reason: c.label);
          expect(c.id, isNot('good_value'));
        }
      }
    });

    test('covered_parking counts as bike friendly', () {
      expect(ReviewChipsV2.isBikeFriendly('covered_parking'), isTrue);
      expect(ReviewChipsV2.isBikeFriendly('bike_parking'), isTrue);
      expect(ReviewChipsV2.isBikeFriendly('hot_water'), isFalse);
    });

    test('unknown ids get a tidy label', () {
      expect(ReviewChipsV2.labelFor('great_view'), 'Great view');
      expect(ReviewChipsV2.labelFor('new_thing'), 'New thing');
    });
  });

  test('report reasons match the contract', () {
    expect([for (final r in ReviewReportReason.values) r.wire], ['fake', 'rude', 'contact', 'wrong_place', 'other']);
  });

  test('delete undo: restore only within 10 s', () {
    expect(ReviewUndo.canRestore(deletedAtMs: 1000, nowMs: 11000), isTrue);
    expect(ReviewUndo.canRestore(deletedAtMs: 1000, nowMs: 11001), isFalse);
    expect(ReviewUndo.canRestore(deletedAtMs: 1000, nowMs: 999), isFalse);
  });

  test('route filters', () {
    expect(const SuggestFilters(bikeParking: true, stays: true).toQuery(), {'bikeParking': '1', 'stays': '1'});
    expect(const SuggestFilters().any, isFalse);
  });

  test('my reviews parse', () {
    final list = MyPlaceReview.listFrom({
      'reviews': [
        {'reviewId': 'r1', 'placeId': 'p1', 'placeName': 'Krishna homestay', 'rating': 5, 'chips': ['covered_parking', 'gear_drying'], 'helpfulCount': 12},
        {'reviewId': 'bad', 'rating': 9},
      ],
    });
    expect(list.single.summaryLine, '5 of 5 · Secure covered parking, Gear drying');
    expect(list.single.helpfulLine, '12 helpful');
  });

  group('stop nudge gate (unchanged rules)', () {
    test('only under 5 km/h, or after the ride', () {
      expect(StopNudgeGate.stoppedKmh, PlaceDwellTracker.stoppedKmh);
      expect(StopNudgeGate.mayShow(speedKmh: 0, rideEnded: false, emergencyOpen: false), isTrue);
      expect(StopNudgeGate.mayShow(speedKmh: 4.9, rideEnded: false, emergencyOpen: false), isTrue);
      expect(StopNudgeGate.mayShow(speedKmh: 5, rideEnded: false, emergencyOpen: false), isFalse);
      expect(StopNudgeGate.mayShow(speedKmh: 40, rideEnded: false, emergencyOpen: false), isFalse);
      expect(StopNudgeGate.mayShow(speedKmh: double.nan, rideEnded: false, emergencyOpen: false), isFalse);
      expect(StopNudgeGate.mayShow(speedKmh: 40, rideEnded: true, emergencyOpen: false), isTrue);
    });

    test('never during an SOS or crash alarm, whatever the speed', () {
      for (final speed in [0.0, 3.0, 50.0]) {
        for (final ended in [false, true]) {
          expect(StopNudgeGate.mayShow(speedKmh: speed, rideEnded: ended, emergencyOpen: true), isFalse);
        }
      }
    });
  });

  group('Later list', () {
    const day = Duration.millisecondsPerDay;

    test('keeps at most 3, newest first; the oldest goes', () {
      final l = LaterPlaces();
      expect(l.add(_p('a'), nowMs: 1000), isNull);
      expect(l.add(_p('b'), nowMs: 2000), isNull);
      expect(l.add(_p('c'), nowMs: 3000), isNull);
      final out = l.add(_p('d'), nowMs: 4000);
      expect(out!.placeId, 'a');
      expect([for (final e in l.live(nowMs: 5000)) e.placeId], ['d', 'c', 'b']);
      expect(LaterPlaces.maxItems, 3);
    });

    test('the same place again moves to the front, no repeat', () {
      final l = LaterPlaces()
        ..add(_p('a'), nowMs: 1000)
        ..add(_p('b'), nowMs: 2000)
        ..add(_p('a'), nowMs: 3000);
      expect([for (final e in l.live(nowMs: 3000)) e.placeId], ['a', 'b']);
    });

    test('kept 7 days from saving', () {
      final l = LaterPlaces()..add(_p('a'), nowMs: 0);
      expect(l.live(nowMs: 7 * day - 1).length, 1);
      expect(l.live(nowMs: 7 * day).length, 0);
    });

    test('survives a restart (encode / decode) and drops old ones', () {
      final l = LaterPlaces()
        ..add(_p('a'), nowMs: 0)
        ..add(_p('b'), nowMs: 3 * day);
      final back = LaterPlaces.decode(l.encode(), nowMs: 8 * day);
      expect([for (final e in back.items) e.placeId], ['b']);
      expect(LaterPlaces.decode('not json', nowMs: 0).isEmpty, isTrue);
    });

    test('remove (rated or undone) and the snackbar line', () {
      final l = LaterPlaces()..add(_p('a'), nowMs: 0);
      expect(LaterPlaces.savedLine(l.length), 'Saved for later. 1 place is waiting for your word.');
      expect(l.remove('a'), isTrue);
      expect(l.remove('a'), isFalse);
    });

    test('the after-ride list keeps its own limit of 2', () {
      expect(RideEndReviews.maxPlaces, 2);
    });
  });
}
