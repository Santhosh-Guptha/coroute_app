// v3.62 QA (on-device QA5): Find anything
//  #12 "Share card" opened a Features guide page: with the redesign on it is an action that opens the share studio
//      of the last ride (listed once);
//  #13 Back needed 2-3 taps: one Back (button or system) leaves, also with a query typed.
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/presentation/finding/find_anything_catalog.dart';
import 'package:coroute_app/presentation/finding/find_anything_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/new_screens_off.dart';

FeatureFlagsService _flags({required bool redesign}) => FeatureFlagsService(ApiClient(), autoStart: false)
  ..applyPayload({'flags': {...newScreensOff, FeatureFlagsService.redesignV362Flag: redesign}, 'updatedAt': 1}, persist: false);

Future<void> _openFind(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(key: const Key('go'), onPressed: () => FindAnythingScreen.open(context), child: const Text('home')),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('go')));
  await tester.pumpAndSettle();
  expect(find.byType(FindAnythingScreen), findsOneWidget);
  await tester.enterText(find.byKey(const Key('find_anything_input')), 'crash');
  await tester.pump();
}

void main() {
  test('#12 with the redesign on, "Share card" is one action that opens the share studio', () {
    final on = FindAnythingCatalog.build(flags: _flags(redesign: true)).where((e) => e.title == 'Share card').toList();
    expect(on, hasLength(1));
    expect(on.single.id, 'action:share_card');
    expect(on.single.target.screenId, 'share_card');
    expect(on.single.keywords, contains('share studio'));
    final off = FindAnythingCatalog.build(flags: _flags(redesign: false)).where((e) => e.title == 'Share card').toList();
    expect(off.single.id, 'feature:share_card', reason: 'redesign off: the guide entry as before');
  });

  testWidgets('#13 one tap on Back leaves Find anything with a query typed', (tester) async {
    await _openFind(tester);
    await tester.tap(find.byKey(const Key('find_back')));
    await tester.pumpAndSettle();
    expect(find.byType(FindAnythingScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('#13 one system Back leaves Find anything with a query typed', (tester) async {
    await _openFind(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FindAnythingScreen), findsNothing);
  });

  testWidgets('#13 the clear button clears the query and stays', (tester) async {
    await _openFind(tester);
    await tester.tap(find.byKey(const Key('find_anything_clear')));
    await tester.pump();
    expect(find.byType(FindAnythingScreen), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('find_anything_input'))).controller!.text, isEmpty);
  });
}
