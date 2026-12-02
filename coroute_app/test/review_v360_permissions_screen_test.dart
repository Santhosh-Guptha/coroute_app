import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/permissions_service.dart';
import 'package:coroute_app/presentation/onboarding/permissions_screen.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "enhance the permissions screen with the latest user experience"):
/// short labels, a progress line, missing items first, the disclosures untouched.
void main() {
  test('missing items come first, order kept inside each group', () {
    PermissionItem it(String k, bool g) => PermissionItem(key: k, title: k, reason: 'r', granted: g, required: true);
    final out = PermissionsScreen.missingFirst([it('a', true), it('b', false), it('c', true), it('d', false)]);
    expect(out.map((p) => p.key), ['b', 'd', 'a', 'c']);
  });

  test('short labels', () {
    expect(PermissionsScreen.neededLine(1), '1 item needed before you ride');
    expect(PermissionsScreen.neededLine(3), '3 items needed before you ride');
    expect(PermissionsScreen.progressLine(2, 5), '2 of 5 ready');
    expect(PermissionsScreen.allowAllLabel(2), 'Allow all needed (2)');
  });

  test('the background location disclosure text is unchanged (Play prominent disclosure)', () {
    final src = File('lib/data/services/permissions_service.dart').readAsStringSync();
    const disclosure = 'CoRoute collects your location to share your live position with your riding group and to send it with an '
        'SOS or crash alert, even when the app is closed or not in use. Only during an active ride. Choose "Allow all the time".';
    expect(src, contains(disclosure));
  });

  for (final p in [AppPalette.dark, AppPalette.light]) {
    for (final scale in [1.0, 2.0]) {
      final label = '${p.isLight ? 'light' : 'dark'} x$scale';
      testWidgets('rows: status chip, one short action, full reason, no overflow ($label)', (tester) async {
        AppTheme.use(p);
        addTearDown(() => AppTheme.use(AppPalette.dark));
        tester.view.physicalSize = const Size(320, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var asked = 0;
        const bg = PermissionItem(
            key: 'locationAlways',
            title: 'Location in the background',
            reason: 'CoRoute collects your location ... even when the app is closed or not in use.',
            required: true,
            granted: false);
        const svc = PermissionItem(key: 'locationService', title: 'Location (GPS)', reason: 'Turn on GPS.', required: true, granted: false);
        const ok = PermissionItem(key: 'microphone', title: 'Microphone', reason: 'For intercom.', required: false, granted: true);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.themeFor(p),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(320, 1600), textScaler: TextScaler.linear(scale), disableAnimations: true),
            child: Scaffold(
              body: ListView(children: [
                PermissionRow(item: bg, onAllow: () => asked++),
                PermissionRow(item: svc, onAllow: () {}),
                PermissionRow(item: ok, onAllow: () {}),
              ]),
            ),
          ),
        ));
        expect(tester.takeException(), isNull, reason: 'no overflow at x$scale');
        expect(find.text(PermissionsScreen.neededChip), findsNWidgets(2));
        expect(find.textContaining('even when the app is closed or not in use'), findsOneWidget);
        expect(find.text(PermissionsScreen.allowLabel), findsOneWidget);
        expect(find.text(PermissionsScreen.turnOnLabel), findsOneWidget);
        expect(find.text('For intercom.'), findsNothing, reason: 'allowed rows stay compact');
        await tester.tap(find.byKey(const ValueKey('permission_action_locationAlways')));
        expect(asked, 1);
      });
    }
  }

  testWidgets('the screen opens with the short header (no items on a test host)', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async => <String, dynamic>{});
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('coroute/safety'), null));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.darkTheme, home: const PermissionsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Permissions'), findsOneWidget);
    expect(find.text(PermissionsScreen.allSetLine), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
