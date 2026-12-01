import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show DartPluginRegistrant;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart' as fln;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/diag/diag_log.dart';
import '../../domain/tracking/fix_gate.dart';
import '../../domain/tracking/tracking_watchdog.dart';
import '../../core/constants/safety_constants.dart';
import 'ride_keep_alive.dart';
import '../../core/constants/ride_notification_constants.dart';

/// Keeps CoRoute alive while a convoy is active and the phone is in a pocket or
/// mounted with the screen locked.
///
/// Android stops background GPS, microphone and network for apps that are not
/// visible unless they run a *foreground service*. This class runs one service
/// (type location, plus microphone only when the rider allowed the microphone:
/// Android 14+ refuses a microphone-type service without that permission, which
/// would leave the rider with no background location at all) with a persistent notification
/// that shows the convoy name and offers two actions riders can use without
/// unlocking the phone: SOS and Leave ride. Neither acts by itself (3.16): SOS
/// opens the hold-to-send screen and Leave ride opens a confirm in the app
/// (ConvoyService only flags `leaveRequestedFromNotification`). The Dart code of
/// the app keeps running in the main isolate; the service's own isolate only
/// forwards button taps.
///
/// 3.15: during a ride RideNotificationService replaces this plain notification
/// in place with the big ride notification (same id [NotifConstants.serviceNotificationId],
/// same channel [NotifConstants.channelId]). While it is shown ([richActive]) nothing here
/// re-posts the plain one; when it is given up, the last plain text is posted again.
class BackgroundService {
  BackgroundService._();

  static const int _serviceId = NotifConstants.serviceNotificationId;
  static const String buttonSos = 'sos';
  static const String buttonLeave = 'leave';
  static bool _initialised = false;
  static bool _runningWithMic = false;
  static String _convoyName = '';
  static int _riderCount = 0;

  static bool _richActive = false;
  static String? _plainTitle;
  static String? _plainText;

  /// The big ride notification currently replaces the plain one. While true,
  /// [updateStatus] and a repeated [start] do not touch the notification.
  static bool get richActive => _richActive;

  /// 3.55: a microphone consumer may need capture during this ride (siren alerts on, or
  /// the intercom allowed). Set in main.dart; null = no. With it true and RECORD_AUDIO already
  /// granted, [start] starts the service as location|microphone at once (Android 14 needs the
  /// type at start; adding it later means a stop and restart, see [ensureMicrophoneType]).
  static bool Function()? micMayBeNeeded;

  /// 3.55: the running service has the microphone type (capture keeps working with the screen
  /// off on Android). False when no service runs or it runs as location only.
  static bool get runningWithMic => _runningWithMic;

  /// v3.57.4 tracking watchdog (lib/domain/tracking/tracking_watchdog.dart): the beat the app sends to the
  /// service isolate every 15 s while the service runs. Set in main.dart; null = "live ride, GPS not judged".
  /// When beats stop (the app's screen engine was closed) or a beat reports location off / permission lost /
  /// no GPS while moving, the service isolate changes the ride notification and rings on this phone.
  static TrackingBeat Function()? trackingBeat;
  static Timer? _beatTimer;

  static void _startBeats() {
    _beatTimer?.cancel();
    _sendBeat();
    _beatTimer = Timer.periodic(const Duration(milliseconds: TrackingWatchdog.beatEveryMs), (_) => _sendBeat());
  }

  static void _stopBeats() {
    _beatTimer?.cancel();
    _beatTimer = null;
  }

