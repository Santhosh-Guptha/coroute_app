import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<TripBreadcrumbPoint> trail(int n) =>
      List.generate(n, (i) => TripBreadcrumbPoint(lat: 17 + i / 1000, lng: 78, speedKmh: 40, heading: 0, timestamp: i * 1000));

  TripHistoryModel trip(String id, {int points = 0, int? trailPoints}) => TripHistoryModel(
        tripId: id,
        tripName: 'Ride $id',
        startTimeEpochMs: 1000,
        endTimeEpochMs: 2000,
        totalDistanceKm: 12,
        topSpeedKmh: 80,
        avgSpeedKmh: 40,
        breadcrumbTrail: trail(points),
        trailPoints: trailPoints,
      );

  group('Trip model', () {
    test('the stored copy has no trail but remembers its size', () {
      final t = trip('T1', points: 30);
      expect(t.trailPoints, 30);
      final stored = t.toStorageJson();
      expect(stored['breadcrumbTrail'], isEmpty);
      expect(stored['trailPoints'], 30);
      final back = TripHistoryModel.fromJson(jsonDecode(jsonEncode(stored)) as Map<String, dynamic>);
      expect(back.breadcrumbTrail, isEmpty);
      expect(back.trailPoints, 30);
      expect(back.trailOnServerOnly, isTrue);
    });

    test('older JSON without trailPoints and a summary without a trail both load', () {
      final old = TripHistoryModel.fromJson({'tripId': 'T2', 'breadcrumbTrail': [trail(1).first.toJson(), trail(2).last.toJson()]});
      expect(old.trailPoints, 2);
      expect(old.trailOnServerOnly, isFalse);
      final summary = TripHistoryModel.fromJson({'tripId': 'T3', 'trailPoints': 4000});
      expect(summary.breadcrumbTrail, isEmpty);
      expect(summary.trailPoints, 4000);
      final none = TripHistoryModel.fromJson({'tripId': 'T4'});
      expect(none.trailPoints, 0);
      expect(none.trailOnServerOnly, isFalse);
    });

    test('a trail in memory survives a summary sync only when it is the same route', () {
      final local = trip('T5', points: 30);
      final same = TripStorageService.mergeServerTrip(trip('T5', trailPoints: 30), local);
      expect(same.breadcrumbTrail.length, 30);
      final changed = TripStorageService.mergeServerTrip(trip('T5', trailPoints: 120), local);
      expect(changed.breadcrumbTrail, isEmpty);
      expect(changed.trailPoints, 120);
      expect(TripStorageService.mergeServerTrip(trip('T6', trailPoints: 9), null).trailPoints, 9);
    });

    // v3.62 QA: a group ride where only this rider showed up was "solo" in the ride log.
    test('group ride: 2+ riders, or a convoy with 2+ seats; seats survive JSON and a server summary', () {
      TripHistoryModel t({int riders = 1, int seats = 0}) =>
          TripHistoryModel(tripId: 'TRIP-1', tripName: 'R', startTimeEpochMs: 1, endTimeEpochMs: 2, totalDistanceKm: 1, topSpeedKmh: 0, avgSpeedKmh: 0, riderCount: riders, groupId: 'GRP-1', seats: seats);
      expect(t(riders: 3).isGroupRide, isTrue);
      expect(t(seats: 50).isGroupRide, isTrue);
      expect(t(seats: 1).isGroupRide, isFalse, reason: 'a Community solo ride has one seat');
      expect(t().isGroupRide, isFalse, reason: 'unknown seats: by rider count, as before');
      final back = TripHistoryModel.fromJson(t(seats: 6).toJson());
      expect(back.seats, 6);
      expect(t().toJson().containsKey('seats'), isFalse);
      final merged = TripStorageService.mergeServerTrip(t(), t(seats: 6));
      expect(merged.seats, 6);
      expect(merged.isGroupRide, isTrue);
      expect(TripStorageService.mergeServerTrip(t(seats: 2), t(seats: 6)).seats, 2, reason: 'a server value wins');
    });

    // v3.62: the gateway sends `group` (and `seats`) on trip records, also for rides saved before seats existed.
    test('group flag: read from the server, kept through JSON and merges', () {
      TripHistoryModel t({int seats = 0, bool group = false}) =>
          TripHistoryModel(tripId: 'TRIP-G', tripName: 'R', startTimeEpochMs: 1, endTimeEpochMs: 2, totalDistanceKm: 1, topSpeedKmh: 0, avgSpeedKmh: 0, groupId: 'GRP-G', seats: seats, group: group);
      final fromServer = TripHistoryModel.fromJson({'tripId': 'TRIP-G', 'riderCount': 1, 'group': true});
      expect(fromServer.group, isTrue);
      expect(fromServer.isGroupRide, isTrue, reason: 'a group ride one rider joined is not solo');
      expect(TripHistoryModel.fromJson({'tripId': 'TRIP-G', 'riderCount': 1, 'group': false, 'seats': 1}).isGroupRide, isFalse);
      expect(TripHistoryModel.fromJson({'tripId': 'TRIP-G', 'group': 'yes'}).group, isFalse);
      expect(TripHistoryModel.fromJson(t(group: true).toStorageJson()).group, isTrue);
      expect(t().toJson().containsKey('group'), isFalse);
      expect(t(group: true).withTrail(trail(3)).group, isTrue);
      expect(t(group: true).withSeats(4).group, isTrue);
      // Backfill: a local trip saved without seats takes the server's seats and flag.
      final backfilled = TripStorageService.mergeServerTrip(t(seats: 5, group: true), t());
      expect(backfilled.seats, 5);
      expect(backfilled.isGroupRide, isTrue);
      // An older gateway (no seats, no flag): the phone's values stay.
      final kept = TripStorageService.mergeServerTrip(t(), t(seats: 3, group: true));
      expect(kept.seats, 3);
      expect(kept.group, isTrue);
    });

    test('server refusals that will never succeed are not retried', () {
      expect(TripStorageService.isPermanentRefusal(409), isTrue);
      expect(TripStorageService.isPermanentRefusal(413), isTrue);
      expect(TripStorageService.isPermanentRefusal(401), isFalse);
      expect(TripStorageService.isPermanentRefusal(429), isFalse);
      expect(TripStorageService.isPermanentRefusal(503), isFalse);
      expect(TripStorageService.isPermanentRefusal(0), isFalse);
    });
  });

  group('TripStorageService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('sync asks for summaries, stores no trails, and loads one trail on demand (cached)', () async {
      final requests = <String>[];
      final client = MockClient((req) async {
        requests.add(req.url.toString());
        if (req.url.path.endsWith('/trips') && req.method == 'GET') {
          final summary = trip('S1', trailPoints: 30).toStorageJson();
          return http.Response(jsonEncode({'trips': [summary]}), 200);
        }
        if (req.url.path.endsWith('/trips/S1')) {
          return http.Response(jsonEncode({'trip': trip('S1', points: 30).toJson()}), 200);
        }
        return http.Response('{}', 200);
      });
      final api = ApiClient(httpClient: client, storage: const FlutterSecureStorage());
      await api.setToken('jwt');
      final svc = TripStorageService(api);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(requests.any((u) => u.contains('/trips?summary=1')), isTrue);
      expect(svc.trips.single.trailOnServerOnly, isTrue);
      final prefs = await SharedPreferences.getInstance();
      final stored = jsonDecode(prefs.getString(AppConstants.keyTripHistory)!) as List;
      expect((stored.single as Map)['breadcrumbTrail'], isEmpty);

      final revision = svc.revision;
      final full = await svc.loadFull('S1');
      expect(full.breadcrumbTrail.length, 30);
      final before = requests.length;
      final again = await svc.loadFull('S1');
      expect(again.breadcrumbTrail.length, 30);
      expect(requests.length, before, reason: 'the second open uses the in-memory copy');
      expect(svc.cachedFull('S1'), isNotNull);
      expect(svc.revision, revision, reason: 'loading a trail does not change the list');
    });

    // v3.62 QA: the server's copy has no seats; a group ride with one rider must stay "group" after a sync and an open.
    test('the phone keeps the seats through the summary sync and when the ride is opened', () async {
      final local = TripHistoryModel(tripId: 'S2', tripName: 'Ride S2', startTimeEpochMs: 1000, endTimeEpochMs: 2000, totalDistanceKm: 12, topSpeedKmh: 80, avgSpeedKmh: 40, groupId: 'GRP-S2', seats: 6);
      SharedPreferences.setMockInitialValues({AppConstants.keyTripHistory: jsonEncode([local.toStorageJson()])});
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/trips') && req.method == 'GET') {
          final summary = trip('S2', trailPoints: 30).toStorageJson();
          return http.Response(jsonEncode({'trips': [summary]}), 200);
        }
        if (req.url.path.endsWith('/trips/S2')) return http.Response(jsonEncode({'trip': trip('S2', points: 30).toJson()}), 200);
        return http.Response('{}', 200);
      });
      final api = ApiClient(httpClient: client, storage: const FlutterSecureStorage());
      await api.setToken('jwt');
      final svc = TripStorageService(api);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(svc.trips.single.seats, 6);
      expect(svc.trips.single.isGroupRide, isTrue);
      final full = await svc.loadFull('S2');
      expect(full.breadcrumbTrail.length, 30);
      expect(full.seats, 6);
    });

    // v3.62: an old group ride stored without seats on the phone is backfilled from the server record and saved.
    test('sync backfills seats / group on an old local trip and persists them', () async {
      final local = TripHistoryModel(tripId: 'S3', tripName: 'Ride S3', startTimeEpochMs: 1000, endTimeEpochMs: 2000, totalDistanceKm: 12, topSpeedKmh: 80, avgSpeedKmh: 40, groupId: 'GRP-S3');
      expect(local.isGroupRide, isFalse);
      SharedPreferences.setMockInitialValues({AppConstants.keyTripHistory: jsonEncode([local.toStorageJson()])});
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/trips') && req.method == 'GET') {
          final summary = {...trip('S3', trailPoints: 30).toStorageJson(), 'groupId': 'GRP-S3', 'seats': 5, 'group': true};
          return http.Response(jsonEncode({'trips': [summary]}), 200);
        }
        return http.Response('{}', 200);
      });
      final api = ApiClient(httpClient: client, storage: const FlutterSecureStorage());
      await api.setToken('jwt');
      final svc = TripStorageService(api);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(svc.trips.single.seats, 5);
      expect(svc.trips.single.group, isTrue);
      expect(svc.trips.single.isGroupRide, isTrue);
      final prefs = await SharedPreferences.getInstance();
      final stored = (jsonDecode(prefs.getString(AppConstants.keyTripHistory)!) as List).single as Map;
      expect(stored['seats'], 5);
      expect(stored['group'], isTrue);
    });

    test('offline, a trail that is not on the phone cannot be loaded', () async {
      final client = MockClient((req) async => throw Exception('no network'));
      final api = ApiClient(httpClient: client, storage: const FlutterSecureStorage());
      await api.setToken('jwt');
      final svc = TripStorageService(api);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await expectLater(svc.loadFull('S9'), throwsA(isA<ApiException>().having((e) => e.isOffline, 'offline', isTrue)));
    });
  });
}
