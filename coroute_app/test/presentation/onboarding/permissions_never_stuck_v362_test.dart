// v3.62 permissions QA fix (emulator, Android 15/16 image): a row stayed on "Asking..." after the notification
// dialog was answered or denied, or when no dialog showed (already decided, denied for good, suppressed); only
// `pm grant` and reopening the screen fixed it. These tests drive the screen with an ask that never answers (the
// orphaned plugin future) and check that every ask ends, the status is read again on resume, and a blocked item offers
// "Open settings".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/permissions_service.dart';
import 'package:coroute_app/presentation/onboarding/permissions_screen.dart';

const _notifKey = ValueKey('permission_action_notification');

class _Phone {
  final Map<String, bool> granted = {'notification': false, 'location': true};
  final Set<String> blocked = {};
  final List<String> asked = [];
  final List<String> settingsOpened = [];

  /// The plugin future: never answers (orphaned) unless [answer] is set.
  bool? answer;

  /// The phone's Location switch is off (a settings-page item: "Turn on").
  bool locationSwitchOff = false;

  Future<List<PermissionItem>> status() async => [
        if (locationSwitchOff)
          const PermissionItem(key: 'locationService', title: 'Device Location switch', reason: 'Turn on Location.', required: true, granted: false),
        PermissionItem(key: 'location', title: 'Location while using the app', reason: 'r', required: true, granted: granted['location']!),
        PermissionItem(
          key: 'notification',
          title: 'Notifications',
          reason: 'Required to keep background ride tracking alive.',
          required: true,
          granted: granted['notification']!,
          blocked: blocked.contains('notification'),
        ),
      ];

  Future<bool> request(String key) {
    asked.add(key);
    final a = answer;
    return a == null ? Completer<bool>().future : Future.value(a);
  }

  Future<void> openSettings(String key) async => settingsOpened.add(key);
}

Future<void> _mockSafetyChannel(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(const MethodChannel('coroute/safety'), (call) async => <String, dynamic>{});
  addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('coroute/safety'), null));
}

