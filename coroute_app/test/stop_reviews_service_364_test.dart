// v3.64 stops at unmapped places (task #52): the service turns a stop into a polite question at the right moment.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/place_review_service.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/places/stop_dwell.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';

const _min = 60000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late int now;
  var sos = false;
  PlaceReviewService make() => PlaceReviewService(ApiClient(), clock: () => now, loadPrefs: false)
    ..placesSource = (() => const [])
    ..rideActive = (() => true)
    ..rideIdSource = (() => 'GRP-S')
    ..emergencyOpen = (() => sos);

  void stay(PlaceReviewService s, double lat, double lng, int minutes) {
    for (var i = 0; i < minutes; i++) {
      now += _min;
      s.onFix(TrackPoint(ts: now, lat: lat, lng: lng, speedKmh: 0));
    }
  }

  void ride(PlaceReviewService s, int minutes, {double lat = 17.5}) {
    for (var i = 0; i < minutes; i++) {
      now += _min;
      s.onFix(TrackPoint(ts: now, lat: lat + i * 0.01, lng: 78.4, speedKmh: 45));
    }
  }

  test('30 min food stop: no question while there or riding; asked at the next stop', () {
    now = 1000 * _min;
    sos = false;
    final s = make();
    stay(s, 17.4, 78.4, 30);
    expect(s.prompt, isNull, reason: 'still there (maybe eating)');
    ride(s, 6);
    expect(s.prompt, isNull, reason: 'never while riding');
    stay(s, 17.6, 78.4, 1);
    final p = s.prompt;
    expect(p, isNotNull);
    expect(p!.isStop, isTrue);
    expect(p.askReason, isFalse);
    expect(p.place.category, PoiCategory.food);
    expect(p.title, 'How was your food stop?');
    s.dispose();
  });

  test('90 min stop asks why; an open SOS holds every question', () {
    now = 5000 * _min;
    sos = true;
    final s = make();
    stay(s, 17.4, 78.4, 90);
    ride(s, 6);
    stay(s, 17.6, 78.4, 2);
    expect(s.prompt, isNull, reason: 'SOS open');
    sos = false;
    stay(s, 17.6, 78.4, 1);
    expect(s.prompt?.askReason, isTrue);
    expect(s.prompt?.title, 'Why did you stop here?');
    expect(PlaceReviewService.placeForReason(s.prompt!, StopReason.stay).category, PoiCategory.stay);
    s.dispose();
  });

  test('2 h stay is asked while still there (stopped)', () {
    now = 9000 * _min;
    sos = false;
    final s = make();
    stay(s, 17.4, 78.4, 121);
    expect(s.prompt?.place.category, PoiCategory.stay);
    expect(s.prompt?.title, 'How was your stay?');
    s.dispose();
  });
}
