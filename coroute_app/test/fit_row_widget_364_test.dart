// v3.64 widget tests (Flutter SDK): buttons never cut, on every phone width and text size.
// Run: flutter test test/fit_row_widget_364_test.dart
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';

const sizes = <String, Size>{
  'small 320x568': Size(320, 568),
  'display size large 340x720': Size(340, 720),
  'common 360x780': Size(360, 780),
  'S24 384x832': Size(384, 832),
  'Pixel 412x915': Size(412, 915),
  'tablet 800x1280': Size(800, 1280),
};

Future<void> pumpAt(WidgetTester tester, Widget home, Size size, {double scale = 1.0}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.themeFor(AppPalette.dark),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(AdaptiveSpec.clampTextScale(scale))),
      child: child!,
    ),
    home: home,
  ));
  await tester.pump();
}

/// True when no Text inside [finder] is cut by an ellipsis (laid out wider than it may draw).
bool noEllipsis(WidgetTester tester, Finder finder) {
  for (final e in find.descendant(of: finder, matching: find.byType(RichText)).evaluate()) {
    final r = e.renderObject as RenderParagraph;
    if (r.didExceedMaxLines) return false;
  }
  return true;
}

void main() {
  Widget detailBar() => Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: BottomActionBar(
          footer: TextButton.icon(onPressed: () {}, icon: const Icon(Icons.navigation_outlined), label: const Text('Navigate in your maps app')),
          children: [
            DsButton(key: const Key('solo'), label: 'Ride solo', icon: Icons.person_outline_rounded, tone: DsButtonTone.outline, height: 52, fontSize: 15, onPressed: () {}),
            DsButton(key: const Key('group'), label: 'Plan group ride', icon: Icons.groups_rounded, height: 52, fontSize: 15, onPressed: () {}),
          ],
        ),
      );

  for (final e in sizes.entries) {
    for (final scale in [1.0, 1.15, 1.3, 2.0]) {
      testWidgets('ride detail bar: ${e.key} @ ${scale}x: no label cut, no overflow', (tester) async {
        await pumpAt(tester, detailBar(), e.value, scale: scale);
        expect(tester.takeException(), isNull);
        expect(noEllipsis(tester, find.byKey(const Key('solo'))), isTrue, reason: 'Ride solo cut');
        expect(noEllipsis(tester, find.byKey(const Key('group'))), isTrue, reason: 'Plan group ride cut');
        // Thumb targets stay at least 48 px tall.
        expect(tester.getSize(find.byKey(const Key('group'))).height, greaterThanOrEqualTo(48));
      });
    }
  }

  testWidgets('FitRow: side by side on a wide phone, stacked on a small one', (tester) async {
    Widget row() => Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FitRow(gap: 12, children: [
              DsButton(key: const Key('a'), label: 'Decline', onPressed: () {}),
              DsButton(key: const Key('b'), label: 'Join', onPressed: () {}),
            ]),
          ),
        );
    await pumpAt(tester, row(), const Size(412, 915));
    expect(tester.getTopLeft(find.byKey(const Key('a'))).dy, tester.getTopLeft(find.byKey(const Key('b'))).dy);
    await pumpAt(tester, row(), const Size(412, 915), scale: 1.3);
    // "Decline" / "Join" are short: still side by side at 1.3x on a 412 px phone.
    expect(tester.takeException(), isNull);
    Widget long() => Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FitRow(gap: 12, children: [
              DsButton(key: const Key('a'), label: 'Dial 108 (Ambulance)', onPressed: () {}),
              DsButton(key: const Key('b'), label: 'Dial 100 (Police)', onPressed: () {}),
            ]),
          ),
        );
    await pumpAt(tester, long(), const Size(320, 568), scale: 1.3);
    expect(tester.getTopLeft(find.byKey(const Key('b'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('a'))).dy));
    expect(noEllipsis(tester, find.byKey(const Key('a'))), isTrue);
  });

  testWidgets('FitRow: equal widths and equal heights in a row', (tester) async {
    await pumpAt(
        tester,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FitRow(gap: 8, children: [
              DsButton(key: const Key('a'), label: 'A', onPressed: () {}),
              DsButton(key: const Key('b'), label: 'B', onPressed: () {}),
              DsButton(key: const Key('c'), label: 'C', onPressed: () {}),
            ]),
          ),
        ),
        const Size(412, 915));
    final wa = tester.getSize(find.byKey(const Key('a'))), wc = tester.getSize(find.byKey(const Key('c')));
    expect(wa.width, closeTo(wc.width, 0.5));
    expect(wa.height, wc.height);
  });

  testWidgets('FitRow: taps reach the right button in both layouts', (tester) async {
    var a = 0, b = 0;
    Widget w() => Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FitRow(children: [
              DsButton(key: const Key('a'), label: 'Not now', onPressed: () => a++),
              DsButton(key: const Key('b'), label: 'Rate the ride', onPressed: () => b++),
            ]),
          ),
        );
    for (final s in [const Size(412, 915), const Size(320, 568)]) {
      await pumpAt(tester, w(), s, scale: 1.3);
      await tester.tap(find.byKey(const Key('a')));
      await tester.tap(find.byKey(const Key('b')));
    }
    expect(a, 2);
    expect(b, 2);
  });

  testWidgets('DsButton grows with big text instead of cutting the label', (tester) async {
    await pumpAt(
        tester,
        Scaffold(body: SizedBox(width: 200, child: DsButton(key: const Key('d'), label: 'Send emergency SMS to the group', onPressed: () {}))),
        const Size(320, 568),
        scale: 1.3);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const Key('d'))).height, greaterThan(56));
  });

  testWidgets('BottomActionBar never covers more than ~half the screen, even at 2x text on a small phone', (tester) async {
    await pumpAt(tester, detailBar(), const Size(320, 480), scale: 2.0);
    expect(tester.takeException(), isNull);
    final bar = tester.getRect(find.byType(BottomActionBar));
    expect(bar.height, lessThanOrEqualTo(480 * 0.5 + 1));
  });
}
