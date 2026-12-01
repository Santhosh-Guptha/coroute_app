import 'dart:typed_data';

import 'package:coroute_app/domain/mesh/mesh_messages.dart';
import 'package:coroute_app/domain/voice/road_report_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RoadReportPolicy pure unit tests', () {
    test('defines all 10 fixed types with expiry and permanent eligibility', () {
      expect(SpokenRoadReportType.values.length, 10);
      expect(SpokenRoadReportType.animal.ttl, const Duration(minutes: 30));
      expect(SpokenRoadReportType.accident.ttl, const Duration(minutes: 60));
      expect(SpokenRoadReportType.brokenVehicle.ttl, const Duration(minutes: 60));
      expect(SpokenRoadReportType.water.ttl, const Duration(minutes: 90));
      expect(SpokenRoadReportType.police.ttl, const Duration(minutes: 90));
      expect(SpokenRoadReportType.oil.ttl, const Duration(minutes: 120));
      expect(SpokenRoadReportType.roadClosed.ttl, isNull);
      expect(SpokenRoadReportType.roadClosed.isPermanent, isFalse);

      expect(SpokenRoadReportType.speedBreaker.isPermanent, isTrue);
      expect(SpokenRoadReportType.pothole.isPermanent, isTrue);
      expect(SpokenRoadReportType.gravel.isPermanent, isTrue);
    });

    test('permanent save allowed only on >=2 riders or 1 rider + jolt for permanent types', () {
      expect(
        RoadReportPolicy.canSavePermanent(
          type: SpokenRoadReportType.pothole,
          distinctRiderCount: 1,
          hasJoltWithin50m: false,
        ),
        isFalse,
      );
      expect(
        RoadReportPolicy.canSavePermanent(
          type: SpokenRoadReportType.pothole,
          distinctRiderCount: 2,
          hasJoltWithin50m: false,
        ),
        isTrue,
      );
      expect(
        RoadReportPolicy.canSavePermanent(
          type: SpokenRoadReportType.speedBreaker,
          distinctRiderCount: 1,
          hasJoltWithin50m: true,
        ),
        isTrue,
      );
      expect(
        RoadReportPolicy.canSavePermanent(
          type: SpokenRoadReportType.oil,
          distinctRiderCount: 3,
          hasJoltWithin50m: true,
        ),
        isFalse,
      );
    });

    test('announce distance formula is max(150 m, speed * 8 s)', () {
      expect(RoadReportPolicy.triggerDistanceM(0), 150.0);
      expect(RoadReportPolicy.triggerDistanceM(54), 150.0); // 15 m/s * 8 = 120 < 150
      expect(RoadReportPolicy.triggerDistanceM(90), closeTo(200.0, 0.1)); // 25 m/s * 8 = 200
      expect(RoadReportPolicy.triggerDistanceM(108), closeTo(240.0, 0.1)); // 30 m/s * 8 = 240
    });

    test('projects pin ~40 m ahead along rider heading', () {
      final p = RoadReportPolicy.projectAhead(lat: 17.0, lng: 78.0, headingDeg: 0);
      expect(p.lat, greaterThan(17.0));
      expect(p.lng, closeTo(78.0, 1e-6));
    });

    test('rider behind hears once in trigger window; passed & opposite riders hear nothing', () {
      const spotLat = 17.2000;
      const spotLng = 78.0000;
      const now = 1_000_000;
      final announced = <String>{};

      // Behind at ~180 m south, heading North (0 deg) at 90 km/h (trigger = 200 m) -> HEARS!
      expect(
        RoadReportPolicy.shouldAnnounce(
          reportId: 'r1',
          announcedIds: announced,
          isOwnReport: false,
          nowMs: now,
          mutedUntilMs: null,
          expiresAtMs: now + 60000,
          riderLat: 17.1984,
          riderLng: 78.0000,
          riderSpeedKmh: 90,
          riderHeadingDeg: 0,
          spotLat: spotLat,
          spotLng: spotLng,
          spotHeadingDeg: 0,
        ),
        isTrue,
      );

      // Announced once per rider
      announced.add('r1');
      expect(
        RoadReportPolicy.shouldAnnounce(
          reportId: 'r1',
          announcedIds: announced,
          isOwnReport: false,
          nowMs: now,
          mutedUntilMs: null,
          expiresAtMs: now + 60000,
          riderLat: 17.1985,
          riderLng: 78.0000,
          riderSpeedKmh: 90,
          riderHeadingDeg: 0,
          spotLat: spotLat,
          spotLng: spotLng,
          spotHeadingDeg: 0,
        ),
        isFalse,
      );

      // Rider already past spot (17.2015 North, heading North 0 deg) -> hears nothing
      expect(
        RoadReportPolicy.shouldAnnounce(
          reportId: 'r2',
          announcedIds: <String>{},
          isOwnReport: false,
          nowMs: now,
          mutedUntilMs: null,
          expiresAtMs: now + 60000,
          riderLat: 17.2015,
          riderLng: 78.0000,
          riderSpeedKmh: 90,
          riderHeadingDeg: 0,
          spotLat: spotLat,
          spotLng: spotLng,
          spotHeadingDeg: 0,
        ),
        isFalse,
      );

      // Rider on opposite carriageway (heading 180 deg) -> hears nothing
      expect(
        RoadReportPolicy.shouldAnnounce(
          reportId: 'r3',
          announcedIds: <String>{},
          isOwnReport: false,
          nowMs: now,
          mutedUntilMs: null,
          expiresAtMs: now + 60000,
          riderLat: 17.1985,
          riderLng: 78.0000,
          riderSpeedKmh: 90,
          riderHeadingDeg: 180,
          spotLat: spotLat,
          spotLng: spotLng,
          spotHeadingDeg: 0,
        ),
        isFalse,
      );

      // Muted window -> hears nothing
      expect(
        RoadReportPolicy.shouldAnnounce(
          reportId: 'r4',
          announcedIds: <String>{},
          isOwnReport: false,
          nowMs: now,
          mutedUntilMs: now + 600000,
          expiresAtMs: now + 60000,
          riderLat: 17.1985,
          riderLng: 78.0000,
          riderSpeedKmh: 90,
          riderHeadingDeg: 0,
          spotLat: spotLat,
          spotLng: spotLng,
          spotHeadingDeg: 0,
        ),
        isFalse,
      );
    });

    test('compact wording & spoken line format + voice note rate limit', () {
      expect(
        RoadReportPolicy.spokenAnnouncement(
          type: SpokenRoadReportType.speedBreaker,
          distanceM: 192,
          reporterFirstName: 'Ravi',
        ),
        'Speed breaker in 200 metres, from Ravi.',
      );
      final compact = RoadReportPolicy.compactCardText(
        type: SpokenRoadReportType.speedBreaker,
        distanceM: 192,
        reporterFirstName: 'Ravi',
      );
      expect(compact.distanceBadge, '200 m');
      expect(compact.title, 'Speed breaker');
      expect(compact.subtitle, 'from Ravi');

      const now = 5_000_000;
      expect(RoadReportPolicy.voiceNoteRateError(recentSentAtMs: const [], nowMs: now), isNull);
      expect(RoadReportPolicy.voiceNoteRateError(recentSentAtMs: [now - 10_000], nowMs: now), 'Too soon');
      expect(RoadReportPolicy.voiceNoteRateError(recentSentAtMs: [now - 35_000], nowMs: now), isNull);
      final ten = List<int>.generate(10, (i) => now - (10 - i) * 60_000);
      expect(RoadReportPolicy.voiceNoteRateError(recentSentAtMs: ten, nowMs: now), 'Hourly limit reached');
    });

    test('MeshRoadReport encodes & decodes compact offline binary frame cleanly', () {
      const report = MeshRoadReport(
        typeIndex: 3, // OIL
        lat: 17.204000,
        lng: 78.205000,
        heading: 45,
        occurredAtMs: 1_796_000_000_000,
        clientId: 'vr_oil_1',
        reporterFirstName: 'Ravi',
      );
      final bytes = report.encode();
      final decoded = MeshRoadReport.decode(Uint8List.fromList(bytes));
      expect(decoded, isNotNull);
      expect(decoded!.classification, 'OIL');
      expect(decoded.lat, closeTo(17.204, 1e-5));
      expect(decoded.lng, closeTo(78.205, 1e-5));
      expect(decoded.heading, 45);
      expect(decoded.clientId, 'vr_oil_1');
      expect(decoded.reporterFirstName, 'Ravi');
    });
  });
}
