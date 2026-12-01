import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/convoy_model.dart';
import 'package:coroute_app/data/models/rider_model.dart';
import 'package:coroute_app/data/models/route_essential.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/convoy_service.dart';
import 'package:coroute_app/data/services/geo_service.dart';
import 'package:coroute_app/data/services/realtime_service.dart';
import 'package:coroute_app/data/services/ride_together_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/fuel/group_fuel_consensus.dart';
import 'package:coroute_app/domain/intel/falling_behind.dart';
import 'package:coroute_app/domain/mesh/mesh_frame.dart';
import 'package:coroute_app/domain/mesh/mesh_messages.dart';
import 'package:coroute_app/domain/places/place_poi.dart';
import 'package:coroute_app/domain/places/poi_category.dart';
import 'package:coroute_app/domain/ride/arrival_board.dart';
import 'package:coroute_app/domain/ride/group_safety_rider.dart';
import 'package:coroute_app/domain/ride/ride_together.dart';
import 'package:coroute_app/domain/tracking/geo_math.dart';
import 'package:coroute_app/presentation/rider/widgets/ride_together_cards.dart';

class _RecordingRealtimeService extends RealtimeService {
  final List<Map<String, dynamic>> sent = [];

  @override
  bool send(Map<String, dynamic> message) {
    sent.add(Map<String, dynamic>.from(message));
    return true;
  }
}

class _FakeConvoyService extends ConvoyService {
  _FakeConvoyService(super.api, super.rt, super.trips);

  ConvoyModel? mockConvoy;
  String? mockUid = 'u_me';
  final List<String> addedStopNames = [];

  @override
  ConvoyModel? get activeConvoy => mockConvoy;

  @override
  String? get myUserId => mockUid;

  @override
  bool get canEditRoute => mockUid != null && mockConvoy?.createdByUserId == mockUid;

  @override
  bool addStop(PickedPlace p) {
    addedStopNames.add(p.name);
    return true;
  }

  void triggerChanged() => notifyListeners();
}

RiderModel _rider({
  required String id,
  required String name,
  required double lat,
  required double lng,
  double speedKmh = 45,
  double heading = 0,
  String role = 'PACK',
  int lastSeenMs = 1000000,
  double? fuelUsableKm,
}) =>
    RiderModel(
      userId: id,
      name: name,
      lat: lat,
      lng: lng,
      speedKmh: speedKmh,
      heading: heading,
      role: role,
      lastSeenEpochMs: lastSeenMs,
      fuelUsableKm: fuelUsableKm,
    );

