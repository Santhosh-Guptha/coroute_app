// v3.62 polish: the level ring. Below 80 dp it shows only "L4" (the fixed 11 sp level name was scaled down to
// 7-8 sp by the FittedBox); 80 dp and up it shows the name too. TalkBack always reads the full level line. On the
// brand hero (onPrimary) the text is white in light and dark (dark onPrimary is near-black).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/domain/road_cred/road_cred_levels.dart';
import 'package:coroute_app/presentation/road_cred/road_cred_widgets.dart';

const LevelStatus _l4 = LevelStatus(n: 4, name: 'Road captain');

Future<void> _pump(WidgetTester tester, Widget child, {bool dark = false}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  addTearDown(() => AppTheme.use(AppPalette.light));
  await tester.pumpWidget(MaterialApp(theme: AppTheme.themeFor(palette), home: Scaffold(body: Center(child: child))));
}

void main() {
  for (final size in [56.0, 72.0]) {
    testWidgets('a $size dp ring shows only "L4", semantics keep the name', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, LevelRing(key: const Key('ring'), level: _l4, size: size));
      expect(find.text('L4'), findsOneWidget);
      expect(find.text('Road captain'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Level 4, Road captain')), findsOneWidget);
      handle.dispose();
    });
  }

  testWidgets('an 80 dp and larger ring shows the level name too', (tester) async {
    await _pump(tester, const Column(mainAxisSize: MainAxisSize.min, children: [LevelRing(level: _l4, size: 80), LevelRing(level: _l4, size: 112)]));
    expect(find.text('L4'), findsNWidgets(2));
    expect(find.text('Road captain'), findsNWidgets(2));
  });

  for (final dark in [false, true]) {
    testWidgets('on the hero the ring text is white (${dark ? 'dark' : 'light'})', (tester) async {
      await _pump(tester, const LevelRing(level: _l4, size: 112, onPrimary: true), dark: dark);
      expect(tester.widget<Text>(find.text('L4')).style?.color, Colors.white);
      expect(tester.widget<Text>(find.text('Road captain')).style?.color, Colors.white);
    });
  }
}
