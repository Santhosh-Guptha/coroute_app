import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coroute_app/data/services/lock_screen_cockpit_service.dart';
import 'package:coroute_app/data/services/ride_notification_service.dart';
import 'package:coroute_app/data/services/ride_window_native.dart';
import 'package:coroute_app/domain/auth/session_policy.dart';
import 'package:coroute_app/domain/tracking/screen_awake_policy.dart';
import 'package:coroute_app/presentation/safety/sos_hold_screen.dart';
import 'package:coroute_app/presentation/security/locked_cockpit_gate.dart';
import 'package:coroute_app/presentation/widgets/emergency_sos_sheet.dart';

class _WakeAwareRideWindow implements RideWindowPort, RideWindowScreenWakeSource {
  bool over = false;
  bool locked = true;
  int thermal = 0;
  void Function(bool)? onKeyguard;
  void Function(int)? onThermal;
  void Function()? wakeHandler;

  @override
  Future<void> setCockpitOverKeyguard(bool on) async => over = on;

  @override
  Future<bool> keyguardLocked() async => locked;

  @override
  Future<KeyguardUnlock> requestUnlock() async => KeyguardUnlock.cancelled;

  @override
  Future<int> thermalStatus() async => thermal;

  @override
  void listen({required void Function(bool locked) onKeyguard, required void Function(int status) onThermal}) {
    this.onKeyguard = onKeyguard;
    this.onThermal = onThermal;
  }

  @override
  void onWake(void Function()? handler) => wakeHandler = handler;
}

class _FakeCockpit extends StatefulWidget {
  const _FakeCockpit();

  @override
  State<_FakeCockpit> createState() => _FakeCockpitState();
}

