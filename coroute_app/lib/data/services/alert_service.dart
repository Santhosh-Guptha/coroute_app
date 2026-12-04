import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../core/constants/network_constants.dart';
import '../../core/l10n/l10n.dart';
import '../../domain/diag/diag_log.dart'; // v3.64 ride summary: which alerts showed (kinds only)
import '../../domain/notify/alert_policy.dart';
import '../../domain/notify/alert_repeat_gate.dart';
import '../../domain/notify/sos_push_twin.dart';
import '../../domain/ride/group_stop_rule.dart';
import '../models/timeline_event_model.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'alarm_notifier.dart';
import 'convoy_service.dart';
import 'feature_flags_service.dart';
import 'timeline_service.dart';
import 'voice_service.dart';

/// Shows trip alerts as notifications, separate from the ongoing trip status.
///
/// Every 30 s and on every timeline change it asks [AlertPolicy] what should
/// be showing, posts what is new and removes what is no longer true. Alerts
/// are grouped per trip. While CoRoute is open on screen only SOS alerts are
/// posted (the rider is already looking at the timeline).
///
/// 3.15: also the safety network (assistance requests, accident warnings) and
/// discovery alerts from [ConvoyService], and each alert with a spoken line is
/// spoken once through [VoiceService] (foreground or background).
///
/// 3.16: spoken lines come in the voice's language ([VoiceService.speechLang]);
/// SOS lines are critical, group alerts (stopped, separated, no update, low battery,
/// behind the sweeper) and accident warnings are important (spoken after dark too),
/// the rest are warnings. A language change re-words the alerts on screen; nothing is spoken again.
class AlertService with WidgetsBindingObserver {
  AlertService(this._convoys, this._timeline, {FlutterLocalNotificationsPlugin? plugin, AlertPolicy? policy, this._voice, int Function()? clock})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _policy = policy ?? AlertPolicy(),
        _clock = clock ?? _defaultClock {
    _timeline.addListener(_onTimeline);
    _convoys.addListener(_onConvoy);
    L10n.changes.addListener(_onLanguage);
    WidgetsBinding.instance.addObserver(this);
  }

  static int _defaultClock() => DateTime.now().millisecondsSinceEpoch;

  final ConvoyService _convoys;
  final TimelineService _timeline;
  final FlutterLocalNotificationsPlugin _plugin;
  final AlertPolicy _policy;
  final VoiceService? _voice;
  final int Function() _clock;

  bool _ready = false;
  bool _foreground = true;
  String? _groupId;
  Timer? _tick;
  final Map<String, AlertSpec> _shown = {};
  final Set<String> _shownKeys = {};
  final Set<String> _oneShotsSeen = {};
  int _lastEventCount = 0;
  final Set<String> _spoken = {};

  /// v3.64: the same alert coming back within 10 min of going away is shown silently (no sound, no speech).
  final AlertRepeatGate _repeat = AlertRepeatGate();

  /// 3.55: keys whose line the voice is saying in this pass: their notification is posted silently
  /// (no double sound with the speech). When the voice cannot speak (muted, no engine, phone call),
  /// the notification sounds as before.
  final Set<String> _voicedNow = {};

  /// v3.64 ride diagnostics: standing alert keys already written to the log (a key that goes away and
  /// comes back is written again). Only the kind (the key part before ':') and my own speed are logged.
  Set<String> _diagKeys = {};

  void _diagAlert(AlertSpec a, {required bool oneShot}) {
    final k = a.key;
    final cut = k.indexOf(':');
    final me = _convoys.myUserId == null ? null : _convoys.activeConvoy?.riders[_convoys.myUserId];
    DiagLog.info(DiagCat.alerts, 'alert_shown', {
      'kind': cut > 0 ? k.substring(0, cut) : k,
      'ch': a.channel.name,
      'oneShot': oneShot,
      'aboutMe': a.aboutMe,
      'myKmh': (me?.speedKmh ?? -1).round(),
    });
  }
  int _networkRevision = -1;
  bool? _groupVoice;
  Future<void>? _restoreFuture;