  static void _sendBeat() {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      TrackingBeat beat;
      try {
        beat = trackingBeat?.call() ?? TrackingBeat(atMs: now);
      } catch (_) {
        beat = TrackingBeat(atMs: now);
      }
      FlutterForegroundTask.sendDataToTask(beat.toWire());
    } catch (_) {
      // Never in the way of the ride.
    }
  }

  /// Called after every successful [start] of the service (first start and the
  /// microphone restart), so the big ride notification can be posted again at once.
  static VoidCallback? onServiceStarted;

  /// Set by RideNotificationService only. Switching off posts the last plain
  /// status again (the big notification would otherwise stay until the next change).
  static Future<void> setRichActive(bool value) async {
    if (_richActive == value) return;
    _richActive = value;
    if (value) return;
    final title = _plainTitle, text = _plainText;
    if (title == null || text == null) return;
    await updateStatus(title: title, text: text);
  }

  @visibleForTesting
  static void debugReset() {
    _richActive = false;
    _plainTitle = null;
    _plainText = null;
    onServiceStarted = null;
  }

  /// The last plain title and text asked for (shown again when the big notification is given up).
  @visibleForTesting
  static ({String? title, String? text}) get lastPlain => (title: _plainTitle, text: _plainText);

  /// Whether the foreground service runs (false off Android/iOS or on any error).
  static Future<bool> isRunning() async {
    if (!_isAndroidOrIos) return false;
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  static void _notifyStarted() {
    final cb = onServiceStarted;
    if (cb == null) return;
    try {
      cb();
    } catch (e) {
      debugPrint('ride notification restart note: $e');
    }
  }

  /// Service types for this phone. Location always; microphone only when explicitly active.
  /// (dataSync is not used: location already keeps the connection alive, and Android 15
  /// limits dataSync services to 6 hours a day.)
  @visibleForTesting
  static List<ForegroundServiceTypes> serviceTypesFor({bool micActive = false, bool? micGranted}) {
    final active = micGranted ?? micActive;
    return [
      ForegroundServiceTypes.location,
      if (active) ForegroundServiceTypes.microphone,
    ];
  }

  static Future<bool> _micGranted() async {
    try {
      return await Permission.microphone.isGranted;
    } catch (_) {
      return false;
    }
  }

  static bool _safeCall(bool Function()? f) {
    try {
      return f?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The app is visible (resumed / inactive). Before the first frame the state is null: main()
  /// runs with the app in front, so that counts as in front.
  static bool _appInFront() {
    try {
      final s = WidgetsBinding.instance.lifecycleState;
      return s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    } catch (_) {
      return false;
    }
  }

  /// Must be called once in main() before runApp (sets up the isolate port).
  static void initCommunicationPort() {
    if (!_isAndroidOrIos) return;
    FlutterForegroundTask.initCommunicationPort();
  }

  /// v3.58: the helmet small icon (one colour) instead of the launcher icon. The manifest meta-data
  /// below points at @drawable/ic_stat_coroute.
  static const NotificationIcon rideNotificationIcon =
      NotificationIcon(metaDataName: 'space.devmonks.coroute_app.NOTIFICATION_ICON');

  static bool get _isAndroidOrIos => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static void _ensureInit() {
    if (_initialised || !_isAndroidOrIos) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'coroute_convoy',
        channelName: 'Active convoy',
        channelDescription: 'Shown while CoRoute shares your position and keeps the intercom open for your convoy.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
        showWhen: false,
        visibility: NotificationVisibility.VISIBILITY_PUBLIC,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        // A periodic tick keeps the service classed as active and prevents OS throttling.
        eventAction: ForegroundTaskEventAction.repeat(10000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    _initialised = true;
  }

  /// Starts (or updates) the persistent service for the given convoy.
  static Future<bool> start({required String convoyName, required int riderCount, bool micActive = false}) async {
    if (!_isAndroidOrIos) return false;
    _ensureInit();
    _convoyName = convoyName;
    _riderCount = riderCount;
    final text = '$riderCount rider${riderCount == 1 ? '' : 's'} connected. Position sharing is active.';
    _plainTitle = 'Convoy: $convoyName';
    _plainText = text;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        if (_beatTimer == null) _startBeats(); // a restored ride: the service outlived the app's engine
        RideKeepAlive.set(true).ignore();
        // The big ride notification is showing: re-posting the plain one would replace it.
        if (_richActive) return true;
        final r = await FlutterForegroundTask.updateService(
          notificationTitle: 'Convoy: $convoyName',
          notificationText: text,
          notificationIcon: rideNotificationIcon,
        );
        return r is ServiceRequestSuccess;
      }
      // 3.55: microphone type from the first start when a mic consumer may be needed and the
      // permission is ALREADY granted (only checked, never requested here), and only with the app
      // in front: Android 14 refuses a microphone-type start from the background (the ride service
      // would then not start at all). A background start stays location only; RideMicHub adds the
      // type on the next resume (ensureMicrophoneType).
      final withMic = Platform.isAndroid &&
          (micActive || _safeCall(micMayBeNeeded)) &&
          _appInFront() &&
          await _micGranted();
      final r = await FlutterForegroundTask.startService(
        serviceId: _serviceId,
        serviceTypes: Platform.isAndroid ? serviceTypesFor(micActive: withMic) : null,
        notificationTitle: 'Convoy: $convoyName',
        notificationText: text,
        notificationIcon: rideNotificationIcon,
        notificationButtons: const [
          NotificationButton(id: buttonSos, text: 'SOS'),
          NotificationButton(id: buttonLeave, text: 'Leave ride'),
        ],
        callback: coRouteForegroundCallback,
      );
      if (r is ServiceRequestFailure) {
        debugPrint('Foreground service start failed: ${r.error}');
        // v3.64 field fix (members' positions stopped in the background): a refused start used to be silent and
        // was never tried again, so the ride ran only while the app was on screen. Now it is logged and retried
        // the next time the app comes to the front (Android lets a location service start from the front).
        DiagLog.warn(DiagCat.lifecycle, 'fgs_start_failed', {'err': '${r.error}'.split(':').first, 'front': _appInFront(), 'mic': withMic});
        _retryOnResume();
      }
      if (r is ServiceRequestSuccess) {
        _runningWithMic = withMic;
        _ResumeRetry.cancel();
        _startBeats();
        RideKeepAlive.set(true).ignore(); // v3.57.4: the engine outlives the screen while the ride service runs (native patch)
        DiagLog.info(DiagCat.lifecycle, 'fgs_started', {'mic': withMic, 'front': _appInFront()});
        // The plugin posted its plain notification: the big one goes back up at once.
        _notifyStarted();
      }
      return r is ServiceRequestSuccess;
    } catch (e) {
      debugPrint('Foreground service note: $e');
      DiagLog.warn(DiagCat.lifecycle, 'fgs_start_error', {'err': e.runtimeType.toString()});
      _retryOnResume();
      return false;
    }
  }

  /// v3.64: the ride's service could not start (e.g. Android refused it from the background): try again once the
  /// app is in front. [stop] cancels it (the ride ended).
  static void _retryOnResume() {
    if (!_isAndroidOrIos) return;
    _ResumeRetry.arm(() => start(convoyName: _convoyName, riderCount: _riderCount));
  }

  /// The rider allowed the microphone during a ride: restart the service once with the
  /// microphone type, so the intercom also works with the screen off. Does nothing when
  /// the running service already has it, or when no service runs.
  static Future<void> ensureMicrophoneType() async {
    if (kIsWeb || !Platform.isAndroid || _runningWithMic) return;
    if (!_appInFront()) return; // 3.55: never restart into a mic type from the background
    try {
      if (!await FlutterForegroundTask.isRunningService) return;
      if (!await _micGranted()) return;
      await FlutterForegroundTask.stopService();
      final ok = await start(convoyName: _convoyName, riderCount: _riderCount, micActive: true);
      // v3.64 field fix: the restart with the microphone type could fail and leave the ride with NO service
      // (positions stop with the screen off). Fall back to a location-only service at once.
      if (!ok && !await FlutterForegroundTask.isRunningService) {
        DiagLog.warn(DiagCat.lifecycle, 'fgs_mic_restart_failed');
        await start(convoyName: _convoyName, riderCount: _riderCount);
      }
    } catch (e) {
      debugPrint('Foreground service mic note: $e');
      try {
        if (!await FlutterForegroundTask.isRunningService) await start(convoyName: _convoyName, riderCount: _riderCount);
      } catch (_) {}
    }
  }

  /// Replaces the notification's title and text in place (no sound, no new
  /// notification). The first line of [text] is what the collapsed
  /// notification shows; the expanded one shows every line.
  static Future<void> updateStatus({required String title, required String text}) async {
    if (!_isAndroidOrIos) return;
    _plainTitle = title;
    _plainText = text;
    // The big ride notification replaces this one; updating would put the plain one back.
    if (_richActive) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text, notificationIcon: rideNotificationIcon);
      }
    } catch (e) {
      debugPrint('Foreground service update note: $e');
    }
  }

  static Future<void> stop() async {
    if (!_isAndroidOrIos) return;
    _ResumeRetry.cancel();
    _stopBeats();
    RideKeepAlive.set(false).ignore();
    try {
      if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
      _runningWithMic = false;
      // The service removes its notification (ours too: same id).
      _richActive = false;
    } catch (e) {
      debugPrint('Foreground service stop note: $e');
    }
  }

  /// v3.57.4: another owner of the ride service besides a group ride (the offline solo ride). Set in main.dart.
  static bool Function()? otherOwnerActive;

  /// The app started and found NO live ride, but the ride service of an earlier run may still be up (the ride
  /// ended while the app's screen engine was closed). Its notification would say "Position sharing is active"
  /// for ever. Stopped here unless an offline solo ride owns the service.
  static Future<void> stopOrphan() async {
    if (!_isAndroidOrIos) return;
    try {
      if (_safeCall(otherOwnerActive)) return;
      _ResumeRetry.cancel();
      _stopBeats();
      RideKeepAlive.set(false).ignore();
      if (!await FlutterForegroundTask.isRunningService) return;
      DiagLog.warn(DiagCat.lifecycle, 'fgs_orphan_stopped');
      await stop();
    } catch (_) {}
  }

  /// Sends the app to the background without closing it (Android back during a ride), so the
  /// ride keeps running in the main isolate exactly as when the rider presses Home.
  static void minimizeApp() {
    if (!_isAndroidOrIos) return;
    try {
      FlutterForegroundTask.minimizeApp();
    } catch (e) {
      debugPrint('Minimize note: $e');
    }
  }

  /// Listen for notification button taps forwarded from the service isolate.
  static void addButtonListener(void Function(String buttonId) onButton) {
    if (!_isAndroidOrIos) return;
    FlutterForegroundTask.addTaskDataCallback((Object data) {
      if (data is String && (data == buttonSos || data == buttonLeave)) onButton(data);
    });
  }

  /// Battery optimisation exemption: without it some phones kill background apps after a few minutes.
  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestIgnoreBatteryOptimization() => requestIgnoreBatteryOptimizations();

  static const String _keyBatteryAskedAt = 'battery_exempt_asked_at_v1';

  /// 3.56 audit B-01: the system "Let the app run in the background?" question was opened at every
  /// ride start (and every time GPS came back) for riders who had answered "Deny". Now: only when
  /// the phone still restricts CoRoute and the question was not shown in the last 7 days
  /// ([BatteryExemptionAsk]). The pre-ride phone check keeps its own button for asking at any time.
  static Future<void> requestIgnoreBatteryOptimizationIfDue({int? nowMs}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final exempt = await isIgnoringBatteryOptimizations();
      final prefs = await SharedPreferences.getInstance();
      final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      if (!BatteryExemptionAsk.shouldAsk(nowMs: now, lastAskedMs: prefs.getInt(_keyBatteryAskedAt) ?? 0, alreadyExempt: exempt)) return;
      await prefs.setInt(_keyBatteryAskedAt, now);
      await requestIgnoreBatteryOptimizations();
    } catch (_) {
      // Never in the way of starting a ride.
    }
  }
}

