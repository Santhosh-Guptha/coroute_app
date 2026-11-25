import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/trips/calendar_sync.dart';
import '../../domain/trips/trip_plan.dart';

/// v3.57.7 trips in the phone calendar (approved 23 Nov 2026: automatic on accept, on by default, asked once).
///
/// When I say I'm going (or host a trip with a date) the trip is written to the phone calendar; a new time or place
/// updates it; cancelling or leaving removes it. The plan comes from [CalendarSyncPlanner] (pure); the native side
/// (MethodChannel "coroute/calendar", CalendarChannel.kt) writes only CoRoute's own events, into the phone's
/// primary calendar, and never reads other events. Event ids are kept in SharedPreferences.
class TripCalendarSync extends ChangeNotifier {
  TripCalendarSync({MethodChannel? channel, int Function()? clock})
      : _ch = channel ?? const MethodChannel('coroute/calendar'),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _load();
  }

  static const String _kAuto = 'trip_calendar_auto_v1';
  static const String _kAsked = 'trip_calendar_asked_v1';
  static const String _kEvents = 'trip_calendar_events_v1';

  final MethodChannel _ch;
  final int Function() _clock;
  bool _enabled = true;
  bool _asked = false;
  bool _granted = false;
  bool _loaded = false;
  bool _running = false;
  List<TripSummary>? _pending;
  Map<String, StoredCalendarEvent> _events = {};
  final Completer<void> _ready = Completer<void>();

  /// The Settings switch "Add trips I accept to my calendar" (default on).
  bool get enabled => _enabled;

  /// The one-time question was answered (Allow or Not now).
  bool get asked => _asked;

  /// Calendar permission granted (last known).
  bool get granted => _granted;

  /// True when [tripId] has an event CoRoute wrote.
  bool inCalendar(String tripId) => _events.containsKey(tripId);

  /// The trip page line: "In your calendar", "Added when a date is set", "Off in settings", ...
  String statusFor(TripSummary t) {
    if (!_enabled) return 'Off';
    if (inCalendar(t.tripId)) return 'In your calendar';
    if (t.scheduledAt == null) return 'Added when a date is set';
    if (!t.isHostish && t.myRsvp != TripRsvp.going) return "Added when you say I'm going";
    if (!_granted) return _asked ? 'Calendar access is off' : 'Tap to add';
    return 'Adding…';
  }

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _enabled = p.getBool(_kAuto) ?? true;
      _asked = p.getBool(_kAsked) ?? false;
      final raw = p.getString(_kEvents);
      if (raw != null) {
        final m = jsonDecode(raw);
        if (m is Map) {
          _events = {for (final e in m.entries) '${e.key}': ?StoredCalendarEvent.fromJson(e.value)};
        }
      }
      _granted = await _status();
    } catch (_) {
      // keep the defaults
    } finally {
      _loaded = true;
      if (!_ready.isCompleted) _ready.complete();
      notifyListeners();
    }
  }

  Future<bool> _status() async {
    try {
      return (await Permission.calendarFullAccess.status).isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<void> _save(SharedPreferences p) => p.setString(_kEvents, jsonEncode({for (final e in _events.entries) e.key: e.value.toJson()}));

  /// The rider answered the one-time question. Allow asks the system permission. Returns true when granted.
  Future<bool> answer({required bool allow}) async {
    await _ready.future;
    final p = await SharedPreferences.getInstance();
    _asked = true;
    await p.setBool(_kAsked, true);
    if (!allow) {
      notifyListeners();
      return false;
    }
    try {
      _granted = (await Permission.calendarFullAccess.request()).isGranted;
    } catch (_) {
      _granted = false;
    }
    if (!_enabled) {
      _enabled = true;
      await p.setBool(_kAuto, true);
    }
    notifyListeners();
    final pend = _pending;
    if (_granted && pend != null) unawaited(sync(pend));
    return _granted;
  }

  /// Settings switch. Turning it off keeps events already written (the rider may have edited them).
  Future<void> setEnabled(bool on) async {
    _enabled = on;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kAuto, on);
    notifyListeners();
    if (on && _pending != null) unawaited(sync(_pending!));
  }

  /// The one-time question should be shown now for [t] (I just said going / created it with a date).
  bool shouldAsk(TripSummary t) => _loaded && _enabled && !_asked && !_granted && t.scheduledAt != null;

  /// Brings the calendar in line with [trips] (the full list from the gateway when [complete]). Never throws.
  Future<void> sync(Iterable<TripSummary> trips, {bool complete = true}) async {
    final list = trips.toList();
    _pending = list;
    await _ready.future;
    if (!_enabled || _running) return;
    if (!_granted) {
      _granted = await _status();
      if (!_granted) return;
    }
    _running = true;
    var changed = false;
    try {
      final ops = CalendarSyncPlanner.plan(trips: list, stored: _events, enabled: _enabled, nowMs: _clock(), complete: complete);
      for (final op in ops) {
        try {
          switch (op.kind) {
            case CalendarOpKind.add:
            case CalendarOpKind.update:
              final spec = op.spec!;
              final id = await _ch.invokeMethod<String>('upsert', spec.toChannel(eventId: op.eventId));
              if (id != null && RegExp(r'^[0-9]{1,19}$').hasMatch(id)) {
                _events[op.tripId] = StoredCalendarEvent(eventId: id, signature: spec.signature, startMs: spec.startMs);
                changed = true;
              }
            case CalendarOpKind.remove:
              await _ch.invokeMethod<bool>('remove', {'eventId': op.eventId});
              _events.remove(op.tripId);
              changed = true;
          }
        } on PlatformException catch (e) {
          if (e.code == 'NO_PERMISSION') {
            _granted = false;
            break;
          }
        } on MissingPluginException {
          break; // an older native side (or a test): nothing to write to
        }
      }
      if (changed) await _save(await SharedPreferences.getInstance());
    } catch (e) {
      debugPrint('calendar sync note: $e');
    } finally {
      _running = false;
      if (changed) notifyListeners();
    }
  }
}
