// v3.62 part D (item 16): share cards could show where a ride starts (often home). A rider with no privacy zone is
// asked once (per rider, remembered) "Hide where your ride starts and ends?"; "Hide start and end" adds a zone around
// the raw start through PrivatePlacesStore.shared (per rider), and every card already leaves zones off.
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/private_places_store.dart';
import 'package:coroute_app/domain/privacy/hide_ride_ends.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/domain/tracking/geo_math.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/presentation/invite_share_v362/studio_sources_v362.dart';
import 'package:coroute_app/presentation/privacy/hide_ride_ends_sheet.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart' show RideShareData;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A straight ride north from (17.40, 78.40), ~11 m per point, 20 km long.
List<LatLng> _ride() => [for (var i = 0; i <= 1800; i++) LatLng(17.40 + i * 0.0001, 78.40)];

RideShareData _data() => RideShareData(
      tripName: 'Chai run',
      date: DateTime(2026, 11, 29, 6, 10),
      distanceM: 20000,
      riders: 3,
      stops: 1,
      sketch: _ride(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = PrivatePlacesStore.shared;
  setUp(() {
    store.resetForTest();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(store.resetForTest);

  group('HideRideEnds (pure)', () {
    test('asks only a signed-in rider with no zone, never asked, with a real start', () {
      expect(HideRideEnds.shouldAsk(riderId: 'r1', hasZones: false, asked: false, start: (17.4, 78.4)), isTrue);
      expect(HideRideEnds.shouldAsk(riderId: 'r1', hasZones: true, asked: false, start: (17.4, 78.4)), isFalse);
      expect(HideRideEnds.shouldAsk(riderId: 'r1', hasZones: false, asked: true, start: (17.4, 78.4)), isFalse);
      expect(HideRideEnds.shouldAsk(riderId: null, hasZones: false, asked: false, start: (17.4, 78.4)), isFalse);
      expect(HideRideEnds.shouldAsk(riderId: 'r1', hasZones: false, asked: false, start: null), isFalse);
    });

    test('start is the first usable raw point; the zone has the default radius', () {
      expect(HideRideEnds.startOf([(0, 0), (double.nan, 1), (17.4, 78.4), (17.5, 78.5)]), (17.4, 78.4));
      expect(HideRideEnds.startOf(const []), isNull);
      final z = HideRideEnds.zoneAt((17.4, 78.4));
      expect(z.radiusM, PrivatePlaces.defaultRadiusM);
      expect(z.label, HideRideEnds.zoneLabel);
      expect(HideRideEnds.keyFor('r1'), isNot(HideRideEnds.keyFor('r2')));
    });
  });

  group('cards leave zones off (verified)', () {
    test('sanitizeTrail drops every point inside a zone in the middle of the route, and the first / last 500 m', () {
      const mid = PrivatePlace(label: 'Friend', lat: 17.49, lng: 78.40, radiusM: 1000);
      final out = TripCardPrivacy.sanitizeTrail(_ride(), zones: const [mid]).points;
      expect(out, isNotEmpty);
      for (final p in out) {
        expect(PrivatePlaces.distanceM(mid.lat, mid.lng, p.latitude, p.longitude), greaterThanOrEqualTo(1000));
      }
      expect(PrivatePlaces.distanceM(17.40, 78.40, out.first.latitude, out.first.longitude), greaterThanOrEqualTo(490));
    });

    test('the studio card of a ride report uses the signed-in rider\'s zones; retrimmed() applies a new zone', () async {
      await store.useRider('rider_a');
      final before = StudioInput.rideRecap(_data());
      expect(before.rawStart, (17.40, 78.40));
      // A 1 km zone at the start reaches past the 500 m trim.
      expect(before.trail.any((p) => PrivatePlaces.distanceM(17.40, 78.40, p.latitude, p.longitude) < 1000), isTrue);
      expect(await store.add(const PrivatePlace(label: 'Home', lat: 17.40, lng: 78.40, radiusM: 1000)), isTrue);
      final after = before.retrimmed();
      expect(after.trail, isNotEmpty);
      expect(after.trail.any((p) => PrivatePlaces.distanceM(17.40, 78.40, p.latitude, p.longitude) < 1000), isFalse);
      expect(StudioInput.rideRecap(_data()).trail.any((p) => PrivatePlaces.distanceM(17.40, 78.40, p.latitude, p.longitude) < 1000), isFalse);
      // Another rider on this phone never gets rider A's zone.
      await store.useRider('rider_b');
      expect(StudioInput.rideRecap(_data()).trail.any((p) => PrivatePlaces.distanceM(17.40, 78.40, p.latitude, p.longitude) < 1000), isTrue);
    });
  });

  test('a planned trip invite never offers it (its line starts where the host planned, not at the rider)', () {
    final line = GeoMath.encodePolyline([for (var i = 0; i < 50; i++) (17.40 + i * 0.001, 78.40)]);
    final detail = TripDetail.fromJson({'tripId': 'TRP-1', 'name': 'Chai run', 'polyline': line});
    final input = StudioInput.tripInvite(detail.summary, detail: detail, link: 'https://coroute.app/j/X');
    expect(input.trail, isNotEmpty, reason: 'the card still draws the (trimmed) line');
    expect(input.rawStart, isNull);
  });

  group('the sheet', () {
    Future<bool?> ask(WidgetTester tester, (double, double)? start, {String? tap}) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () async => result = await maybeAskHideRideEnds(ctx, start: start), child: const Text('share')))),
      ));
      await tester.tap(find.text('share'));
      await tester.pumpAndSettle();
      if (tap != null) {
        expect(find.byKey(const Key('hide_ride_ends_sheet')), findsOneWidget);
        expect(find.text('Hide where your ride starts and ends?'), findsOneWidget);
        await tester.tap(find.byKey(Key(tap)));
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('"Hide start and end" adds a zone at the raw start for this rider, once', (tester) async {
      await tester.runAsync(() => store.useRider('rider_a'));
      expect(await ask(tester, (17.40, 78.40), tap: 'hide_ride_ends_yes'), isTrue);
      expect(store.places, hasLength(1));
      expect(store.places.single.lat, 17.40);
      expect(store.places.single.radiusM, PrivatePlaces.defaultRadiusM);
      expect(store.riderId, 'rider_a');
      // Has a zone now: never asked again.
      expect(await ask(tester, (17.40, 78.40)), isFalse);
      expect(find.byKey(const Key('hide_ride_ends_sheet')), findsNothing);
    });

    testWidgets('"Not now" adds nothing and is remembered for this rider only', (tester) async {
      await tester.runAsync(() => store.useRider('rider_a'));
      expect(await ask(tester, (17.40, 78.40), tap: 'hide_ride_ends_not_now'), isFalse);
      expect(store.places, isEmpty);
      expect(await ask(tester, (17.40, 78.40)), isFalse, reason: 'asked once');
      expect(find.byKey(const Key('hide_ride_ends_sheet')), findsNothing);
      await tester.runAsync(() => store.useRider('rider_b'));
      expect(await ask(tester, (17.40, 78.40), tap: 'hide_ride_ends_not_now'), isFalse, reason: 'rider B is asked too');
    });

    testWidgets('a rider who already has a zone, or a card with no route, is never asked', (tester) async {
      await tester.runAsync(() async {
        await store.useRider('rider_a');
        await store.add(const PrivatePlace(label: 'Work', lat: 17.50, lng: 78.50));
      });
      expect(await ask(tester, (17.40, 78.40)), isFalse);
      expect(store.places, hasLength(1));
      await tester.runAsync(() => store.useRider('rider_c'));
      expect(await ask(tester, null), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(HideRideEnds.keyFor('rider_c')), isNull, reason: 'not used up by a card without a route');
    });
  });
}
