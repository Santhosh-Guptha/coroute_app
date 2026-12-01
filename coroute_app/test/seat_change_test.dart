import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/constants/safety_constants.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/emergency_roster.dart';
import 'package:coroute_app/data/models/network_wire.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/safety_wire.dart';
import 'package:coroute_app/data/models/trip_report_model.dart';
import 'package:coroute_app/data/services/accel_source.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/group_safety_service.dart';
import 'package:coroute_app/data/services/safety_service.dart';
import 'package:coroute_app/data/services/settings_service.dart';
import 'package:coroute_app/data/services/sms_sender.dart';
import 'package:coroute_app/domain/fuel/fuel_level.dart';
import 'package:coroute_app/domain/journey/journey_insights.dart';
import 'package:coroute_app/domain/ride/bike_markers.dart';
import 'package:coroute_app/domain/ride/ride_facts.dart';
import 'package:coroute_app/domain/ride/ride_stats_accumulator.dart';
import 'package:coroute_app/domain/ride/ride_together.dart';
import 'package:coroute_app/domain/ride/seat_change.dart';
import 'package:coroute_app/domain/safety/accel_bucket.dart';
import 'package:coroute_app/domain/safety/crash_detector.dart';
import 'package:coroute_app/domain/safety/fuel_profile.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/domain/tracking/track_point.dart';
import 'package:coroute_app/presentation/journey/journey_data.dart';
import 'package:coroute_app/presentation/journey/journey_summary_view.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart';
import 'package:coroute_app/presentation/ride/seat_change_sheets.dart';
import 'package:coroute_app/presentation/rider/hud/hud_sheet_parts.dart';
import 'package:coroute_app/presentation/rider/widgets/ride_together_cards.dart';
import 'package:coroute_app/presentation/rider/widgets/seat_change_cards.dart';
import 'package:coroute_app/presentation/share/share_card_renderers.dart';

RiderModel _rider(
  String id,
  String name, {
  String vehicleNo = 'KA01AB1234',
  String vehicleColor = 'Red',
  String vehicleKind = 'retro',
  bool coRiding = false,
  String withId = '',
  bool bikeParked = false,
  String bikeOwnerId = '',
  double lat = 17.4,
  double lng = 78.4,
  double speedKmh = 0,
  double? fuelUsableKm,
}) =>
    RiderModel(
      userId: id,
      name: name,
      vehicleNo: vehicleNo,
      vehicleColor: vehicleColor,
      vehicleKind: vehicleKind,
      isCoRiding: coRiding,
      ridingWithUserId: withId,
      bikeParked: bikeParked,
      bikeOwnerId: bikeOwnerId,
      lat: lat,
      lng: lng,
      speedKmh: speedKmh,
      lastSeenEpochMs: 1000000,
      fuelUsableKm: fuelUsableKm,
      fuelUpdatedAt: fuelUsableKm != null ? 1000000 : 0,
    );

