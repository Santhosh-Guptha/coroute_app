import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/theme_controller.dart';
import 'package:coroute_app/data/models/trip_history_model.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/presentation/report/trip_report_screen.dart';
import 'package:coroute_app/presentation/rider/trip_history_screen.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'helpers/new_screens_off.dart';

const int t0 = 1800000000000;
const int min = 60000;

Map<String, dynamic> tripJson() => {
      'tripId': 'T1',
      'tripName': 'Hyderabad to Srisailam',
      'startLocationName': 'Gachibowli',
      'destinationName': 'Srisailam',
      'groupId': 'GRP-1',
      'source': 'server',
      'startTimeEpochMs': t0,
      'endTimeEpochMs': t0 + 240 * min,
      'totalDistanceKm': 142.0,
      'topSpeedKmh': 96.0,
      'avgSpeedKmh': 45.0,
      'riderCount': 3,
      'stopCount': 2,
      'movingMs': 190 * min,
      'restMs': 50 * min,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  Widget harness({required ApiClient api, required TripStorageService trips, required Widget child, double textScale = 1.0}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlagsService>.value(value: _newScreensOffFlags()),
        ChangeNotifierProvider<ThemeController>.value(value: ThemeController()),
        ChangeNotifierProvider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
        ChangeNotifierProvider<TripStorageService>.value(value: trips),
      ],
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        builder: (context, c) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: c!,
        ),
        home: child,
      ),
    );
  }

  ApiClient apiReturning(Map<String, dynamic> body) =>
      ApiClient(httpClient: MockClient((req) async => http.Response(jsonEncode(body), 200)), storage: const FlutterSecureStorage());

  group('Trips tab', () {
    testWidgets('no trips: guides to start a ride, no back button when embedded', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = apiReturning({});
      final trips = TripStorageService(api);
      await tester.pumpWidget(harness(api: api, trips: trips, child: const TripHistoryScreen(embedded: true)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('No trips yet'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Start Ride'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(find.byTooltip('Sync with cloud'), findsNothing, reason: 'pull to refresh only');
    });

    testWidgets('one clean row per trip with totals on top, delete asks first (320 dp, text x1.3)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      SharedPreferences.setMockInitialValues({AppConstants.keyTripHistory: jsonEncode([tripJson()])});
      final api = apiReturning({});
      final trips = TripStorageService(api);
      await tester.pumpWidget(harness(api: api, trips: trips, textScale: 1.3, child: const TripHistoryScreen(embedded: true)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Hyderabad to Srisailam'), findsOneWidget);
      expect(find.text('142 km · 3 h 10 min riding'), findsOneWidget);
      expect(find.text('Ride'), findsOneWidget);
      expect(find.text('Riding time'), findsOneWidget);
      // No five-colour stat wrap any more.
      expect(find.text('Top speed'), findsNothing);

      await tester.tap(find.text('Hyderabad to Srisailam'));
      await tester.pumpAndSettle();
      expect(find.byType(TripReportScreen), findsOneWidget);
      await tester.binding.setSurfaceSize(null);
    });
  });

  group('Trip report', () {
    testWidgets('key stats show at once from the saved trip, no blocking spinner, two tabs', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 760));
      SharedPreferences.setMockInitialValues({});
      final api = apiReturning({'report': null, 'events': [], 'members': []});
      final trips = TripStorageService(api);
      await tester.pumpWidget(harness(api: api, trips: trips, child: TripReportScreen(trip: TripHistoryModel.fromJson(tripJson()))));

      // Before the report arrives. v3.65: the summary is the ride journey (design "CoRoute Ride Journey").
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('journey_summary')), findsOneWidget);
      expect(find.text('Gachibowli to Srisailam'), findsOneWidget);
      expect(find.text('142'), findsOneWidget);
      expect(find.text('km ridden'), findsOneWidget);
      expect(find.text('4:00'), findsOneWidget);
      expect(find.text('hours on the road'), findsOneWidget);
      expect(find.text('45'), findsOneWidget);
      expect(find.text('km/h average'), findsOneWidget);
      // Riding vs stopped.
      expect(find.textContaining('3 h 10 min', findRichText: true), findsWidgets);
      expect(find.textContaining('50 min', findRichText: true), findsWidgets);
      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Route'), findsOneWidget);
      expect(find.text('Timeline'), findsNothing);
      // The existing details wait behind "More details" at the end.
      expect(find.text('Top speed'), findsNothing);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      final list = find.descendant(of: find.byKey(const Key('journey_summary')), matching: find.byType(Scrollable)).first;
      // Real data only: top speed 96 km/h is a highlight; the 100 km club is earned, 200 km is the next goal.
      await tester.scrollUntilVisible(find.text('Top speed 96 km/h'), 200, scrollable: list);
      expect(find.text('Top speed 96 km/h'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('100 km club'), 200, scrollable: list);
      expect(find.text('200 km club'), findsOneWidget);
      expect(find.text('Crew of 3'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('journey_relive')), 200, scrollable: list);
      expect(find.text('Relive the ride'), findsOneWidget);
      await tester.drag(list, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('More details'), findsOneWidget);
      await tester.tap(find.text('More details'));
      await tester.pumpAndSettle();
      expect(find.text('Top speed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.setSurfaceSize(null);
    });
  });
}

// v3.62: the new-screen switches are ON by default since 3 Dec 2026 (owner); this test checks the switch-off screens.
FeatureFlagsService _newScreensOffFlags() =>
    FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff}, 'updatedAt': 1}, persist: false);