/// v3.64: one pending "start the ride service again when the app is in front" (see BackgroundService._retryOnResume).
class _ResumeRetry with WidgetsBindingObserver {
  _ResumeRetry._(this._action);
  final Future<bool> Function() _action;
  static _ResumeRetry? _armed;

  static void arm(Future<bool> Function() action) {
    if (_armed != null) return;
    try {
      final r = _ResumeRetry._(action);
      WidgetsBinding.instance.addObserver(r);
      _armed = r;
    } catch (_) {}
  }

  static void cancel() {
    final r = _armed;
    _armed = null;
    if (r == null) return;
    try {
      WidgetsBinding.instance.removeObserver(r);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    cancel();
    _action().then<void>((ok) {
      DiagLog.info(DiagCat.lifecycle, 'fgs_retry', {'ok': ok});
    }).catchError((_) {});
  }
}

/// Entry point for the service isolate. It relays button taps and runs the tracking watchdog (v3.57.4).
@pragma('vm:entry-point')
void coRouteForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_CoRouteTaskHandler());
}

class _CoRouteTaskHandler extends TaskHandler {
  // v3.57.4 tracking watchdog: this isolate belongs to the ride service, so it keeps running when the app's own
  // engine is gone (swiped away, closed by the phone). Everything here is wrapped: a failure must never take the
  // service isolate down.
  static const int _noticeId = 4721;
  int _startedMs = 0;
  TrackingBeat? _lastBeat;
  TrackingFault _shown = TrackingFault.none;
  TrackingFault _rungFault = TrackingFault.none;
  int _rungMs = 0;
  int _rings = 0;
  fln.FlutterLocalNotificationsPlugin? _plugin;
  bool _pluginReady = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    _startedMs = timestamp.millisecondsSinceEpoch;
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _check(timestamp.millisecondsSinceEpoch).catchError((Object _) {});
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    try {
      if (_pluginReady) await _plugin?.cancel(_noticeId);
    } catch (_) {}
  }

  @override
  void onReceiveData(Object data) {
    final beat = TrackingBeat.fromWire(data);
    if (beat == null) return;
    // The service isolate's own clock: the two isolates share the phone's clock, but a beat is "now".
    _lastBeat = TrackingBeat(atMs: DateTime.now().millisecondsSinceEpoch, live: beat.live, gpsSilentS: beat.gpsSilentS, reason: beat.reason);
  }

  Future<void> _check(int nowMs) async {
    final fault = TrackingWatchdog.assess(nowMs: nowMs, serviceStartedMs: _startedMs, lastBeat: _lastBeat);
    if (fault == TrackingFault.none) {
      if (_shown != TrackingFault.none) {
        // Recovered. The app posts its own ride notification again (BackgroundService.start / updateStatus).
        _shown = TrackingFault.none;
        _rungFault = TrackingFault.none;
        _rings = 0;
        try {
          if (_pluginReady) await _plugin?.cancel(_noticeId);
        } catch (_) {}
      }
      return;
    }
    final notice = TrackingWatchdog.noticeFor(fault);
    if (notice == null) return;
    if (_shown != fault) {
      _shown = fault;
      // The ride notification itself says it (silent, always visible, also on the lock screen).
      try {
        await FlutterForegroundTask.updateService(notificationTitle: notice.title, notificationText: notice.body);
      } catch (_) {}
    }
    if (!TrackingWatchdog.shouldRing(fault: fault, lastRungFault: _rungFault, lastRungMs: _rungMs, rings: _rings, nowMs: nowMs)) return;
    _rings = fault == _rungFault ? _rings + 1 : 1;
    _rungFault = fault;
    _rungMs = nowMs;
    await _ring(notice);
  }

  /// A "Ride safety" notification with sound (the ride notification's own channel is silent by design).
  Future<void> _ring(TrackingNotice notice) async {
    try {
      if (!_pluginReady) {
        try {
          DartPluginRegistrant.ensureInitialized();
        } catch (_) {}
        final plugin = fln.FlutterLocalNotificationsPlugin();
        // No callbacks here: taps open the app, where the main isolate's own initialise handles them.
        await plugin.initialize(const fln.InitializationSettings(android: fln.AndroidInitializationSettings('@drawable/ic_stat_coroute')));
        final android = plugin.resolvePlatformSpecificImplementation<fln.AndroidFlutterLocalNotificationsPlugin>();
        await android?.createNotificationChannel(const fln.AndroidNotificationChannel(
          SafetyConstants.channelSafety,
          'Ride safety',
          description: 'Are you OK? checks and break reminders, for you only.',
          importance: fln.Importance.high,
        ));
        _plugin = plugin;
        _pluginReady = true;
      }
      await _plugin?.show(
        _noticeId,
        notice.title,
        notice.body,
        const fln.NotificationDetails(
          android: fln.AndroidNotificationDetails(
            SafetyConstants.channelSafety,
            'Ride safety',
            importance: fln.Importance.high,
            priority: fln.Priority.high,
            category: fln.AndroidNotificationCategory.alarm,
            visibility: fln.NotificationVisibility.public,
            onlyAlertOnce: false,
            autoCancel: true,
          ),
        ),
        payload: 'TRACKING',
      );
    } catch (_) {
      // The ride notification already carries the words.
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
    // Both buttons open the app: SOS to the hold screen, Leave ride to its confirm (3.16).
    if (id == BackgroundService.buttonSos || id == BackgroundService.buttonLeave) FlutterForegroundTask.launchApp();
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  @override
  void onNotificationDismissed() {}
}