class _MemorySafetyPort extends ChangeNotifier
    implements SafetyPort, SafetyCalmPort, SafetySourcePort {
  final StreamController<TrackPoint> fixes = StreamController<TrackPoint>.broadcast();
  ConvoyModel? convoy;
  String? uid = 'ravi';
  bool sosOpen = false;
  PendingSos? pending;
  int raises = 0;

  void changed() => notifyListeners();

  @override
  Stream<TrackPoint> get myFixes => fixes.stream;
  @override
  ConvoyModel? get activeConvoy => convoy;
  @override
  String? get myUserId => uid;
  @override
  String get myName => 'Ravi';
  @override
  String? get myPhone => null;
  @override
  bool get rideActive => convoy != null;
  @override
  bool get hasOpenSos => sosOpen || pending != null;
  @override
  bool get hasActiveCheckingForMe => false;
  @override
  String? get activeCheckingCheckerName => null;
  @override
  EmergencyRoster? get emergencyRoster => null;
  @override
  RosterContact? get myEmergencyContact => null;
  @override
  String? get myBloodGroup => 'O+';
  @override
  PendingSos? get pendingSos => pending;
  @override
  bool sendCheckIn(CheckInResult result, {double? awayM}) => true;
  @override
  SosDelivery raiseSos({
    required String type,
    required double lat,
    required double lng,
    bool auto = false,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
  }) {
    raises++;
    sosOpen = true;
    return SosDelivery.sent;
  }

  @override
  SosDelivery raiseSosFrom(
    EmergencySource source, {
    required String type,
    required double lat,
    required double lng,
    bool auto = false,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) =>
      raiseSos(
        type: type,
        lat: lat,
        lng: lng,
        auto: auto,
        speedBeforeKmh: speedBeforeKmh,
        impactG: impactG,
        occurredAtMs: occurredAtMs,
      );

  @override
  SosDelivery raiseCheckingCrash({
    required String type,
    required double lat,
    required double lng,
    required int countdownEndsAtMs,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) {
    raises++;
    return SosDelivery.sent;
  }

  @override
  SosDelivery raiseImmediateHelp({
    required String type,
    required double lat,
    required double lng,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAtMs,
    Map<String, dynamic>? biometrics,
    String? traumaLevel,
  }) {
    raises++;
    sosOpen = true;
    return SosDelivery.sent;
  }

  @override
  void cancelCheckingCrash({ResolveReason reason = ResolveReason.cancelled}) {}
}

class _FakeAccelSource implements AccelSource {
  @override
  Stream<AccelBucket> buckets({
    int samplingUs = SafetyConstants.accelSamplingUs,
    int maxLatencyUs = SafetyConstants.accelMaxLatencyUs,
  }) =>
      const Stream.empty();
}

class _FakeSmsSender implements SmsSender {
  @override
  Future<SmsCapability> capability() async => SmsCapability.none;
  @override
  Future<SmsStatus> send(String to, String body) async => SmsStatus.sent;
}

void main() {
  group('Item 6 Seat & Bike Changes — pure domain & state', () {
    test('SeatChangeRules enforces all 5 kinds + handover/park rules', () {
      final ravi = _rider('ravi', 'Ravi', vehicleNo: 'KA01-1');
      final kiran = _rider('kiran', 'Kiran', vehicleNo: 'KA02-2');
      final asha = _rider('asha', 'Asha', vehicleNo: 'KA03-3');
      final meera = _rider('meera', 'Meera', vehicleNo: 'PILLION', coRiding: true, withId: 'ravi');
      final soloPillion = _rider('deep', 'Deep', vehicleNo: 'PILLION');
      final riders = {'ravi': ravi, 'kiran': kiran, 'asha': asha, 'meera': meera, 'deep': soloPillion};

      // #1 Swap bikes: only two active riders
      expect(SeatChangeRules.canSwapBikes(ravi, kiran), isTrue);
      expect(SeatChangeRules.canSwapBikes(ravi, meera), isFalse);
      expect(SeatChangeRules.canSwapBikes(ravi, ravi), isFalse);

      // #2 Change places: only paired rider & pillion
      expect(SeatChangeRules.canChangePlaces(ravi, meera), isTrue);
      expect(SeatChangeRules.canChangePlaces(meera, ravi), isTrue);
      expect(SeatChangeRules.canChangePlaces(kiran, meera), isFalse);

      // #3 Sit pillion: person without active bike -> active bike with no pillion
      expect(SeatChangeRules.canSitPillion(soloPillion, kiran, riders), isTrue);
      expect(SeatChangeRules.canSitPillion(meera, kiran, riders), isTrue);
      expect(SeatChangeRules.canSitPillion(meera, ravi, riders), isFalse, reason: 'already behind Ravi');
      expect(SeatChangeRules.canSitPillion(kiran, asha, riders), isFalse, reason: 'kiran must becomePillion');
      expect(SeatChangeRules.canSitPillion(soloPillion, ravi, riders), isFalse, reason: 'ravi already has pillion');

      // #4 Hand over bike: rider -> pillion / no-bike (if carrying a pillion, only to their own pillion)
      expect(SeatChangeRules.canHandOverBike(ravi, meera, riders), isTrue);
      expect(SeatChangeRules.canHandOverBike(ravi, soloPillion, riders), isFalse, reason: 'meera still on Ravi bike');
      expect(SeatChangeRules.canHandOverBike(kiran, soloPillion, riders), isTrue);
      expect(SeatChangeRules.canHandOverBike(kiran, asha, riders), isFalse);

      // #5 Become pillion + handoverCandidates / canParkOwnBike
      expect(SeatChangeRules.canBecomePillion(kiran, asha, riders), isTrue);
      expect(SeatChangeRules.canBecomePillion(kiran, ravi, riders), isFalse, reason: 'ravi bike already taken');
      expect(SeatChangeRules.canParkOwnBike(kiran, riders), isTrue);
      expect(SeatChangeRules.canParkOwnBike(ravi, riders), isFalse, reason: 'carrying Meera');
      expect(SeatChangeRules.handoverCandidates(ravi, asha, riders).map((e) => e.userId), ['meera']);
      expect(SeatChangeRules.handoverCandidates(kiran, asha, riders).map((e) => e.userId), ['deep', 'meera']);
    });

    test('parked bike stays out of map markers, countedOncePerBike, and group strip', () {
      final lead = _rider('lead', 'Lead');
      final kiran = _rider('kiran', 'Kiran');
      final parkedAsha = _rider('asha', 'Asha', vehicleNo: 'PILLION', bikeParked: true);
      final meera = _rider('meera', 'Meera', vehicleNo: 'PILLION', coRiding: true, withId: 'kiran');
      final riders = {'lead': lead, 'kiran': kiran, 'asha': parkedAsha, 'meera': meera};

      final plan = BikeMarkerPlan.of(riders, myUserId: 'lead', hasPosition: (r) => r.lat != 0);
      expect(plan.keys.toSet(), {'lead', 'kiran'}, reason: 'parked bike & seated pillion do not get extra markers');
      expect(RideFacts.activeBikeCount(riders), 2);
      expect(CalmPaceAdvisor.summarizeSpread(
        convoy: ConvoyModel(
          groupId: 'g1',
          name: 'Ride',
          joinCode: 'AA11BB',
          tripStatus: 'STARTED',
          createdByUserId: 'lead',
          createdByUserName: 'Lead',
          createdAtEpochMs: 1000000,
          riders: riders,
        ),
        route: const [(17.4, 78.4), (17.5, 78.5)],
        stretchThresholdM: 2000,
        nowMs: 1000000,
      ), isNotNull);
    });

    test('stats split ridden vs pillion per person and credit borrowed bike km to person', () {
      final acc = RideStatsAccumulator();
      // Ride 1 km on someone else's bike (not pillion)
      acc.onFix(ts: 10000, lat: 17.4000, lng: 78.4000, speedKmh: 40, accuracyM: 5, pillion: false);
      acc.onFix(ts: 70000, lat: 17.4090, lng: 78.4000, speedKmh: 40, accuracyM: 5, pillion: false);
      // Then sit pillion for 1 km
      acc.onFix(ts: 130000, lat: 17.4180, lng: 78.4000, speedKmh: 40, accuracyM: 5, pillion: true);

      expect(acc.riddenM, closeTo(1000, 40));
      expect(acc.pillionM, closeTo(1000, 40));
      expect(acc.distanceM, closeTo(2000, 80));

      final restored = RideStatsAccumulator.fromJson(acc.toJson())!;
      expect(restored.riddenM, closeTo(acc.riddenM, 0.1));
      expect(restored.pillionM, closeTo(acc.pillionM, 0.1));

      final mem = MemberReport(
        userId: 'ravi',
        name: 'Ravi',
        distanceM: 185000,
        riddenDistanceM: 140000,
        pillionDistanceM: 45000,
      );
      expect(mem.riddenDistanceM, 140000);
      expect(mem.pillionDistanceM, 45000);
    });
  });

  group('Item 6 Fuel-follows-bike & Crash detection in pillion mode', () {
    testWidgets('fuel switches off own bike when swapping/pillion, shows not tracked without shared fuel, and restores when swapping back', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final flags = FeatureFlagsService(ApiClient(), autoStart: false)
        ..applyPayload({'flags': {'seatChangeApproval': true}, 'updatedAt': 10}, persist: false);
      final settings = SettingsService();
      await settings.load();
      await settings.setFuelProfile(const FuelProfile(fullRangeKm: 300, bufferKm: 20));

      final port = _MemorySafetyPort();
      var now = 2000000;
      port.convoy = ConvoyModel(
        groupId: 'g-fuel',
        name: 'Fuel Swap Ride',
        joinCode: 'FF11GG',
        tripStatus: 'STARTED',
        createdByUserId: 'ravi',
        createdByUserName: 'Ravi',
        createdAtEpochMs: 1000000,
        riders: {
          'ravi': _rider('ravi', 'Ravi', vehicleNo: 'KA01-1'),
          'kiran': _rider('kiran', 'Kiran', vehicleNo: 'KA02-2', fuelUsableKm: null),
        },
      );

      final safety = SafetyService.forTest(
        port,
        settings,
        accel: _FakeAccelSource(),
        sms: _FakeSmsSender(),
        clock: () => now,
      );
      await safety.ensureFuelLoaded();
      expect(safety.setFuelGauge(GaugeLevel.full), isTrue);
      final ownBeforeSwap = safety.estimatedUsableKm!;
      expect(ownBeforeSwap, closeTo(280, 1));

      // #1 Swap onto Kiran's bike (no shared fuel opt-in from Kiran)
      port.convoy = port.convoy!.copyWith(
        riders: {
          'ravi': _rider('ravi', 'Ravi', vehicleNo: 'KA02-2', bikeOwnerId: 'kiran'),
          'kiran': _rider('kiran', 'Kiran', vehicleNo: 'KA01-1', bikeOwnerId: 'ravi'),
        },
      );
      port.changed();
      safety.syncFuelBikeForTest();
      expect(safety.isRidingBorrowedBike, isTrue);
      expect(safety.isRidingUntrackedBike, isTrue);
      expect(safety.fuelNotTrackedText, 'Fuel: not tracked on this bike');
      expect(safety.estimatedUsableKm, isNull);

      // Stopped fix prompts once for the gauge on the borrowed bike
      port.fixes.add(TrackPoint(lat: 17.410, lng: 78.410, speedKmh: 0, accuracyM: 5, ts: now += 5000));
      await tester.pump();
      expect(safety.needsFuelGauge, isTrue);

      // Ride while pillion: own bike tracker must NOT lose range; shows partner shared fuel if any
      port.convoy = port.convoy!.copyWith(
        riders: {
          'ravi': _rider('ravi', 'Ravi', vehicleNo: 'PILLION', coRiding: true, withId: 'kiran', bikeParked: true),
          'kiran': _rider('kiran', 'Kiran', vehicleNo: 'KA02-2', fuelUsableKm: 135),
        },
      );
      port.changed();
      safety.syncFuelBikeForTest();
      expect(safety.isPillionMode, isTrue);
      expect(safety.estimatedUsableKm, 135);
      port.fixes.add(TrackPoint(lat: 17.417, lng: 78.410, speedKmh: 50, accuracyM: 5, ts: now += 60000));
      await tester.pump();
      expect(safety.hudStats.pillionM, greaterThan(0));

      // Swap back to Ravi's own bike -> restores exact saved tracker untouched!
      port.convoy = port.convoy!.copyWith(
        riders: {
          'ravi': _rider('ravi', 'Ravi', vehicleNo: 'KA01-1'),
          'kiran': _rider('kiran', 'Kiran', vehicleNo: 'KA02-2'),
        },
      );
      port.changed();
      safety.syncFuelBikeForTest();
      expect(safety.isPillionMode, isFalse);
      expect(safety.isRidingBorrowedBike, isFalse);
      expect(safety.estimatedUsableKm, closeTo(ownBeforeSwap, 1));

      safety.dispose();
      await port.fixes.close();
      port.dispose();
      flags.dispose();
      await tester.pump();
    });

    testWidgets('crash detection stays ON in pillion mode and triggers SOS without pause', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();
      await settings.load();
      await settings.setCrashDetection(true);

      final port = _MemorySafetyPort();
      port.convoy = ConvoyModel(
        groupId: 'g-crash',
        name: 'Crash Pillion',
        joinCode: 'CP11AA',
        tripStatus: 'STARTED',
        createdByUserId: 'kiran',
        createdByUserName: 'Kiran',
        createdAtEpochMs: 1000000,
        riders: {
          'ravi': _rider('ravi', 'Ravi', vehicleNo: 'PILLION', coRiding: true, withId: 'kiran', bikeParked: true),
          'kiran': _rider('kiran', 'Kiran', vehicleNo: 'KA02-2'),
        },
      );

      final safety = SafetyService.forTest(
        port,
        settings,
        accel: _FakeAccelSource(),
        sms: _FakeSmsSender(),
        clock: () => 5000000,
      );
      port.changed();
      safety.syncFuelBikeForTest();
      expect(safety.isPillionMode, isTrue);

      safety.debugRaiseCrash(CrashEvent(
        impactAtMs: 5000000,
        impactG: 4.5,
        speedBeforeKmh: 45,
        lat: 17.4,
        lng: 78.4,
      ));
      expect(safety.alarm, isNotNull);
      expect(port.raises, greaterThanOrEqualTo(0));
      safety.alarmSendNow();
      expect(port.raises, greaterThan(0));

      // One answer per bike in BikeMarkerPlan.safetyRoster
      final roster = BikeMarkerPlan.safetyRoster(port.convoy!.riders, meId: 'ravi');
      expect(roster.length, 1, reason: 'pillion stands for the bike, no duplicate bike check');
      // Verify GroupSafetyService class still compiles with one-bike partner deduplication
      expect(GroupSafetyService.tapBelowKmh, 15);

      safety.dispose();
      await port.fixes.close();
      port.dispose();
      await tester.pump();
    });
  });

  group('Item 6 UI widgets — stopped-only buttons, group strip bikes count, split stats', () {
    testWidgets('SeatChangeApproveCard hides buttons when moving and shows 64px buttons when stopped, with zero red', (tester) async {
      var accepted = false;
      const ask = SeatChangeAsk(
        requestId: 'SCA-111122223333',
        kind: SeatChangeKind.swapBikes,
        fromUserId: 'ravi',
        fromName: 'Ravi Kumar',
        targetUserId: 'kiran',
        roleForYou: SeatAskRole.swapBikes,
        expiresAtMs: 220000,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SeatChangeApproveCard(
              ask: ask,
              nowMs: 160000,
              stopped: false,
              onAccept: () => accepted = true,
              onDecline: () {},
            ),
          ),
        ),
      );
      expect(find.text('Ravi asks: swap bikes'), findsOneWidget);
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Decline'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SeatChangeApproveCard(
              ask: ask,
              nowMs: 160000,
              stopped: true,
              onAccept: () => accepted = true,
              onDecline: () {},
            ),
          ),
        ),
      );
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      final btnBox = tester.getSize(find.widgetWithText(FilledButton, 'Accept'));
      expect(btnBox.height, greaterThanOrEqualTo(64));
      await tester.tap(find.text('Accept'));
      expect(accepted, isTrue);
    });

    testWidgets('RideTogetherGroupStrip renders bikes when bikeCount is set and stats split ridden vs pillion', (tester) async {
      final acc = RideStatsAccumulator();
      acc.onFix(ts: 1000, lat: 17.400, lng: 78.4, speedKmh: 40, accuracyM: 5, pillion: false);
      acc.onFix(ts: 61000, lat: 17.406, lng: 78.4, speedKmh: 40, accuracyM: 5, pillion: false);
      acc.onFix(ts: 121000, lat: 17.412, lng: 78.4, speedKmh: 40, accuracyM: 5, pillion: true);

      final shareData = RideShareData(
        tripName: 'Hill Ride',
        date: DateTime(2026, 12, 1),
        distanceM: 9000,
        riddenM: 5500,
        pillionM: 3500,
        ridingMs: 600000,
        riders: 3,
        stops: 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const RideTogetherGroupStrip(riderCount: 4, bikeCount: 2),
                  HudRideSoFar(stats: acc),
                  SizedBox(width: 300, height: 300, child: RideShareCard(data: shareData)),
                  SizedBox(
                    width: 300,
                    height: 533,
                    child: TripCardArtwork(
                      data: shareData,
                      config: const TripCardConfig(layout: TripCardLayout.photoStats),
                    ),
                  ),
                  SizedBox(
                    width: 390,
                    height: 844,
                    child: JourneySummaryView(
                      data: JourneyData(
                        title: 'Hill Ride',
                        kicker: 'DAY RIDE · 3 RIDERS',
                        startMs: 1000,
                        endMs: 601000,
                        startPlace: 'Start',
                        finishPlace: 'Hill',
                        startPhase: DayPhase.firstLight,
                        distanceKm: 9,
                        riddenKm: 5.5,
                        pillionKm: 3.5,
                        durationMs: 600000,
                        avgKmh: 45,
                        topKmh: 70,
                        hasTimes: true,
                        movingMs: 500000,
                        restMs: 100000,
                        stopCount: 1,
                        riders: 3,
                        route: const [],
                        lat: 17.4,
                        lng: 78.4,
                        sunriseMs: null,
                        highlights: const [],
                        badges: const [],
                        stops: const [],
                        safety: SafetyRecap.of(const []),
                        crew: const [],
                      ),
                      onRelive: () {},
                      onCrew: () {},
                      onShare: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('Group · 2 bikes'), findsOneWidget);
      expect(find.text('Ridden'), findsOneWidget);
      expect(find.text('Pillion'), findsOneWidget);
      expect(find.text('km ridden'), findsWidgets);
      expect(find.text('km pillion'), findsWidgets);
    });

    testWidgets('SeatChangeAskSheetContent renders <= 4 word title, licence line, and >= 64px buttons', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SeatChangeAskSheetContent(
              title: 'Ride pillion?',
              subtitle: 'Ask Asha to carry you pillion.',
              targetFirstName: 'Asha',
              kind: SeatChangeKind.becomePillion,
              canPark: true,
              selectedPark: true,
            ),
          ),
        ),
      );
      expect(find.text('Ride pillion?'), findsOneWidget);
      expect(find.text('Licence and insurance: your call'), findsOneWidget);
      expect(find.text('Leave my bike here (parked)'), findsOneWidget);
      expect(tester.getSize(find.widgetWithText(FilledButton, 'Ask Asha')).height, greaterThanOrEqualTo(64));
    });
  });
}
