// v3.64 the owner's screenshot screen (Explore > a place) at every phone width and text size (Flutter SDK).
// Run: flutter test test/ride_detail_layout_364_test.dart
// Without a network the map tiles stay blank; the layout is what is checked.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/domain/explore/destinations.dart';
import 'package:coroute_app/presentation/explore/ride_detail_screen.dart';

const place = Destination(id: 'magadi', name: 'Magadi and Savandurga loop', region: 'Ramanagara', lat: 12.96, lng: 77.22, description: 'A morning loop.');

Future<void> pumpAt(WidgetTester tester, Size size, double scale) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 32, bottom: 24); // status bar and gesture bar
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.themeFor(AppPalette.light),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(AdaptiveSpec.clampTextScale(scale))),
      child: child!,
    ),
    home: const RideDetailScreen(ranked: RankedDestination(place, 1, 48, null)),
  ));
  await tester.pump(const Duration(milliseconds: 100));
}

bool cut(WidgetTester tester, Finder f) =>
    find.descendant(of: f, matching: find.byType(RichText)).evaluate().any((e) => (e.renderObject as RenderParagraph).didExceedMaxLines);

void main() {
  const sizes = [Size(320, 640), Size(360, 780), Size(384, 832), Size(412, 915)];
  for (final s in sizes) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('ride detail ${s.width.toInt()}x${s.height.toInt()} @ ${scale}x: buttons whole, header protects the status bar', (tester) async {
        await pumpAt(tester, s, scale);
        expect(tester.takeException(), isNull);
        expect(cut(tester, find.byKey(const Key('detail_solo'))), isFalse, reason: 'Ride solo cut');
        expect(cut(tester, find.byKey(const Key('detail_group'))), isFalse, reason: 'Plan group ride cut');
        expect(find.byKey(const Key('detail_navigate')), findsOneWidget);
        expect(find.byKey(const Key('detail_use_location')), findsOneWidget, reason: 'no position: offer to use it');

        // Scroll to the end: the pinned bar stays, and no page text sits under the status bar.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byType(FlexibleSpaceBar));
        expect(bar.top, 0);
        expect(bar.bottom, greaterThanOrEqualTo(32 + kToolbarHeight - 1), reason: 'the bar covers the status bar');
      });
    }
  }
}
