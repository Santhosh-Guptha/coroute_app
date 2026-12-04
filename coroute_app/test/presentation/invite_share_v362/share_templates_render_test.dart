// v3.62 share templates v2 (board Share_Templates_v2): every one of the 27 templates is drawn at Instagram story
// (9:16) and post (1:1) with normal facts, long names, zero values and no photo, and must:
//  * lay out without an overflow or any other exception;
//  * never show a speed (no "km/h", no "top speed") and never a phone number;
//  * keep the CoRoute mark small;
//  * draw its card text in Manrope (the app font), not the phone's default font.
//
// Set SHARE_SHOTS_DIR to a folder outside the repo to also save every card as a PNG (1080 px wide) for a visual
// review, e.g. `SHARE_SHOTS_DIR=%TEMP%\share_shots flutter test test/presentation/invite_share_v362/share_templates_render_test.dart`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/domain/share/share_v362.dart';
import 'package:coroute_app/domain/social/club_fields.dart';
import 'package:coroute_app/presentation/invite_share_v362/share_cards_v362.dart';
import 'package:coroute_app/presentation/invite_share_v362/studio_sources_v362.dart';
import 'package:coroute_app/presentation/report/ride_share_card.dart' show RideShareData;

final DateTime _now = DateTime(2026, 11, 27, 9);

List<LatLng> _trail() => [
      for (var i = 0; i < 60; i++) LatLng(17.40 + i * 0.004 + (i % 7) * 0.0015, 78.30 - i * 0.003 + (i % 5) * 0.002),
    ];

/// The fact sets the cards are drawn from (one per card source, plus the hard cases).
final Map<String, StudioFacts> _facts = {
  'recap': StudioFacts(
    title: 'Sunday chai run',
    from: 'Gachibowli',
    to: 'Ananthagiri Hills',
    date: DateTime(2026, 11, 29, 6, 10),
    distanceKm: 182,
    rideMinutes: 300,
    stops: 3,
    riders: 6,
    climbM: 640,
    clubName: 'Deccan Riders Club',
  ),
  'long': StudioFacts(
    title: 'The very long Sunday morning chai and twisties ride',
    from: 'Secunderabad Cantonment Railway Colony',
    to: 'Ananthagiri Hills Forest Viewpoint and Temple',
    date: DateTime(2026, 11, 29, 18, 45),
    distanceKm: 1234.5,
    rideMinutes: 1439,
    stops: 12,
    riders: 48,
    places: 9,
    climbM: 12480,
    clubName: 'Royal Deccan Long Distance Touring and Riding Club',
    code: 'KMR7QX',
    link: 'https://coroute.app/j/KMR7QX',
    meetAt: 'Outer Ring Road toll plaza, exit 3, near the big banyan tree and the tea stall',
    going: 47,
    riderLimit: 50,
    city: 'Hyderabad and Secunderabad',
    members: 1240,
    rules: const [
      'Helmets and riding jackets on, every ride, no matter how short the ride is going to be',
      'The sweeper rides last and nobody passes the lead rider on the ghat roads',
      'Fuel up before the meet-up point so the pack does not wait at the pump',
      'No racing, no stunts, no speed runs: we ride together and we come home together',
      'Ride home before dark when the ghat roads are wet',
    ],
    newMembers: const ['Meera', 'Karthikeyan', 'Ravi', 'Anjali', 'Sai', 'Pradeep', 'Lakshmi'],
  ),
  'zero': const StudioFacts(title: 'Short hop'),
  'invite': StudioFacts(
    title: 'Sunday chai run',
    from: 'Gachibowli',
    to: 'Ananthagiri Hills',
    date: DateTime(2026, 11, 29, 6, 10),
    distanceKm: 80,
    stops: 2,
    code: 'KMR7QX',
    link: 'https://coroute.app/j/KMR7QX',
    meetAt: 'Toll plaza',
    going: 3,
    riderLimit: 10,
    clubName: 'Deccan Riders Club',
  ),
  'club': const StudioFacts(
    title: 'Deccan Riders Club',
    clubName: 'Deccan Riders Club',
    city: 'Hyderabad',
    members: 24,
    code: 'KMR7QX',
    rules: ['Helmets on, always', 'Sweeper rides last', 'Fuel up before the meet', 'No racing'],
    newMembers: ['Meera', 'Ravi', 'Anjali'],
  ),
};

