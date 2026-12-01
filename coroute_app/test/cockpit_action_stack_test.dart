import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/route_essential.dart';
import 'package:coroute_app/data/models/stop_point_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/route_essentials_service.dart';
import 'package:coroute_app/domain/places/fuel_match.dart';
import 'package:coroute_app/presentation/rider/widgets/cockpit_action_stack.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final me = RiderModel(
    userId: 'user_me',
    name: 'Me',
    lat: 12.9716,
    lng: 77.5946,
    lastSeenEpochMs: 1000,
  );

  group('CockpitActionStack Tests', () {
    testWidgets('High fuel range (600km) suppresses proactive NEXT FUEL in 150m card', (tester) async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final api = ApiClient(httpClient: client);
      final essentialsService = RouteEssentialsService(api);

      // Inject a fuel station 150m ahead
      essentialsService.snapshot = EssentialsSnapshot(
        category: 'FUEL',
        routeKey: 'route_blr',
        attribution: 'OSM',
        fromM: 0,
        toM: 50000,
        fetchedAt: 1000,
        complete: true,
        stale: false,
        places: [
          RouteEssential(
            placeId: 'st_1',
            visitId: 'v_1',
            name: 'Shell Petrol Pump',
            category: 'FUEL',
            source: 'OSM',
            lat: 12.9720,
            lng: 77.5950,
            routePositionM: 150,
            entryM: 140,
            exitM: 160,
            accessDistanceM: 10,
            detourDistanceM: 20,
            detourDurationS: 30,
          ),
        ],
      );

      final convoy = ConvoyModel(
        groupId: 'grp_1',
        name: 'Bangalore Riders',
        joinCode: 'BLR01',
        createdByUserId: 'user_me',
        createdByUserName: 'Me',
        createdAtEpochMs: 1000,
        riders: {'user_me': me},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CockpitActionStack(
              convoy: convoy,
              me: me,
              essentialsService: essentialsService,
              estimatedUsableKm: 600.0, // Plenty of fuel!
              isLead: true,
            ),
          ),
        ),
      );

      await tester.pump();

      // Ensure the unsolicited "NEXT FUEL in 150 m" pill is NOT displayed
      expect(find.textContaining('NEXT FUEL'), findsNothing);
      expect(find.textContaining('LOW FUEL'), findsNothing);

      // Verify the dedicated right-side fuel button shows 600 km
      expect(find.textContaining('600 km'), findsOneWidget);
    });

    testWidgets('Low fuel (<= 60km) displays single unified red LOW FUEL pill with nearest station info', (tester) async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final api = ApiClient(httpClient: client);
      final essentialsService = RouteEssentialsService(api);

      essentialsService.snapshot = EssentialsSnapshot(
        category: 'FUEL',
        routeKey: 'route_blr',
        attribution: 'OSM',
        fromM: 0,
        toM: 50000,
        fetchedAt: 1000,
        complete: true,
        stale: false,
        places: [
          RouteEssential(
            placeId: 'st_1',
            visitId: 'v_1',
            name: 'IndianOil',
            category: 'FUEL',
            source: 'OSM',
            lat: 12.9750,
            lng: 77.5980,
            routePositionM: 1200,
            entryM: 1100,
            exitM: 1300,
            accessDistanceM: 10,
            detourDistanceM: 20,
            detourDurationS: 30,
          ),
        ],
      );

      final convoy = ConvoyModel(
        groupId: 'grp_1',
        name: 'Bangalore Riders',
        joinCode: 'BLR01',
        createdByUserId: 'user_me',
        createdByUserName: 'Me',
        createdAtEpochMs: 1000,
        riders: {'user_me': me},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CockpitActionStack(
              convoy: convoy,
              me: me,
              essentialsService: essentialsService,
              estimatedUsableKm: 42.0, // Low fuel!
              isLead: true,
            ),
          ),
        ),
      );

      await tester.pump();

      // Verify single unified red popup displays LOW FUEL with range and nearest bunk
      expect(find.textContaining('LOW FUEL · 42 km'), findsOneWidget);
      expect(find.textContaining('IndianOil'), findsOneWidget);
    });

    testWidgets('Multiple stop suggestions constrain to 1 primary action capsule with swipe/tap to view next', (tester) async {
      final rahul = RiderModel(
        userId: 'user_rahul',
        name: 'Rahul Sharma',
        lat: 12.9720,
        lng: 77.5950,
        lastSeenEpochMs: 1000,
      );
      final convoy = ConvoyModel(
        groupId: 'grp_1',
        name: 'Bangalore Riders',
        joinCode: 'BLR01',
        createdByUserId: 'user_me',
        createdByUserName: 'Me',
        createdAtEpochMs: 1000,
        riders: {'user_me': me, 'user_rahul': rahul},
        stopPoints: [
          StopPointModel(
            stopId: 'stop_food',
            name: 'Royal Dhaba',
            category: 'FOOD',
            status: 'SUGGESTED',
            lat: 13.0000,
            lng: 77.6000,
            suggestedBy: 'user_rahul',
            suggestedByName: 'Rahul Sharma',
          ),
          StopPointModel(
            stopId: 'stop_coffee',
            name: 'Highway Chai',
            category: 'COFFEE',
            status: 'SUGGESTED',
            lat: 13.0100,
            lng: 77.6100,
            suggestedBy: 'user_kiran',
            suggestedByName: 'Kiran V',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CockpitActionStack(
              convoy: convoy,
              me: me,
              estimatedUsableKm: 550.0,
              isLead: true,
            ),
          ),
        ),
      );

      await tester.pump();

      // Verify only 1 primary action capsule is displayed initially (Rahul)
      expect(find.textContaining('Rahul: Royal Dhaba'), findsOneWidget);
      expect(find.textContaining('FOOD stop suggested'), findsOneWidget);
      expect(find.textContaining('1/2'), findsOneWidget);
      expect(find.textContaining('Kiran: Highway Chai'), findsNothing);

      // Tap Next to view next action capsule
      await tester.tap(find.textContaining('Next'));
      await tester.pumpAndSettle();

      // Verify the second stop suggestion (Kiran) is now displayed
      expect(find.textContaining('Kiran: Highway Chai'), findsOneWidget);
      expect(find.textContaining('COFFEE stop suggested'), findsOneWidget);
      expect(find.textContaining('2/2'), findsOneWidget);
      expect(find.textContaining('Rahul: Royal Dhaba'), findsNothing);

      // Verify swipe also cycles back to first capsule
      await tester.drag(find.textContaining('Kiran: Highway Chai'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rahul: Royal Dhaba'), findsOneWidget);

      // Verify side fuel button is also present at bottom
      expect(find.textContaining('550 km'), findsOneWidget);
    });

    testWidgets('Tapping fuel pill asks confirmation before calling onAddStationStop or onAddGroupFuelStop', (tester) async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final api = ApiClient(httpClient: client);
      final essentialsService = RouteEssentialsService(api);
      essentialsService.snapshot = EssentialsSnapshot(
        category: 'FUEL',
        routeKey: 'route_blr',
        attribution: 'OSM',
        fromM: 0,
        toM: 50000,
        fetchedAt: 1000,
        complete: true,
        stale: false,
        places: const [
          RouteEssential(
            placeId: 'st_1',
            visitId: 'v_1',
            name: 'IndianOil',
            category: 'FUEL',
            source: 'OSM',
            lat: 12.9750,
            lng: 77.5980,
            routePositionM: 1200,
            entryM: 1100,
            exitM: 1300,
            accessDistanceM: 10,
            detourDistanceM: 20,
            detourDurationS: 30,
          ),
        ],
      );

      final teammate = RiderModel(
        userId: 'user_reserve',
        name: 'Aman',
        lat: 12.9718,
        lng: 77.5948,
        fuelUsableKm: 0.0,
        lastSeenEpochMs: 1000,
      );
      final convoy = ConvoyModel(
        groupId: 'grp_1',
        name: 'Bangalore Riders',
        joinCode: 'BLR01',
        createdByUserId: 'user_me',
        createdByUserName: 'Me',
        createdAtEpochMs: 1000,
        riders: {'user_me': me, 'user_reserve': teammate},
      );

      RouteEssential? personalRouted;
      RouteEssential? groupRouted;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CockpitActionStack(
              convoy: convoy,
              me: me,
              essentialsService: essentialsService,
              estimatedUsableKm: 40.0,
              isLead: true,
              onAddStationStop: (s) => personalRouted = s,
              onAddGroupFuelStop: (s) async {
                groupRouted = s;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // Reserve teammate (0 km) triggers teammate fuel capsule
      expect(find.textContaining('Aman DIVERTING FOR FUEL'), findsOneWidget);

      // 1-tap on the side fuel pill must NOT auto-route immediately; it opens selection sheet
      await tester.tap(find.textContaining('LOW FUEL · 40 km'));
      await tester.pumpAndSettle();
      expect(personalRouted, isNull);
      expect(groupRouted, isNull);
      expect(find.text('Route me'), findsOneWidget);

      // Tapping Route me opens confirmation dialog before routing
      await tester.tap(find.text('Route me'));
      await tester.pumpAndSettle();
      expect(find.text('Route to IndianOil?'), findsOneWidget);
      expect(personalRouted, isNull);

      // Cancelling leaves route untouched
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(personalRouted, isNull);

      // Confirming "Route just me" executes personal route callback
      await tester.tap(find.text('Route me'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Route just me'));
      await tester.pumpAndSettle();
      expect(personalRouted?.placeId, 'st_1');
    });

    testWidgets('EV bike mode displays Battery warning instead of Petrol fuel labels', (tester) async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final api = ApiClient(httpClient: client);
      final essentialsService = RouteEssentialsService(api);
      essentialsService.snapshot = EssentialsSnapshot(
        category: 'EV',
        routeKey: 'route_ev',
        attribution: 'OSM',
        fromM: 0,
        toM: 50000,
        fetchedAt: 1000,
        complete: true,
        stale: false,
        places: const [
          RouteEssential(
            placeId: 'ev_1',
            visitId: 'v_ev1',
            name: 'Zeon Fast Charger',
            category: 'EV',
            source: 'OSM',
            lat: 12.9750,
            lng: 77.5980,
            routePositionM: 1200,
            entryM: 1100,
            exitM: 1300,
            accessDistanceM: 10,
            detourDistanceM: 20,
            detourDurationS: 30,
          ),
        ],
      );

      final convoy = ConvoyModel(
        groupId: 'grp_ev',
        name: 'EV Ride',
        joinCode: 'EV01',
        createdByUserId: 'user_me',
        createdByUserName: 'Me',
        createdAtEpochMs: 1000,
        riders: {'user_me': me},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CockpitActionStack(
              convoy: convoy,
              me: me,
              essentialsService: essentialsService,
              estimatedUsableKm: 25.0,
              isLead: true,
              fuelType: BikeFuelType.ev,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('LOW BATTERY · 25 km'), findsOneWidget);
      expect(find.textContaining('Zeon Fast Charger'), findsOneWidget);
    });
  });
}
