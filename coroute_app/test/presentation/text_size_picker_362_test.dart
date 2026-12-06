import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/ui/design_kit.dart';
import 'package:coroute_app/data/services/text_size_store.dart';
import 'package:coroute_app/domain/ui/text_size.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/settings_v362_screens.dart';

// v3.62 QA: Text size on Appearance & language changes the app's text at once; DsListRow never squeezes its value.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TextSizeStore.shared.resetForTest();
  });

  Future<void> pump(WidgetTester tester, Widget body, {double phone = 1.0}) async {
    AppTheme.use(AppPalette.dark);
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.themeFor(AppPalette.dark),
      builder: (ctx, child) {
        final mq = MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(phone));
        return ListenableBuilder(
          listenable: TextSizeStore.shared,
          builder: (c, _) => MediaQuery(data: mq.copyWith(textScaler: TextScaler.linear(TextSizeStore.shared.choice.scaleFor(phone))), child: child!),
        );
      },
      home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [body])),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('picking Large sets 1.15x everywhere and is saved; Match my phone is the default', (tester) async {
    await pump(tester, const TextSizePicker(), phone: 1.3);
    expect(TextSizeStore.shared.choice, TextSizeChoice.phone);
    expect(MediaQuery.textScalerOf(tester.element(find.text('Text size'))).scale(1), 1.3);
    await tester.tap(find.byKey(const ValueKey('text_size_large')));
    await tester.pumpAndSettle();
    expect(TextSizeStore.shared.choice, TextSizeChoice.large);
    expect(MediaQuery.textScalerOf(tester.element(find.text('Text size'))).scale(1), 1.15);
    final p = await SharedPreferences.getInstance();
    expect(p.getString(TextSizeStore.key), 'large');
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('DsListRow: a long value goes under the label instead of a squeezed column (x$scale)', (tester) async {
      await pump(
          tester,
          const Column(children: [
            DsListRow(icon: Icons.schedule_rounded, label: 'When', value: 'Today'),
            DsListRow(icon: Icons.push_pin_rounded, label: 'Exact meet point', value: 'Shown to riders the host lets in'),
          ]),
          phone: scale);
      expect(tester.takeException(), isNull);
      final label = tester.getTopLeft(find.text('Exact meet point'));
      final value = tester.getTopLeft(find.text('Shown to riders the host lets in'));
      expect(value.dy, greaterThan(label.dy), reason: 'long value stacks under its label');
      // Short value at 1.0 stays on the same line, right side.
      if (scale == 1.0) {
        expect(tester.getTopLeft(find.text('Today')).dy, closeTo(tester.getTopLeft(find.text('When')).dy, 4));
      }
    });
  }
}