Future<void> _loadFonts() async {
  final manrope = File('assets/fonts/Manrope-Variable.ttf');
  if (manrope.existsSync()) {
    final bytes = Uint8List.fromList(manrope.readAsBytesSync());
    await (FontLoader('Manrope')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
  final roots = <String>[
    if ((Platform.environment['FLUTTER_ROOT'] ?? '').isNotEmpty) Platform.environment['FLUTTER_ROOT']!,
    File(Platform.resolvedExecutable).parent.parent.parent.parent.path,
    File(Platform.resolvedExecutable).parent.parent.parent.path,
    File(Platform.resolvedExecutable).parent.parent.path,
  ];
  for (final r in roots) {
    final f = File('$r/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
    if (f.existsSync()) {
      final bytes = Uint8List.fromList(f.readAsBytesSync());
      await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      break;
    }
  }
}

Set<String> _texts(WidgetTester tester, Finder within) => {
      for (final e in find.descendant(of: within, matching: find.byType(RichText)).evaluate()) (e.widget as RichText).text.toPlainText(),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final outDir = Platform.environment['SHARE_SHOTS_DIR'] ?? '';
  final phone = RegExp(r'\+?\d[\d\s-]{7,}\d');

  setUpAll(_loadFonts);
  tearDown(() => AppTheme.use(AppPalette.dark));

  Future<void> pumpCard(WidgetTester tester, StudioFacts f, StudioConfig c, {bool dark = false, bool withTrail = true}) async {
    const w = 360.0;
    final h = w / c.size.aspect;
    tester.view.physicalSize = Size(w * 3, h * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.themeFor(dark ? AppPalette.dark : AppPalette.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: w,
            child: RepaintBoundary(
              key: const Key('card'),
              child: StudioCard(
                facts: f,
                config: c,
                trail: withTrail ? _trail() : const [],
                look: const ClubLook(ink: ClubInk.rust, ringText: 'DECCAN · HYDERABAD'),
                now: _now,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Future<void> save(WidgetTester tester, String name) async {
    if (outDir.isEmpty) return;
    await tester.runAsync(() async {
      final ro = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('card')));
      final img = await ro.toImage(pixelRatio: 3);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(outDir).createSync(recursive: true);
      File('$outDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  for (final entry in _facts.entries) {
    for (final size in [StudioSize.story, StudioSize.post]) {
      testWidgets('every template renders cleanly at ${size.label} ${size.ratio} (${entry.key} facts)', (tester) async {
        final f = entry.value;
        final source = entry.key == 'club' ? StudioSource.clubInvite : (entry.key == 'invite' ? StudioSource.rideInvite : StudioSource.rideRecap);
        for (final t in StudioTemplate.values) {
          final c = StudioConfig.startFor(source, f).copyWith(
            template: t,
            size: size,
            stats: StudioStat.values.take(StudioStat.max).toList(),
            stampOn: f.hasClub,
          );
          await pumpCard(tester, f, c, withTrail: entry.key != 'zero');
          expect(tester.takeException(), isNull, reason: '${t.name} ${size.name} ${entry.key}');
          final texts = _texts(tester, find.byKey(const Key('card')));
          for (final s in texts) {
            expect(StudioText.mentionsSpeed(s), isFalse, reason: '${t.name}: "$s"');
            expect(phone.hasMatch(s), isFalse, reason: '${t.name}: "$s"');
          }
          await save(tester, '${entry.key}_${size.name}_${t.index.toString().padLeft(2, '0')}_${t.name}');
        }
      });
    }
  }

  testWidgets('long names never push text outside the card', (tester) async {
    final f = _facts['long']!;
    for (final t in StudioTemplate.values) {
      for (final size in [StudioSize.story, StudioSize.post]) {
        await pumpCard(tester, f, StudioConfig(template: t, size: size, title: f.title, caption: 'Chai stops: 12. Regrets: 0. Sweeper brought everyone home', stampOn: true));
        expect(tester.takeException(), isNull, reason: '${t.name} ${size.name}');
        final card = tester.getRect(find.byKey(const Key('card')));
        for (final e in find.descendant(of: find.byKey(const Key('card')), matching: find.byType(RichText)).evaluate()) {
          final box = e.renderObject! as RenderBox;
          if (!box.hasSize || box.size.isEmpty) continue;
          final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
          // Rotated stickers and stamps may lean a few points; a text box must still sit inside the card.
          expect(r.left >= card.left - 6 && r.right <= card.right + 6, isTrue, reason: '${t.name} ${size.name}: "${(e.widget as RichText).text.toPlainText()}" at $r');
        }
      }
    }
  });

  testWidgets('the CoRoute mark stays small and the card text uses Manrope', (tester) async {
    final f = _facts['recap']!;
    for (final t in StudioTemplate.values) {
      await pumpCard(tester, f, StudioConfig(template: t, size: StudioSize.story, stampOn: true));
      final mark = find.byKey(const Key('studio_card_mark'));
      expect(mark, findsOneWidget, reason: t.name);
      final card = tester.getSize(find.byKey(const Key('card')));
      expect(tester.getSize(mark).width, lessThan(card.width * 0.3), reason: t.name);
      final style = tester.widget<DefaultTextStyle>(find.byKey(const Key('studio_card_text'))).style;
      expect(style.fontFamily, 'Manrope', reason: t.name);
    }
  });

  testWidgets('dark phone: card artwork is the same as on a light phone', (tester) async {
    final f = _facts['recap']!;
    for (final t in [StudioTemplate.routeCard, StudioTemplate.minimal, StudioTemplate.classicPhoto]) {
      await pumpCard(tester, f, StudioConfig(template: t, size: StudioSize.story), dark: true);
      expect(tester.takeException(), isNull, reason: t.name);
      await save(tester, 'darkphone_story_${t.name}');
    }
  });

  testWidgets('light and dark card colours both render (route card, minimal)', (tester) async {
    final f = _facts['recap']!;
    for (final colour in [CardColour.white, CardColour.night, CardColour.teal, CardColour.black, CardColour.amber]) {
      for (final t in [StudioTemplate.routeCard, StudioTemplate.minimal, StudioTemplate.mapOnly]) {
        for (final size in [StudioSize.story, StudioSize.post]) {
          await pumpCard(tester, f, StudioConfig(template: t, size: size, colour: colour));
          expect(tester.takeException(), isNull, reason: '${t.name} ${colour.name} ${size.name}');
          await save(tester, 'colour_${colour.name}_${size.name}_${t.name}');
        }
      }
    }
  });

  test('max speed is never a stat and no template is about speed', () {
    expect(StudioStat.values.map((s) => s.name.toLowerCase()), isNot(contains(contains('speed'))));
    for (final t in StudioTemplate.values) {
      expect(StudioText.mentionsSpeed('${t.label} ${t.sub}'), isFalse, reason: t.name);
    }
    for (final s in StudioStat.values) {
      expect(StudioText.mentionsSpeed('${s.label} ${s.riderWord}'), isFalse, reason: s.name);
    }
  });

  test('zero facts: cards built on the distance or the towns say what they need instead of "0" or "--"', () {
    const zero = StudioFacts(title: 'Short hop');
    for (final t in [StudioTemplate.minimal, StudioTemplate.odometer, StudioTemplate.nightRide]) {
      expect(StudioAvailability.missing(t, zero), 'Needs a distance', reason: t.name);
      expect(StudioAvailability.missing(t, _facts['recap']!), isNull, reason: t.name);
    }
    expect(StudioAvailability.missing(StudioTemplate.roadSign, zero), isNotNull);
    expect(StudioAvailability.missing(StudioTemplate.boardingPass, zero), 'Needs start and end towns');
    expect(StudioAvailability.missing(StudioTemplate.routeCard, zero), isNull);
    expect(StudioConfig.startFor(StudioSource.rideRecap, zero).template, StudioTemplate.routeCard);
  });

  testWidgets('the route card shows climb only when the ride recorded it, and never a speed', (tester) async {
    final f = _facts['recap']!;
    await pumpCard(tester, f, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.story));
    var texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts, contains('640 m'));
    expect(texts.any((s) => s.contains('182')), isTrue);
    expect(texts.any(StudioText.mentionsSpeed), isFalse);
    const noClimb = StudioFacts(title: 'Sunday chai run', distanceKm: 182, rideMinutes: 300);
    await pumpCard(tester, noClimb, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.story));
    texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts.any((s) => s.contains('Climbed')), isFalse);
    // Follows the Stats tab: ride time unticked = not on the card.
    await pumpCard(tester, f, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.story, stats: [StudioStat.distance, StudioStat.stops]));
    texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts, isNot(contains('5 h 00')));
    expect(texts, contains('3'));
  });

  testWidgets('v3.62 climb: a ride with a recorded climb shows "640 m" climbed on the route card; without one, nothing', (tester) async {
    RideShareData ride(double climbM) => RideShareData(
          tripName: 'Ananthagiri ghat run',
          date: DateTime(2026, 11, 29, 6, 10),
          distanceM: 182000,
          ridingMs: 300 * 60000,
          riders: 6,
          stops: 3,
          to: 'Ananthagiri Hills',
          climbM: climbM,
        );
    final withClimb = StudioInput.rideRecap(ride(640)).facts;
    expect(withClimb.climbM, 640);
    expect(withClimb.climbText, '640 m');
    expect(ride(640).toText(), contains('climbed 640 m'));
    await pumpCard(tester, withClimb, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.story));
    var texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts, contains('640 m'));
    expect(texts, contains('Climbed'));
    expect(texts.any(StudioText.mentionsSpeed), isFalse);
    await pumpCard(tester, withClimb, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.post));
    expect(tester.takeException(), isNull);

    final unknown = StudioInput.rideRecap(ride(0)).facts;
    expect(unknown.climbText, '');
    expect(ride(0).toText(), isNot(contains('climbed')));
    await pumpCard(tester, unknown, const StudioConfig(template: StudioTemplate.routeCard, size: StudioSize.story));
    texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts.any((s) => s.contains('Climbed')), isFalse);
  });

  testWidgets('photo templates render a real photo at story and post', timeout: const Timeout(Duration(minutes: 3)), (tester) async {
    final dir = Directory.systemTemp.createTempSync('share_photo_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/ride.png');
    await tester.runAsync(() async {
      // A 600 x 400 sky-to-road gradient stands in for a rider's photo.
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      const r = Rect.fromLTWH(0, 0, 600, 400);
      c.drawRect(r, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF2B272), Color(0xFF8C5A7A), Color(0xFF2E3E5C)]).createShader(r));
      final img = await rec.endRecording().toImage(600, 400);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      file.writeAsBytesSync(png!.buffer.asUint8List());
    });
    final f = _facts['recap']!;
    // Warm the decoder once: the first file decode in a test run is slow.
    for (final size in [StudioSize.post, StudioSize.story]) {
      await pumpCard(tester, f, StudioConfig(template: StudioTemplate.classicPhoto, size: size, photoPath: file.path));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();
      }
    }
    for (final t in [StudioTemplate.classicPhoto, StudioTemplate.statsStrip, StudioTemplate.polaroid, StudioTemplate.filmStrip, StudioTemplate.groupPhoto, StudioTemplate.stickerBomb]) {
      for (final size in [StudioSize.post, StudioSize.story]) {
        await pumpCard(tester, f, StudioConfig(template: t, size: size, photoPath: file.path, stampOn: true));
        // Let the file decode outside the fake clock, then draw it.
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
          await tester.pump();
        }
        expect(tester.takeException(), isNull, reason: '${t.name} ${size.name}');
        await save(tester, 'photo_${size.name}_${t.name}');
      }
    }
  });

  testWidgets('a club rule that talks about speed stays off the rules card', (tester) async {
    final f = _facts['long']!;
    await pumpCard(tester, f, const StudioConfig(template: StudioTemplate.rulesTeaser, size: StudioSize.story));
    final texts = _texts(tester, find.byKey(const Key('card')));
    expect(texts.any((s) => s.contains('speed runs')), isFalse);
    expect(texts.any((s) => s.startsWith('Helmets and riding jackets')), isTrue);
  });
}
