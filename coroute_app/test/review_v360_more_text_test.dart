import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/presentation/rider/widgets/road_ahead_settings_card.dart';
import 'package:coroute_app/presentation/settings/private_places_card.dart';
import 'package:coroute_app/presentation/settings/road_safety_screen.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "reduce the texts, easy to see and understand"): short lines first,
/// details behind "Learn more".
void main() {
  tearDown(() => AppTheme.use(AppPalette.dark));

  for (final p in [AppPalette.dark, AppPalette.light]) {
    for (final scale in [1.0, 2.0]) {
      final label = '${p.isLight ? 'light' : 'dark'} x$scale';
      testWidgets('DsMoreText: short line, Learn more opens and closes the details ($label)', (tester) async {
        AppTheme.use(p);
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.themeFor(p),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(320, 900), textScaler: TextScaler.linear(scale), disableAnimations: true),
            child: const Scaffold(body: SingleChildScrollView(child: DsMoreText('Short line.', more: 'The long details.'))),
          ),
        ));
        expect(find.text('Short line.'), findsOneWidget);
        expect(find.text('The long details.'), findsNothing);
        await tester.tap(find.text(DsMoreText.moreLabel));
        await tester.pumpAndSettle();
        expect(find.text('The long details.'), findsOneWidget);
        expect(find.text(DsMoreText.lessLabel), findsOneWidget);
        await tester.tap(find.text(DsMoreText.lessLabel));
        await tester.pumpAndSettle();
        expect(find.text('The long details.'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('the shortened lines stay short', () {
    for (final t in [
      RoadAheadSettingsCard.alwaysOnLine,
      RoadAheadSettingsCard.estimatedShort,
      PrivatePlacesCard.explain,
      RoadSafetyScreen.consentShort,
      RoadSafetyScreen.deleteNote,
    ]) {
      expect(t.length, lessThanOrEqualTo(120), reason: t);
    }
  });

  test('the safety promises are still said in the short lines', () {
    expect(PrivatePlacesCard.explain, contains('In an emergency it is always shared'));
    expect(RoadSafetyScreen.consentShort, contains('Never your route'));
    expect(RoadSafetyScreen.advisoryNote, contains('SOS, crash detection, check-ins'));
  });
}
