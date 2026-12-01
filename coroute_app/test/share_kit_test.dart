import 'dart:typed_data';

import 'package:coroute_app/data/services/share_kit_service.dart';
import 'package:coroute_app/domain/privacy/private_places.dart';
import 'package:coroute_app/domain/share/qr_matrix.dart';
import 'package:coroute_app/domain/share/share_kit_messages.dart';
import 'package:coroute_app/domain/share/share_kit_models.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart';
import 'package:coroute_app/presentation/share/share_kit_sheet.dart';
import 'package:coroute_app/presentation/share/trip_card_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

void main() {
  group('QrMatrix', () {
    test('encodes URL with valid dimensions and 7x7 finder patterns on 3 corners', () {
      final m = QrMatrix.encode('https://coroute.in/join/K7M42Q');
      expect(m.size, greaterThanOrEqualTo(25));
      for (final (r0, c0) in [(0, 0), (0, m.size - 7), (m.size - 7, 0)]) {
        expect(m.at(r0, c0), isTrue);
        expect(m.at(r0 + 6, c0 + 6), isTrue);
        expect(m.at(r0 + 1, c0 + 1), isFalse);
        expect(m.at(r0 + 3, c0 + 3), isTrue);
      }
    });
  });

  group('TripCardConfig & TripCardPrivacy', () {
    test('enforces title <=40, caption <=80, >=1 fact, >=6% watermark, zero speed', () {
      expect(TripCardFact.values.any((f) => f.name.toLowerCase().contains('speed')), isFalse);
      final cfg = const TripCardConfig().copyWith(
        title: 'A' * 60,
        caption: 'B' * 120,
        facts: const {},
      );
      expect(cfg.title.length, 40);
      expect(cfg.caption.length, 80);
      expect(cfg.facts.length, greaterThanOrEqualTo(1));
      expect(cfg.includeTimeOfDay, isFalse);
      expect(cfg.watermarkRequired, isTrue);
      expect(TripCardConfig.enforceWatermarkFraction(0.01), 0.06);

      final singleFact = cfg.copyWith(facts: const {TripCardFact.distance});
      final afterToggleOff = singleFact.toggleFact(TripCardFact.distance);
      expect(afterToggleOff.facts, const {TripCardFact.distance}, reason: 'Must never allow 0 facts');
    });

    test('trims 500 m off both ends and removes saved privacy zones', () {
      // ~2200 m straight route north
      final pts = <LatLng>[
        for (var i = 0; i <= 20; i++) LatLng(13.0 + i * 0.001, 77.5),
      ];
      final trimmed = TripCardPrivacy.sanitizeTrail(pts);
      expect(trimmed.points.length, lessThan(pts.length - 6));
      expect(trimmed.points.first.latitude, greaterThan(13.004));
      expect(trimmed.points.last.latitude, lessThan(13.016));

      final withHomeZone = TripCardPrivacy.sanitizeTrail(
        pts,
        zones: const [
          PrivatePlace(
            label: 'Home',
            lat: 13.010,
            lng: 77.5,
            radiusM: 200,
          ),
        ],
      );
      expect(withHomeZone.points.any((p) => (p.latitude - 13.010).abs() < 0.001), isFalse);
      expect(withHomeZone.breaks, isNotEmpty);
    });
  });

  group('ShareKitMessages & ShareKitService', () {
    test('formats all 7 items across en/hi/te with bold first line, <=4 content lines + link, Play neutral', () {
      final payloads = [
        ShareItemPayload.rideInvite(rideName: 'Nandi Hills', code: 'K7M42Q', link: 'https://coroute.in/join/K7M42Q', hostName: 'Anu', whenText: 'Sun 7 Dec, 5:30 AM'),
        ShareItemPayload.plannedTrip(tripName: 'Coorg Run', whenText: 'Sat 14 Dec', code: 'TR1234', link: 'https://coroute.in/join/TR1234'),
        ShareItemPayload.friendInvite(hostName: 'Ravi', code: 'FR5678', link: 'https://coroute.in/join/friend/FR5678'),
        ShareItemPayload.clubInvite(clubName: 'Deccan Riders', code: 'CL9999', link: 'https://coroute.in/clubs/join/CL9999', city: 'Bengaluru'),
        ShareItemPayload.guardianLive(link: 'https://coroute.in/watch#token=abc'),
        ShareItemPayload.rideReport(
          data: RideShareData(tripName: 'Srisailam', date: DateTime(2026, 11, 30), distanceM: 212000, ridingMs: 20400000, riders: 6, stops: 4),
          link: 'https://coroute.in/trip/T1',
        ),
        ShareItemPayload.badge(badgeTitle: '1,000 km Club', metric: '1,024 km', link: 'https://coroute.in/badges'),
      ];

      final banned = RegExp(r'\b(rs|inr|rupee|price|buy|coupon|discount|upgrade|renew|subscription)\b', caseSensitive: false);
      for (final p in payloads) {
        if (p.kind == ShareItemKind.guardianLive) {
          expect(p.allowImage, isFalse);
        } else {
          expect(p.allowImage, isTrue);
        }
        for (final lang in ShareLanguage.values) {
          final text = ShareKitMessages.format(p, lang: lang);
          final lines = text.split('\n');
          expect(lines.length, lessThanOrEqualTo(5), reason: '${p.kind} ${lang.code} exceeds max lines');
          expect(lines.first.startsWith('*') && lines.first.endsWith('*'), isTrue);
          expect(lines.last, p.link);
          expect(banned.hasMatch(text), isFalse, reason: '${p.kind} ${lang.code} has Play-forbidden word: $text');
        }
      }
    });

    test('ShareKitService never passes image bytes for Guardian live links', () async {
      Uint8List? capturedBytes;
      final svc = ShareKitService(
        featureOn: (id) => id == 'shareKit',
        runner: ({required text, subject, pngBytes, fileName, sharePositionOrigin}) async {
          capturedBytes = pngBytes;
        },
      );
      expect(svc.enabled, isTrue);
      expect(svc.customTripCardEnabled, isFalse);

      await svc.share(
        ShareItemPayload.guardianLive(link: 'https://coroute.in/watch#token=xyz'),
        pngBytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(capturedBytes, isNull, reason: 'Guardian link must NEVER attach an image');

      await svc.share(
        ShareItemPayload.rideInvite(rideName: 'Nandi', code: 'ABC123', link: 'https://coroute.in/join/ABC123'),
        pngBytes: Uint8List.fromList([137, 80, 78, 71]),
      );
      expect(capturedBytes, isNotNull);
    });
  });

  group('Share Kit Widgets', () {
    testWidgets('TripCardEditorScreen renders CoRoute mark and refuses removing last fact', (tester) async {
      final data = RideShareData(
        tripName: 'Nandi Sunrise',
        date: DateTime(2026, 11, 30),
        distanceM: 120000,
        ridingMs: 7200000,
        riders: 4,
        stops: 2,
      );
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => ShareKitService(featureOn: (_) => true),
          child: MaterialApp(home: TripCardEditorScreen(data: data)),
        ),
      );

      expect(find.text('Your trip card'), findsOneWidget);
      expect(find.byKey(const Key('trip_card_share_btn')), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(find.text('CoRoute mark'), findsOneWidget);

      // Default facts: Distance, Time, Riders. Deselect Time and Riders -> leaving only Distance.
      await tester.ensureVisible(find.byKey(const Key('trip_fact_time')));
      await tester.tap(find.byKey(const Key('trip_fact_time')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('trip_fact_riders')));
      await tester.pump();
      // Attempting to remove last fact Distance keeps it selected and shows warning.
      await tester.tap(find.byKey(const Key('trip_fact_distance')));
      await tester.pump();
      expect(find.text('Keep at least one fact on the card.'), findsOneWidget);
    });

    testWidgets('ShareKitSheet switches languages and hides image for Guardian link', (tester) async {
      final svc = ShareKitService(featureOn: (_) => true);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: svc,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ShareKitSheet(
                  payload: ShareItemPayload.guardianLive(link: 'https://coroute.in/watch#token=t1'),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Text only'), findsOneWidget);
      expect(find.byKey(const Key('share_show_qr_btn')), findsNothing);
      expect(find.byKey(const Key('share_email_invite_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('share_lang_hi')));
      await tester.pump();
      expect(find.textContaining('लाइव देखें'), findsOneWidget);

      // Hide "Invite by e-mail" when brandedEmails switch is OFF
      final noEmailSvc = ShareKitService(featureOn: (id) => id == 'shareKit');
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: noEmailSvc,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ShareKitSheet(
                  payload: ShareItemPayload.guardianLive(link: 'https://coroute.in/watch#token=t1'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('share_email_invite_btn')), findsNothing);
    });
  });
}