/// The gate (the list layout) pushed over a home page, so it can pop with its result.
Future<List<bool?>> _openGate(WidgetTester tester, _Phone phone) async {
  await _mockSafetyChannel(tester);
  tester.view.physicalSize = const Size(400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final results = <bool?>[];
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.darkTheme,
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: ElevatedButton(
            key: const Key('go'),
            onPressed: () async => results.add(await Navigator.push<bool>(
              ctx,
              MaterialPageRoute(
                builder: (_) => PermissionsScreen(gate: true, loadStatus: phone.status, requestPermission: phone.request, openSettings: phone.openSettings),
              ),
            )),
            child: const Text('go'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('go')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return results;
}

String _label(WidgetTester tester) {
  final texts = find.descendant(of: find.byKey(_notifKey), matching: find.byType(Text));
  return tester.widgetList<Text>(texts).map((t) => t.data ?? '').join();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 61));
}

void main() {
  testWidgets('no dialog shows and the plugin never answers: "Asking..." ends, the row offers Open settings', (tester) async {
    final phone = _Phone();
    await _openGate(tester, phone);
    expect(_label(tester), PermissionsScreen.allowLabel);

    await tester.tap(find.byKey(_notifKey));
    await tester.pump();
    expect(_label(tester), PermissionsScreen.askingLabel);
    expect(phone.asked, ['notification']);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_label(tester), PermissionsScreen.openSettingsLabel, reason: 'never left spinning');

    await tester.tap(find.byKey(_notifKey));
    await tester.pump(const Duration(milliseconds: 300));
    expect(phone.settingsOpened, ['notification']);
    expect(phone.asked, ['notification'], reason: 'a blocked row opens the settings page, it does not ask again');
    await _close(tester);
  });

  testWidgets('the dialog shows, the rider answers, the plugin never answers: ends on return and reads the status', (tester) async {
    final phone = _Phone();
    final popped = await _openGate(tester, phone);
    await tester.tap(find.byKey(_notifKey));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); // the system dialog is in front
    await tester.pump(const Duration(seconds: 10));
    expect(_label(tester), PermissionsScreen.askingLabel, reason: 'still in the dialog');

    phone.granted['notification'] = true; // the rider tapped Allow (or `pm grant`)
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    expect(popped, [true], reason: 'every needed item on: the gate lets the rider continue');
    await _close(tester);
  });

  testWidgets('the rider says no in the dialog: no Open settings yet, Allow again', (tester) async {
    final phone = _Phone();
    await _openGate(tester, phone);
    await tester.tap(find.byKey(_notifKey));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_label(tester), PermissionsScreen.allowLabel);
    await _close(tester);
  });

  testWidgets('denied for good (the plugin says no at once, the status says blocked): Open settings', (tester) async {
    final phone = _Phone()..answer = false;
    await _openGate(tester, phone);
    phone.blocked.add('notification');
    await tester.tap(find.byKey(_notifKey));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_label(tester), PermissionsScreen.openSettingsLabel);
    await _close(tester);
  });

  testWidgets('a status read that hangs never keeps the row spinning', (tester) async {
    final phone = _Phone()..answer = false;
    var hang = false;
    await _mockSafetyChannel(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: PermissionsScreen(
        gate: true,
        loadStatus: () => hang ? Completer<List<PermissionItem>>().future : phone.status(),
        requestPermission: phone.request,
        openSettings: phone.openSettings,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    hang = true;
    await tester.tap(find.byKey(_notifKey));
    await tester.pump();
    expect(_label(tester), PermissionsScreen.askingLabel);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_label(tester), isNot(PermissionsScreen.askingLabel));
    await _close(tester);
  });

  testWidgets('Allow all needed: each hanging ask ends; the button comes back', (tester) async {
    final phone = _Phone();
    phone.granted['location'] = false;
    await _openGate(tester, phone);
    await tester.tap(find.text(PermissionsScreen.allowAllLabel(2)));
    await tester.pump();
    expect(find.text(PermissionsScreen.askingLabel), findsWidgets);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(phone.asked, ['location', 'notification']);
    expect(find.text(PermissionsScreen.askingLabel), findsNothing);
    await _close(tester);
  });

  testWidgets('a settings-page item answers at once (before Android pauses the app): never marked blocked', (tester) async {
    final phone = _Phone()
      ..answer = false
      ..locationSwitchOff = true
      ..granted['notification'] = true;
    await _openGate(tester, phone);
    const key = ValueKey('permission_action_locationService');
    String label() => tester.widgetList<Text>(find.descendant(of: find.byKey(key), matching: find.byType(Text))).map((t) => t.data ?? '').join();
    expect(label(), PermissionsScreen.turnOnLabel);
    await tester.tap(find.byKey(key));
    await tester.pump(const Duration(seconds: 4));
    expect(label(), PermissionsScreen.turnOnLabel, reason: 'still "Turn on", not "Open settings"');

    // Allow all needed asks for it again on each tap (a blocked item would be skipped).
    await tester.tap(find.text(PermissionsScreen.allowAllLabel(1)));
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text(PermissionsScreen.allowAllLabel(1)));
    await tester.pump(const Duration(seconds: 4));
    expect(phone.asked, ['locationService', 'locationService', 'locationService']);
    expect(phone.settingsOpened, isEmpty);
    await _close(tester);
  });

  group('v3.62 step page', () {
    testWidgets('turned on in Settings after "not allowed yet": the step moves on by itself on return', (tester) async {
      final phone = _Phone()..answer = false;
      phone.granted['location'] = false;
      await _mockSafetyChannel(tester);
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme,
        home: PermissionsScreen(loadStatus: phone.status, requestPermission: phone.request, openSettings: phone.openSettings),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('perm_v362_start')));
      await tester.pump();
      expect(find.byKey(const ValueKey('perm_v362_step_location')), findsOneWidget);

      // Android shows the dialog, the rider says no.
      await tester.tap(find.byKey(const ValueKey('permission_action_location')));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('perm_v362_denied')), findsOneWidget);
      expect(find.text(PermissionsScreen.askingLabel), findsNothing);

      await tester.tap(find.byKey(const Key('perm_v362_open_settings')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(phone.settingsOpened, ['location']);

      phone.granted['location'] = true; // turned on in Settings
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('perm_v362_step_notification')), findsOneWidget);
      await _close(tester);
    });
  });
}