  /// Android (Agent 4): posts another rider's SOS natively, over the lock screen with a
  /// full-screen intent (a heads-up notification when Android 14+ denies full-screen alerts).
  /// Same id and channel as below, so cancelling works as before. Null in tests and off
  /// Android; when it returns false (or fails) the plugin posts the alert as before.
  static Future<bool> Function(int id, String channelId, String title, String body)? urgentPoster;

  static String _spokenKey(String gid) => 'coroute_alerts_spoken_$gid';
  static String _shownKey(String gid) => 'coroute_alerts_shown_$gid';
  static String _oneShotsKey(String gid) => 'coroute_alerts_oneshots_$gid';

  Future<void> _restoreGroupState(String gid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_groupId != gid) return;
      final spoken = prefs.getStringList(_spokenKey(gid));
      if (spoken != null) _spoken.addAll(spoken);
      final shown = prefs.getStringList(_shownKey(gid));
      if (shown != null) _shownKeys.addAll(shown);
      final oneShots = prefs.getStringList(_oneShotsKey(gid));
      if (oneShots != null) _oneShotsSeen.addAll(oneShots);
    } catch (_) {}
  }

  void _persistSpoken() {
    final gid = _groupId;
    if (gid == null) return;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList(_spokenKey(gid), _spoken.toList()).ignore();
    }).ignore();
  }

  void _persistShown() {
    final gid = _groupId;
    if (gid == null) return;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList(_shownKey(gid), _shownKeys.toList()).ignore();
    }).ignore();
  }

  void _persistOneShots() {
    final gid = _groupId;
    if (gid == null) return;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList(_oneShotsKey(gid), _oneShotsSeen.toList()).ignore();
    }).ignore();
  }

  void _clearPersisted(String gid) {
    SharedPreferences.getInstance().then((prefs) {
      prefs.remove(_spokenKey(gid)).ignore();
      prefs.remove(_shownKey(gid)).ignore();
      prefs.remove(_oneShotsKey(gid)).ignore();
      prefs.remove('coroute_dismissed_alerts_$gid').ignore();
    }).ignore();
  }

  static const _channels = {
    // 3.55: v2 plays on the ALARM usage (heard through Do Not Disturb when alarms are allowed, or with
    // DND access) instead of the notification sound; Android cannot change an existing channel's sound.
    AlertChannel.sos: (sosChannelId, 'SOS alerts', 'A rider in your convoy needs help.', Importance.max),
    AlertChannel.alerts: ('coroute_alerts', 'Group alerts', 'A rider stopped for long, fell behind or lost signal.', Importance.high),
    AlertChannel.updates: ('coroute_updates', 'Trip updates', 'Stops reached, destination reached, route suggestions.', Importance.defaultImportance),
    AlertChannel.activity: ('coroute_activity', 'Convoy activity', 'Riders joining and leaving, route changes.', Importance.low),
    AlertChannel.hazard: (NetworkConstants.channelHazard, 'Accident warnings', 'An accident was reported ahead on your route.', Importance.high),
    AlertChannel.social: (NetworkConstants.channelSocial, 'Riding groups nearby', 'Other public riding groups on your way.', Importance.low),
  };

  static const String sosChannelId = 'coroute_sos_v2';
  static const String _oldSosChannelId = 'coroute_sos';

  bool get _supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _init() async {
    if (_ready || !_supported) return;
    try {
      // One initialize() for the whole app, with the crash alarm's tap/action dispatcher:
      // initialising here again would replace that callback.
      if (!await AlarmNotifier.ensureInitialized(_plugin)) return;
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      for (final (id, name, desc, importance) in _channels.values) {
        final sos = id == sosChannelId;
        await android?.createNotificationChannel(AndroidNotificationChannel(
          id,
          name,
          description: desc,
          importance: importance,
          bypassDnd: sos,
          audioAttributesUsage: sos ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification,
        ));
      }
      try {
        await android?.deleteNotificationChannel(_oldSosChannelId);
      } catch (_) {}
      _ready = true;
    } catch (e) {
      debugPrint('alerts init note: $e');
    }
  }

  void _onConvoy() {
    final gid = _convoys.activeGroupId;
    final convoy = _convoys.activeConvoy;
    // 3.55 fix: no ride = no group switch (on). A lead's "spoken alerts off" used to stay in force
    // after leaving that ride, silencing warnings in the next solo ride until a group said "on".
    final groupVoice = convoy?.voiceGuidanceEnabled ?? true;
    if (groupVoice != _groupVoice) {
      _groupVoice = groupVoice;
      _voice?.setGroupVoice(groupVoice);
    }
    if (convoy != null && convoy.tripStatus == 'ENDED') {
      final endedGid = _groupId ?? gid;
      if (endedGid != null) _clearPersisted(endedGid);
    }
    if (gid == _groupId) {
      // Network state changed (request, hazard, emergency update): show it now, not at the next tick.
      final rev = _convoys.networkRevision;
      if (rev != _networkRevision) {
        _networkRevision = rev;
        _reconcile();
      }
      return;
    }
    final oldGid = _groupId;
    _groupId = gid;
    _oneShotsSeen.clear();
    _spoken.clear();
    _shownKeys.clear();
    _repeat.clear();
    _lastChecking.clear();
    _lastEventCount = 0;
    _networkRevision = _convoys.networkRevision;
    _clearAll();
    _tick?.cancel();
    if (gid != null && convoy?.tripStatus != 'ENDED') {
      final restore = _restoreGroupState(gid);
      _restoreFuture = restore;
      Future.wait([_init(), restore]).then((_) {
        if (_groupId == gid) _reconcile();
      });
      _tick = Timer.periodic(const Duration(seconds: 30), (_) => _reconcile());
    } else {
      _restoreFuture = null;
      if (oldGid != null) _clearPersisted(oldGid);
    }
  }

  void _onTimeline() => _reconcile();

  /// Language changed: the alerts on screen are re-worded (same keys, no new sound, no new speech).
  void _onLanguage() => _reconcile();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _reconcile();
  }

  AlertViewer? _viewer() {
    final c = _convoys.activeConvoy;
    final uid = _convoys.myUserId;
    if (c == null || uid == null) return null;
    final me = c.riders[uid];
    final role = me?.role ?? 'PACK';
    // v3.64 field fix: paused / 3 min after Resume / stopped together with the group quiets the stop-type alerts.
    final now = _clock();
    final g = RideAlertGate.shared.observeConvoy(c, now);
    return AlertViewer(
      userId: uid,
      isLead: c.createdByUserId == uid || role == 'LEAD',
      isSweeper: role == 'SWEEPER',
      lat: me?.lat,
      lng: me?.lng,
      route: c.routeLine,
      quietAll: g.quietAll(now),
      quietRiders: g.quietRiders(),
      groupStoppedWithoutMe: g.groupStoppedWithoutMe(uid),
      mySpeedKmh: me?.speedKmh,
    );
  }

  static bool _isNetworkKey(String k) =>
      k.startsWith(AlertPolicy.assistPrefix) || k.startsWith(AlertPolicy.assistTakenPrefix) || k.startsWith(AlertPolicy.hazardPrefix) || k.startsWith(AlertPolicy.encounterPrefix);

  /// v3.62 safety: calm-alerts alert ids last seen CHECKING (see [_reconcile]: a cleared check never shows red).
  final Set<String> _lastChecking = <String>{};

  /// v3.57.4: alerts whose push notification copy was already removed (see [_reconcile]).
  final Set<String> _pushTwinsCleared = <String>{};

  Future<void> _reconcile() async {
    final gid = _groupId;
    if (gid == null) return;
    if (_restoreFuture != null) {
      await _restoreFuture;
    }
    if (_groupId != gid) return;
    final me = _viewer();
    if (me == null) return;
    _voicedNow.clear();
    final now = _clock();
    final timelineReady = _timeline.groupId == _groupId;
    final events = timelineReady ? _timeline.events : const <TimelineEventModel>[];
    final alerts = _convoys.activeConvoy?.activeAlerts ?? const [];
    final speechLang = _voice?.speechLang ?? 'en';

    // Standing alerts: show new or changed, remove resolved.
    final want = <String, AlertSpec>{
      for (final a in _policy.standing(
        events,
        me,
        nowMs: now,
        alerts: alerts,
        speechLang: speechLang,
        calmAlertsOn: FeatureFlagsService.on('calmAlerts'),
        peerCheckOn: FeatureFlagsService.on('peerCheck'),
      ))
        a.key: a,
      for (final a in _policy.network(
        assists: _convoys.assistRequests,
        notices: _convoys.assistNotices,
        hazards: _convoys.hazards,
        encounters: _convoys.encounters,
        me: me,
        nowMs: now,
        anyEmergency: alerts.any((a) => !a.resolved),
        speechLang: speechLang,
      ))
        a.key: a,
    };

    // v3.62 safety: a calm-alerts check cleared (all clear / peer verified safe / cancelled) leaves the convoy's live
    // alerts before its timeline SOS entry closes. In that gap the open entry alone would read as a red SOS, now under
    // its own key (no longer an update of the ask): a full-screen alarm on an all clear. An alert last seen CHECKING
    // that left the live list is not shown red from the timeline. A red upgrade arrives as a live alert, so it rings.
    final liveIds = <String>{for (final a in alerts) a.alertId};
    for (final a in alerts) {
      if (!a.resolved && a.isChecking) {
        _lastChecking.add(a.alertId);
      } else {
        _lastChecking.remove(a.alertId);
      }
    }
    if (timelineReady) {
      final openSos = <String>{for (final e in events) if (e.open && e.type == 'SOS') e.dataString('alertId')};
      _lastChecking.removeWhere((id) => !liveIds.contains(id) && !openSos.contains(id));
    }
    for (final id in _lastChecking) {
      if (!liveIds.contains(id)) want.remove('${AlertPolicy.sosPrefix}$id');
    }

    for (final a in want.values) {
      if (!_diagKeys.contains(a.key)) _diagAlert(a, oneShot: false);
    }
    _diagKeys = want.keys.toSet();

    // Clean up spoken/shown records for resolved standing alerts (so if the situation reoccurs later, it can alert again).
    if (timelineReady) {
      final resolvedSpoken = _spoken.where((k) => !want.containsKey(k) && !k.startsWith('EV:')).toList();
      for (final k in resolvedSpoken) {
        _repeat.ended(k, now);
      }
      if (resolvedSpoken.isNotEmpty) {
        _spoken.removeAll(resolvedSpoken);
        _persistSpoken();
      }
      final resolvedShown = _shownKeys.where((k) => !want.containsKey(k) && !k.startsWith('EV:')).toList();
      for (final k in resolvedShown) {
        _repeat.ended(k, now);
      }
      if (resolvedShown.isNotEmpty) {
        _shownKeys.removeAll(resolvedShown);
        _persistShown();
      }
    }

    // v3.62 safety: an alert that turned into the SOS channel under the same key (for example an older build's
    // calm-alerts ask that shared `SOS:<alertId>` with the red SOS) is a new alarm, not an update: forget that it was
    // spoken and shown, so it rings, vibrates, takes the lock screen and is spoken.
    final escalated = <String>{
      for (final a in want.values)
        if (a.channel == AlertChannel.sos && _shown[a.key] != null && _shown[a.key]!.channel != AlertChannel.sos) a.key,
    };
    if (escalated.isNotEmpty) {
      if (_spoken.any(escalated.contains)) {
        _spoken.removeAll(escalated);
        _persistSpoken();
      }
      if (_shownKeys.any(escalated.contains)) {
        _shownKeys.removeAll(escalated);
        _persistShown();
      }
    }

    // v3.62 safety: INCIDENT / NO_REPLY / NO_SIGNAL coming back within 10 min ring again (AlertRepeatGate). The voice
    // keeps its own 10 min per-key dedupe, so such a repeat is never posted as "the voice says it" (silent).
    final ringAgain = <String>{
      for (final a in want.values)
        if (!_spoken.contains(a.key) && !_shownKeys.contains(a.key) && AlertRepeatGate.alwaysRings(a.key) && _repeat.isRecentRepeat(a.key, now)) a.key,
    };

    // v3.64: an alert that came back within 10 min of going away is not spoken again (it shows silently below).
    final again = <String>{
      for (final a in want.values)
        if (!_spoken.contains(a.key) && !_shownKeys.contains(a.key) && !_repeat.mayRing(a.key, now, sos: a.channel == AlertChannel.sos)) a.key,
    };
    if (again.isNotEmpty) {
      _spoken.addAll(again);
      _persistSpoken();
    }
    _speak(want.values, ringAgain: ringAgain, nowMs: now); // also where notifications are not available
    _voicedNow.removeAll(ringAgain);
    if (_ready) {
      for (final key in _shown.keys.toList()) {
        // Timeline not loaded yet for this ride: keep its alerts until it is.
        if (!timelineReady && !_isNetworkKey(key)) continue;
        if (!want.containsKey(key) && !key.startsWith('EV:')) {
          _plugin.cancel(_shown.remove(key)!.id).ignore();
        }
      }
      for (final a in want.values) {
        final quiet = _foreground && a.channel != AlertChannel.sos;
        if (quiet || _shown[a.key] == a) continue;
        // Already showing (for example only the distance changed): update it without ringing again.
        final isUpdate = !escalated.contains(a.key) && (_shown.containsKey(a.key) || _shownKeys.contains(a.key));
        _show(a, sticky: a.channel == AlertChannel.sos, update: isUpdate, quiet: again.contains(a.key));
      }
      // v3.57.4: the same SOS may also sit in the shade as the system notification of its push (app was closed,
      // or the delivery-receipt fallback push). The in-app alarm above now owns it: the push copy is removed once,
      // so one alert never rings twice. (Its close push later shows "SOS is closed" as before.)
      for (final al in alerts) {
        if (al.resolved || al.userId == me.userId || al.alertId.isEmpty) continue;
        // v3.62 safety: per stage (checking / red): the red push that reached a phone after its ask was cleared is
        // removed too, so the in-app red alarm does not ring twice.
        if (_pushTwinsCleared.add('${al.alertId}|${al.isChecking ? 'checking' : 'red'}')) {
          _plugin.cancel(SosPushTwin.notificationId(alertId: al.alertId), tag: SosPushTwin.tag).ignore();
        }
      }
    }

    // One-time alerts: only for entries that arrived live and are recent.
    if (timelineReady && events.length != _lastEventCount) {
      final firstLoad = _lastEventCount == 0;
      _lastEventCount = events.length;
      var oneshotsChanged = false;
      for (final TimelineEventModel e in events) {
        if (!_oneShotsSeen.add(e.eventId)) continue;
        oneshotsChanged = true;
        if (firstLoad || now - e.startedAt > const Duration(minutes: 2).inMilliseconds) continue;
        final a = _policy.oneShot(e, me);
        if (a == null) continue;
        _diagAlert(a, oneShot: true);
        _speak([a]);
        if (_ready) {
          // Safety alerts (the alerts channel) show even while the app is open; the rest only in the background.
          if (_foreground && !AlertPolicy.showWhileOpen(a)) continue;
          _show(a, timeout: const Duration(minutes: 10));
        }
      }
      if (oneshotsChanged) _persistOneShots();
    }
  }

  /// Speaks each alert's line once (critical ones interrupt; the voice service applies the settings).
  /// [ringAgain] (v3.62 safety): always-ring repeats, spoken under a fresh voice key so the voice's own 10 min
  /// per-key dedupe does not swallow them.
  void _speak(Iterable<AlertSpec> specs, {Set<String> ringAgain = const {}, int nowMs = 0}) {
    final voice = _voice;
    if (voice == null) return;
    var changed = false;
    for (final a in specs) {
      if (a.silent) continue;
      // Alerts without their own spoken line are read out as title and body.
      final own = a.speech;
      final line = (own == null || own.trim().isEmpty) ? (a.body.isNotEmpty ? '${a.title}. ${a.body}' : a.title) : own;
      if (line.trim().isEmpty || !_spoken.add(a.key)) continue;
      changed = true;
      final p = speechPriority(a);
      if (voice.willSpeak(p)) _voicedNow.add(a.key);
      // v3.64: the SOS channel (SOS, crash, rider down) pauses music; everything else ducks it.
      final voiceKey = ringAgain.contains(a.key) ? '${a.key}#$nowMs' : a.key;
      voice.speak(line, priority: p, key: voiceKey, pauseOthers: a.channel == AlertChannel.sos).ignore();
    }
    if (changed) _persistSpoken();
  }

  @visibleForTesting
  void speakAlerts(Iterable<AlertSpec> specs) => _speak(specs);

  @visibleForTesting
  Future<void> reconcile() => _reconcile();

  /// SOS channel: critical. Group alerts and accident warnings (the important tier, spoken
  /// after dark too): important. Anything else: warning.
  static VoicePriority speechPriority(AlertSpec a) => switch (a.channel) {
        AlertChannel.sos => VoicePriority.critical,
        AlertChannel.alerts || AlertChannel.hazard => VoicePriority.important,
        AlertChannel.updates || AlertChannel.activity || AlertChannel.social => VoicePriority.warning,
      };

  void _show(AlertSpec a, {bool sticky = false, Duration? timeout, bool update = false, bool quiet = false}) {
    final (channelId, channelName, desc, importance) = _channels[a.channel]!;
    final sos = a.channel == AlertChannel.sos;
    final social = a.channel == AlertChannel.social;
    // The voice says it right now: no notification sound on top (SOS keeps its insistent alarm).
    final voiced = !sos && (_voicedNow.remove(a.key) || quiet);
    final details = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: desc,
      importance: importance,
      priority: sos ? Priority.max : ((a.channel == AlertChannel.alerts || a.channel == AlertChannel.hazard) ? Priority.high : (social ? Priority.low : Priority.defaultPriority)),
      playSound: !social,
      enableVibration: !social,
      silent: voiced,
      audioAttributesUsage: sos ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification,
      category: sos ? AndroidNotificationCategory.alarm : AndroidNotificationCategory.status,
      visibility: NotificationVisibility.public, // names only; no coordinates are ever in the text
      groupKey: 'trip_${_groupId ?? ''}',
      onlyAlertOnce: !sos || update,
      ongoing: sticky,
      autoCancel: !sticky,
      timeoutAfter: timeout?.inMilliseconds,
      // SOS keeps sounding until someone looks at it.
      additionalFlags: sos ? Int32List.fromList(const [4]) : null, // FLAG_INSISTENT
      styleInformation: a.body.isEmpty ? null : BigTextStyleInformation(a.body),
    );
    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: !social && !voiced,
      presentBadge: true,
      // Time sensitive breaks through Focus on iOS 15+ (needs the Time Sensitive capability);
      // critical alerts need an Apple entitlement CoRoute does not have.
      interruptionLevel: sos ? InterruptionLevel.timeSensitive : InterruptionLevel.active,
    );
    void post() => _plugin.show(
          a.id,
          a.title,
          a.body.isEmpty ? null : a.body,
          NotificationDetails(android: details, iOS: iosDetails),
        ).ignore();
    final urgent = urgentPoster;
    if (sos && !update && urgent != null) {
      urgent(a.id, channelId, a.title, a.body).then((ok) {
        if (!ok) post();
      }, onError: (Object _) => post()).ignore();
    } else {
      post();
    }
    _shown[a.key] = a;
    if (_shownKeys.add(a.key)) {
      _persistShown();
    }
  }

  void _clearAll() {
    for (final a in _shown.values) {
      _plugin.cancel(a.id).ignore();
    }
    _shown.clear();
  }

  void dispose() {
    _tick?.cancel();
    L10n.changes.removeListener(_onLanguage);
    _timeline.removeListener(_onTimeline);
    _convoys.removeListener(_onConvoy);
    WidgetsBinding.instance.removeObserver(this);
  }
}