ConvoyModel _convoy({
  required Map<String, RiderModel> riders,
  List<(double, double)>? routePts,
  int speedLimitKmh = 60,
}) =>
    ConvoyModel(
      groupId: 'G1',
      name: 'Sunday Hill Ride',
      joinCode: '654321',
      createdByUserId: 'u_lead',
      createdByUserName: 'Ravi Kumar',
      createdAtEpochMs: 1000000,
      tripStatus: 'STARTED',
      speedLimitKmh: speedLimitKmh,
      riders: riders,
      routeBreadcrumbs: [
        for (final p in (routePts ?? const [])) {'lat': p.$1, 'lng': p.$2},
      ],
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('LeadTrailTracker & Follow-the-Lead', () {
    test('simplifies < 30 m steps and caps trail at 5 km', () {
      final tracker = LeadTrailTracker();
      var lat = 17.40000;
      const lng = 78.48000;

      // Tiny 10 m step ignored after first point
      tracker.addLeadFix(lat, lng, 1000);
      tracker.addLeadFix(lat + 0.00009, lng, 2000);
      expect(tracker.line.length, 1);

      // Add ~100 m steps totaling > 6.5 km (~65 points)
      for (var i = 1; i <= 68; i++) {
        lat += 0.0009; // ~100 m north
        tracker.addLeadFix(lat, lng, 2000 + i * 1000);
      }

      final pts = tracker.line;
      var totalM = 0.0;
      for (var i = 1; i < pts.length; i++) {
        totalM += GeoMath.haversine(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
      }
      expect(totalM, lessThanOrEqualTo(LeadTrailTracker.maxTrailLengthM + 120));
      expect(totalM, greaterThan(4000));
    });

    test('detects upcoming left/right turn cue within 300 m', () {
      final tracker = LeadTrailTracker();
      // North ~150 m then sharp left (west) ~150 m
      tracker.addLeadFix(17.4000, 78.4800, 1000);
      tracker.addLeadFix(17.4014, 78.4800, 2000);
      tracker.addLeadFix(17.4014, 78.4785, 3000);

      final cue = tracker.nextTurnCue(
        myLat: 17.4002,
        myLng: 78.4800,
        leadName: 'Ravi Kumar',
      );
      expect(cue, isNotNull);
      expect(cue!.leadFirstName, 'Ravi');
      expect(cue.direction, 'left');
      expect(cue.distanceM, lessThanOrEqualTo(LeadTrailTracker.turnLookAheadM));
    });

    test('triggers missed-turn hold after > 60 m off trail for 10 s and clears on rejoin', () {
      final tracker = LeadTrailTracker();
      tracker.addLeadFix(17.4000, 78.4800, 1000);
      tracker.addLeadFix(17.4020, 78.4800, 2000);

      // 150 m east of Lead's north trail at t = 10000 (not yet 10 s held)
      expect(
        tracker.checkMissedTurn(
          myLat: 17.4010,
          myLng: 78.4815,
          myHeadingDeg: 90,
          leadName: 'Ravi Kumar',
          nowMs: 10000,
        ),
        isNull,
      );

      // After 10 s off-trail -> triggers left (Lead went left/north relative to rider heading east)
      final missed = tracker.checkMissedTurn(
        myLat: 17.4010,
        myLng: 78.4815,
        myHeadingDeg: 90,
        leadName: 'Ravi Kumar',
        nowMs: 20500,
      );
      expect(missed, isNotNull);
      expect(missed!.leadFirstName, 'Ravi');
      expect(missed.offTrailM, greaterThan(60));

      // Back onto trail -> clears immediately
      expect(
        tracker.checkMissedTurn(
          myLat: 17.4010,
          myLng: 78.4800,
          myHeadingDeg: 0,
          leadName: 'Ravi Kumar',
          nowMs: 25000,
        ),
        isNull,
      );
    });
  });

  group('MeetPointSnapper, GroupSplit & ArrivalBoard', () {
    test('snaps <= 300 m prioritizing FUEL -> FOOD -> REST and falls back when far', () {
      final places = [
        const PlacePoi(
          id: 'food_1',
          lat: 17.4005,
          lng: 78.4805,
          category: PoiCategory.food,
          tags: {'name': 'Highway Dhaba'},
        ),
        const PlacePoi(
          id: 'fuel_1',
          lat: 17.4010,
          lng: 78.4810,
          category: PoiCategory.fuel,
          tags: {'name': 'HP Pump'},
        ),
      ];

      final snapped = MeetPointSnapper.snap(lat: 17.4004, lng: 78.4804, nearbyPlaces: places);
      expect(snapped.fallbackWait, isFalse);
      expect(snapped.category, 'FUEL');
      expect(snapped.placeName, 'HP Pump');
      expect(snapped.snappedDistanceM, lessThanOrEqualTo(300));

      final farFallback = MeetPointSnapper.snap(lat: 17.5000, lng: 78.5800, nearbyPlaces: places);
      expect(farFallback.fallbackWait, isTrue);
      expect(farFallback.category, 'LEAD_WAIT');
      expect(farFallback.placeName, 'Lead will wait ahead');
    });

    test('hasEnRouteRiders asks once when non-self riders are still riding', () {
      const enRouteRows = [
        ArrivalRow(userId: 'u_lead', name: 'Lead', state: ArrivalState.arrived, isMe: true),
        ArrivalRow(userId: 'u_2', name: 'Sam', state: ArrivalState.riding, isMe: false),
      ];
      expect(MeetPointSnapper.hasEnRouteRiders(enRouteRows), isTrue);

      const allHereRows = [
        ArrivalRow(userId: 'u_lead', name: 'Lead', state: ArrivalState.arrived, isMe: true),
        ArrivalRow(userId: 'u_2', name: 'Sam', state: ArrivalState.arrived, isMe: false),
      ];
      expect(MeetPointSnapper.hasEnRouteRiders(allHereRows), isFalse);
    });

    test('GroupSplitDetector detects 3+ split branches and picks safe regroup', () {
      final route = [(17.4000, 78.4800), (17.4200, 78.4800), (17.4400, 78.4800)];
      final now = 1000000;
      final riders = [
        GroupSafetyRider(userId: 'u1', name: 'Ravi', lat: 17.4250, lng: 78.4800, lastSeenMs: now),
        GroupSafetyRider(userId: 'u2', name: 'Sam', lat: 17.4050, lng: 78.4800, lastSeenMs: now),
        // > 500 m off plan east
        GroupSafetyRider(userId: 'u3', name: 'Dev', lat: 17.4100, lng: 78.4860, lastSeenMs: now),
      ];
      final places = [
        const PlacePoi(
          id: 'p_food',
          lat: 17.4320,
          lng: 78.4801,
          category: PoiCategory.food,
          tags: {'name': 'Midway Cafe'},
        ),
      ];

      final split = GroupSplitDetector.detect(
        riders: riders,
        route: route,
        places: places,
        nowMs: now,
      );
      expect(split, isNotNull);
      expect(split!.placeName, 'Midway Cafe');
      expect(split.category, 'FOOD');
    });
  });

  group('CalmPaceAdvisor, Fuel Privacy, RoadAhead & Arbitrator', () {
    test('summarizeSpread emits gaps only and zero speeds; evaluatePace blocks above speed limit', () {
      final route = [(17.4000, 78.4800), (17.4300, 78.4800)];
      final c = _convoy(
        routePts: route,
        speedLimitKmh: 60,
        riders: {
          'u_lead': _rider(id: 'u_lead', name: 'Ravi Kumar', lat: 17.4150, lng: 78.4800, role: 'LEAD', speedKmh: 72),
          'u_me': _rider(id: 'u_me', name: 'Sam Verma', lat: 17.4112, lng: 78.4800, speedKmh: 65),
        },
      );

      final summary = CalmPaceAdvisor.summarizeSpread(
        convoy: c,
        route: route,
        stretchThresholdM: 2000,
        nowMs: 1000000,
      )!;
      expect(summary.members.length, 2);
      for (final m in summary.members) {
        expect(m.gapLabel.toLowerCase(), isNot(contains('km/h')));
        expect(m.gapLabel.toLowerCase(), isNot(contains('mph')));
      }
      expect(summary.spreadLabel.toLowerCase(), isNot(contains('km/h')));

      // Over speed limit (65 > 60) -> suppressed for safety!
      final predictor = FallingBehindPredictor();
      final overLimit = CalmPaceAdvisor.evaluatePace(
        convoy: c,
        route: route,
        predictor: predictor,
        myUserId: 'u_me',
        isLead: false,
        mySpeedKmh: 65,
        roadSpeedLimitKmh: 60,
        nowMs: 1000000,
      );
      expect(overLimit.forLead, isNull);
      expect(overLimit.forRear, isNull);
    });

    test('GroupFuelStopCardData hides low-rider identity from non-Lead riders', () {
      const station = RouteEssential(
        placeId: 'st1',
        visitId: 'v1',
        name: 'IOC Highway',
        category: 'FUEL',
        source: 'map',
        lat: 17.42,
        lng: 78.48,
        routePositionM: 12000,
        entryM: 12000,
        exitM: 12050,
        accessDistanceM: 0,
        detourDistanceM: 0,
        detourDurationS: 0,
      );
      const consensus = GroupFuelConsensus(
        lowestRangeKm: 18,
        bottleneckUserId: 'u_ravi',
        bottleneckRiderName: 'Ravi Kumar',
        recommendedStation: station,
        distanceToStationKm: 6.4,
        alertLead: true,
        summary: 'Ravi has 18 km left',
      );

      final leadCard = GroupFuelStopCardData.fromConsensus(consensus: consensus, isLead: true)!;
      expect(leadCard.title, contains('Ravi'));
      expect(leadCard.title, contains('18 km'));

      final packCard = GroupFuelStopCardData.fromConsensus(consensus: consensus, isLead: false)!;
      expect(packCard.title, 'Fuel stop: IOC Highway · 6.4 km');
      expect(packCard.subtitle, 'Whole group stops');
      expect(packCard.title.toLowerCase(), isNot(contains('ravi')));
      expect(packCard.subtitle.toLowerCase(), isNot(contains('ravi')));
      expect(packCard.title, isNot(contains('18')));
    });

    test('RoadAheadPicker summarizes single nearest issue + optional then clause', () {
      final summary = RoadAheadPicker.summarize(const [
        RoadAheadIssue(headline: 'Rain ahead', distanceM: 5000),
        RoadAheadIssue(headline: 'Pothole ahead', distanceM: 300),
      ])!;
      expect(summary.title, 'Pothole ahead · 300 m');
      expect(summary.subtitle, 'then Rain ahead · 5.0 km');
    });

    test('RideTogetherArbitrator obeys Emergency/Calm > Voice > RideTogether priority', () {
      const road = RoadAheadSummaryCardData(title: 'Pothole ahead · 300 m');
      const rear = RearCalmNotice(meetPlaceName: 'HP Pump');
      const missed = MissedTurnState(
        leadFirstName: 'Ravi',
        turnDirection: 'left',
        rejoinLat: 17.4,
        rejoinLng: 78.4,
        offTrailM: 120,
      );

      expect(
        RideTogetherArbitrator.pickOne(
          emergencyOrCalmOpen: true,
          voiceCardOpen: false,
          missedTurn: missed,
          roadAhead: road,
        ),
        isNull,
      );
      expect(
        RideTogetherArbitrator.pickOne(
          emergencyOrCalmOpen: false,
          voiceCardOpen: true,
          missedTurn: missed,
          roadAhead: road,
        ),
        isNull,
      );

      final picked = RideTogetherArbitrator.pickOne(
        emergencyOrCalmOpen: false,
        voiceCardOpen: false,
        missedTurn: missed,
        rearCalm: rear,
        roadAhead: road,
      );
      expect(picked?.kind, RideTogetherCardKind.missedTurn);
    });

    test('MeshMeetPoint 0x12 encodes <= 40 bytes and truncates >24 B names safely', () {
      final m = MeshMeetPoint(
        lat: 17.38504,
        lng: 78.48667,
        setBy: meshShortId('u_ravi'),
        tsMs: 1800000000000,
        placeName: 'Very Long Fuel Station Name Beyond Twenty Four Bytes',
      );
      final encoded = m.encode();
      expect(encoded.length, lessThanOrEqualTo(40));
      expect(encoded[0], MeshKind.meetPoint);
      final decoded = MeshMeetPoint.decode(encoded)!;
      expect(decoded.setBy, m.setBy);
      expect(decoded.placeName.length, lessThanOrEqualTo(24));
    });
  });

  group('RideTogetherService switches, WS & mesh sync', () {
    test('master switch OFF hides everything; MEET_POINT & ROUTE_FOLLOW sync when ON', () async {
      final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
      final rt = _RecordingRealtimeService();
      final convoys = _FakeConvoyService(api, rt, TripStorageService(api));
      convoys.mockUid = 'u_lead';
      convoys.mockConvoy = _convoy(
        riders: {
          'u_lead': _rider(id: 'u_lead', name: 'Ravi', lat: 17.400, lng: 78.480, role: 'LEAD'),
          'u_me': _rider(id: 'u_me', name: 'Sam', lat: 17.399, lng: 78.480),
        },
        routePts: [(17.400, 78.480), (17.420, 78.480)],
      );

      final offSvc = RideTogetherService(
        convoys: convoys,
        rt: rt,
        featureOn: (_) => false,
      );
      expect(offSvc.isEnabled, isFalse);
      expect(offSvc.activeCard, isNull);
      expect(offSvc.sendMeetPoint(lat: 17.41, lng: 78.48), isFalse);
      expect(rt.sent, isEmpty);
      offSvc.dispose();

      var nowMs = 1000000;
      final onSvc = RideTogetherService(
        convoys: convoys,
        rt: rt,
        featureOn: (_) => true,
        clock: () => nowMs,
      );
      expect(onSvc.isEnabled, isTrue);
      expect(onSvc.sendMeetPoint(lat: 17.41, lng: 78.48), isTrue);
      expect(rt.sent.single['type'], 'MEET_POINT');
      expect(rt.sent.single['placeName'], 'Lead will wait ahead');
      expect(onSvc.activeCard?.kind, RideTogetherCardKind.meetPoint);

      // Clear on Ride on
      onSvc.clearMeetPoint();
      expect(rt.sent.last['clear'], isTrue);
      expect(onSvc.activeMeetPoint, isNull);

      // Follower receives ROUTE_FOLLOW
      convoys.mockUid = 'u_me';
      convoys.triggerChanged();
      rt.debugReceive(jsonEncode({
        'type': 'ROUTE_FOLLOW',
        'leadName': 'Ravi Kumar',
        'line': [
          {'lat': 17.400, 'lng': 78.480},
          {'lat': 17.415, 'lng': 78.485},
        ],
      }));
      await Future<void>.delayed(Duration.zero);
      expect(onSvc.statusBanner, "Following Ravi's detour");

      onSvc.dispose();
    });
  });

  group('RideTogether UI Boards @ 390x844 (glove targets, zero red, zero speeds)', () {
    Future<void> setPhoneSize(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    void assertNoRedWidgets(WidgetTester tester) {
      for (final el in find.byType(Container).evaluate()) {
        final w = el.widget as Container;
        if (w.decoration is BoxDecoration) {
          final dec = w.decoration as BoxDecoration;
          expect(dec.color, isNot(equals(AppTheme.sos)));
          expect(dec.color, isNot(equals(Colors.red)));
        }
      }
      for (final el in find.byType(Icon).evaluate()) {
        final icon = el.widget as Icon;
        expect(icon.color, isNot(equals(AppTheme.sos)));
        expect(icon.color, isNot(equals(Colors.red)));
      }
    }

    testWidgets('Board 1 Strip, Board 3 MissedTurn (>=64px), Board 8 RearCalm, Board 12 FuelAll', (tester) async {
      await setPhoneSize(tester);

      // Board 1 + Board 3 MissedTurn
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const RideTogetherGroupStrip(
                  riderCount: 4,
                  spread: GroupSpreadSummary(
                    spreadM: 420,
                    isStretched: false,
                    members: [],
                  ),
                ),
                RideTogetherBottomCard(
                  card: const RideTogetherActiveCard.missedTurn(
                    MissedTurnState(
                      leadFirstName: 'Ravi',
                      turnDirection: 'left',
                      rejoinLat: 17.4,
                      rejoinLng: 78.4,
                      offTrailM: 95,
                    ),
                  ),
                  isLead: false,
                  onOwnRoute: () {},
                  onRejoinLead: (_) {},
                  onOpenMeetBoard: () {},
                  onRideOn: () {},
                  onSetSplitMeet: () {},
                  onRouteGroupFuel: () {},
                  onOpenMeetPicker: () {},
                  onDismiss: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.textContaining('Group · 4 riders'), findsOneWidget);
      expect(find.text('Ravi went left'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('rt_rejoin_lead_btn'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('rt_missed_own_route_btn'))).height, greaterThanOrEqualTo(64));
      assertNoRedWidgets(tester);

      // Board 8 RearCalm: green "No rush", zero speed strings
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RideTogetherBottomCard(
              card: const RideTogetherActiveCard.rearCalm(
                RearCalmNotice(meetPlaceName: 'HP Pump'),
              ),
              isLead: false,
              onOwnRoute: () {},
              onRejoinLead: (_) {},
              onOpenMeetBoard: () {},
              onRideOn: () {},
              onSetSplitMeet: () {},
              onRouteGroupFuel: () {},
              onOpenMeetPicker: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );
      expect(find.text('No rush'), findsOneWidget);
      expect(find.textContaining('Group knows where you are'), findsOneWidget);
      expect(find.textContaining('speed up'), findsNothing);
      assertNoRedWidgets(tester);

      // Board 12 FuelAll: privacy safe
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RideTogetherBottomCard(
              card: const RideTogetherActiveCard.fuelStop(
                GroupFuelStopCardData(
                  isForLead: false,
                  title: 'Fuel stop: HP Pump · 4.2 km',
                  subtitle: 'Whole group stops',
                  stationName: 'HP Pump',
                ),
              ),
              isLead: false,
              onOwnRoute: () {},
              onRejoinLead: (_) {},
              onOpenMeetBoard: () {},
              onRideOn: () {},
              onSetSplitMeet: () {},
              onRouteGroupFuel: () {},
              onOpenMeetPicker: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );
      expect(find.text('Fuel stop: HP Pump · 4.2 km'), findsOneWidget);
      expect(find.text('Whole group stops'), findsOneWidget);
      expect(find.textContaining('Ravi'), findsNothing);
      assertNoRedWidgets(tester);
    });

    testWidgets('Board 9 GroupSpreadSheet shows gaps only and zero speeds @ 390x844', (tester) async {
      await setPhoneSize(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showGroupSpreadSheet(
                  ctx,
                  summary: const GroupSpreadSummary(
                    spreadM: 1200,
                    isStretched: true,
                    members: [
                      SpreadMemberGap(userId: 'u1', firstName: 'Ravi', isLead: true, gapLabel: 'Lead'),
                      SpreadMemberGap(userId: 'u2', firstName: 'Sam', isLead: false, gapLabel: '420 m behind'),
                    ],
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Group spread'), findsOneWidget);
      expect(find.text('Lead'), findsOneWidget);
      expect(find.text('420 m behind'), findsOneWidget);
      expect(find.textContaining('km/h'), findsNothing);
      expect(find.textContaining('mph'), findsNothing);
      assertNoRedWidgets(tester);
    });

    testWidgets('Board 5 MeetCard & Board 6 MeetBoard asks once when riders en route @ 390x844', (tester) async {
      await setPhoneSize(tester);
      var rideOnCalls = 0;

      const mp = ActiveMeetPoint(
        meetId: 'm1',
        lat: 17.42,
        lng: 78.48,
        placeName: 'HP Pump',
        category: 'FUEL',
        fallbackWait: false,
        setByUserId: 'u_lead',
        setByName: 'Ravi',
        tsMs: 1000000,
      );
      const rows = [
        ArrivalRow(userId: 'u_lead', name: 'Ravi', state: ArrivalState.arrived, isMe: true),
        ArrivalRow(userId: 'u_2', name: 'Sam', state: ArrivalState.riding, distanceM: 850, isMe: false),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RideTogetherBottomCard(
                    card: const RideTogetherActiveCard.meetPoint(mp, rows),
                    isLead: true,
                    myLat: 17.42,
                    myLng: 78.48,
                    onOwnRoute: () {},
                    onRejoinLead: (_) {},
                    onOpenMeetBoard: () => showMeetArrivalBoardSheet(
                      ctx,
                      meetPoint: mp,
                      rows: rows,
                      isLead: true,
                      onConfirmRideOn: () => rideOnCalls++,
                    ),
                    onRideOn: () {},
                    onSetSplitMeet: () {},
                    onRouteGroupFuel: () {},
                    onOpenMeetPicker: () {},
                    onDismiss: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Meet: HP Pump'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('rt_meet_board_btn'))).height, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byKey(const Key('rt_meet_ride_on_btn'))).height, greaterThanOrEqualTo(64));
      assertNoRedWidgets(tester);

      // Open Board 6
      await tester.tap(find.byKey(const Key('rt_meet_board_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 arrived'), findsOneWidget);

      // First tap on Ride on asks once (does NOT clear yet)
      await tester.tap(find.byKey(const Key('rt_board_ride_on_btn')));
      await tester.pumpAndSettle();
      expect(rideOnCalls, 0);
      expect(find.text('Confirm ride on'), findsOneWidget);

      // Second tap confirms and closes sheet
      await tester.tap(find.byKey(const Key('rt_board_ride_on_btn')));
      await tester.pumpAndSettle();
      expect(rideOnCalls, 1);
    });
  });
}