class _FakeCockpitState extends State<_FakeCockpit> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<LockScreenCockpitService>().setCockpit(route: ModalRoute.of(context), visible: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const Key('open_sos_hold'),
              onPressed: () async {
                final send = await SosHoldScreen.show(context);
                if (!send || !context.mounted) return;
                await EmergencySosSheet.show(context, lat: 12.93, lng: 77.68, overLockScreen: true);
              },
              child: const Text('Hold SOS'),
            ),
            TextButton(
              key: const Key('open_private_route'),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Private settings'))),
                );
              },
              child: const Text('Settings'),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  const t0 = 1700000000000;

  group('ScreenAwakePolicy lock-screen timeout override', () {
    test('lockedOnKeyguard wake or tap overrides parked/stopped sleep for 30 s then releases safely', () {
      // Parked > 6 min, normally returns keepOn: false.
      final unlockedParked = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: t0 + 6 * 60000,
        lastTouchMs: t0 + 6 * 60000 - 1000,
        parkedSinceMs: t0,
        batteryPercent: 80,
        charging: false,
        keepOnMode: KeepScreenOnMode.whileMoving,
      );
      expect(unlockedParked.keepOn, isFalse);
      expect(unlockedParked.reason, ScreenAwakeReason.parked);

      // Single tap or screen wake over lock screen grants 30 s full-brightness wake window.
      final wakeAt = t0 + 6 * 60000;
      final awake = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: wakeAt + 15000,
        lastTouchMs: wakeAt,
        parkedSinceMs: t0,
        batteryPercent: 80,
        charging: false,
        keepOnMode: KeepScreenOnMode.whileMoving,
        lockedOnKeyguard: true,
      );
      expect(awake.keepOn, isTrue);
      expect(awake.dim, isFalse);
      expect(awake.display, RideDisplay.full);

      // Schedules transition at wakeAt + 30s instead of expired parked timestamp.
      expect(
        ScreenAwakePolicy.nextChangeAt(
          current: awake,
          nowMs: wakeAt + 15000,
          lastTouchMs: wakeAt,
          parkedSinceMs: t0,
          keepOnMode: KeepScreenOnMode.whileMoving,
          lockedOnKeyguard: true,
        ),
        wakeAt + ScreenAwakePolicy.dimAfter.inMilliseconds,
      );

      // After 30 s without further taps, stops holding wakelock so phone returns to sleep cleanly.
      final expired = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: wakeAt + ScreenAwakePolicy.dimAfter.inMilliseconds,
        lastTouchMs: wakeAt,
        parkedSinceMs: t0,
        batteryPercent: 80,
        charging: false,
        keepOnMode: KeepScreenOnMode.whileMoving,
        lockedOnKeyguard: true,
      );
      expect(expired.keepOn, isFalse);
      expect(expired.reason, ScreenAwakeReason.parked);
    });

    test('whileMoving stopped grace and low-battery / thermal critical safety remain enforced', () {
      final wakeAt = t0 + 3 * 60000;
      final stoppedWake = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: wakeAt + 5000,
        lastTouchMs: wakeAt,
        parkedSinceMs: t0,
        batteryPercent: 75,
        charging: false,
        keepOnMode: KeepScreenOnMode.whileMoving,
        lockedOnKeyguard: true,
      );
      expect(stoppedWake.keepOn, isTrue);

      final lowBattery = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: wakeAt + 5000,
        lastTouchMs: wakeAt,
        parkedSinceMs: t0,
        batteryPercent: 10,
        charging: false,
        keepOnMode: KeepScreenOnMode.whileMoving,
        lockedOnKeyguard: true,
      );
      expect(lowBattery.keepOn, isFalse);
      expect(lowBattery.reason, ScreenAwakeReason.lowBattery);

      final tooHot = ScreenAwakePolicy.decide(
        riding: true,
        foreground: true,
        userKeepOn: true,
        nowMs: wakeAt + 5000,
        lastTouchMs: wakeAt,
        parkedSinceMs: t0,
        batteryPercent: 80,
        charging: false,
        thermalStatus: ScreenAwakePolicy.thermalCritical,
        lockedOnKeyguard: true,
      );
      expect(tooHot.keepOn, isFalse);
      expect(tooHot.reason, ScreenAwakeReason.tooHot);
    });
  });

  group('LockScreenCockpitService wake signal', () {
    test('updates lastWakeMs and notifies listeners on native wake event', () async {
      var now = 5000;
      final port = _WakeAwareRideWindow();
      final svc = LockScreenCockpitService(
        port: port,
        ride: () => const RideSafetyState(inConvoy: true),
        signedIn: () => true,
        settingOn: () => true,
        clock: () => now,
      );
      await svc.start();
      var notifications = 0;
      svc.addListener(() => notifications++);

      expect(svc.lastWakeMs, 0);
      now = 12345;
      port.wakeHandler?.call();
      expect(svc.lastWakeMs, 12345);
      expect(notifications, 1);

      svc.dispose();
      expect(port.wakeHandler, isNull);
    });
  });

  group('SOS lock-screen continuity and LockedShield guard', () {
    testWidgets('EmergencySosSheet opens over locked cockpit without triggering LockedShield and preserves alarmWindow',
        (tester) async {
      final alarmCalls = <bool>[];
      const safetyChannel = MethodChannel('coroute/safety');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        safetyChannel,
        (call) async {
          if (call.method == 'alarmWindow') {
            alarmCalls.add((call.arguments as Map)['on'] == true);
          }
          return null;
        },
      );
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(safetyChannel, null));

      final port = _WakeAwareRideWindow()..locked = true;
      final svc = LockScreenCockpitService(
        port: port,
        ride: () => const RideSafetyState(inConvoy: true),
        signedIn: () => true,
        settingOn: () => true,
      );
      await svc.start();
      addTearDown(svc.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<LockScreenCockpitService>.value(
          value: svc,
          child: MaterialApp(
            navigatorObservers: [svc.guard],
            builder: (_, child) => LockedCockpitGate(child: child ?? const SizedBox.shrink()),
            home: const _FakeCockpit(),
          ),
        ),
      );
      await tester.pump();
      expect(svc.locked, isTrue);

      // Push EmergencySosSheet directly over locked cockpit: routeEmergencySos is allowed, never shielded.
      final ctx = tester.element(find.byType(_FakeCockpit));
      final sheetFuture = EmergencySosSheet.show(ctx, lat: 12.93, lng: 77.68, overLockScreen: true);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('locked_cockpit_shield')), findsNothing);
      expect(find.text('Emergency help'), findsOneWidget);
      expect(alarmCalls, [true]);

      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();
      await sheetFuture;
      expect(alarmCalls, [true, false]);

      // Private route pushed unexpectedly while locked STILL triggers LockedShield.
      Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Private settings'))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locked_cockpit_shield')), findsOneWidget);
    });

    testWidgets('SosHoldScreen keeps alarmWindow on when confirmed and clears it when cancelled', (tester) async {
      final alarmCalls = <bool>[];
      const safetyChannel = MethodChannel('coroute/safety');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        safetyChannel,
        (call) async {
          if (call.method == 'alarmWindow') {
            alarmCalls.add((call.arguments as Map)['on'] == true);
          }
          return null;
        },
      );
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(safetyChannel, null));

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );

      // Cancel flow clears alarmWindow(false).
      final cancelFuture = SosHoldScreen.show(rootCtx);
      await tester.pumpAndSettle();
      Navigator.of(rootCtx, rootNavigator: true).pop(false);
      await tester.pumpAndSettle();
      expect(await cancelFuture, isFalse);
      expect(alarmCalls, [false]);

      alarmCalls.clear();

      // Send flow preserves alarmWindow for hand-off to EmergencySosSheet.
      final sendFuture = SosHoldScreen.show(rootCtx);
      await tester.pumpAndSettle();
      Navigator.of(rootCtx, rootNavigator: true).pop(true);
      await tester.pumpAndSettle();
      expect(await sendFuture, isTrue);
      expect(alarmCalls, isEmpty);
    });

    test('RideNotifAction maps notification content tap and SOS action cleanly', () {
      expect(RideNotifAction.fromMap(const {'action': 'MAP'}), const RideNotifAction(RideNotifActionKind.openMap));
      expect(RideNotifAction.fromMap(const {'action': 'SOS'}), const RideNotifAction(RideNotifActionKind.sos));
      expect(RideNotifAction.fromMap(const {'action': 'TALK'}), const RideNotifAction(RideNotifActionKind.talk));
    });
  });
}
