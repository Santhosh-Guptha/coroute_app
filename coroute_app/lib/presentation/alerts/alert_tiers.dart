import '../../core/ui/ride_alert.dart';
import '../../data/models/convoy_model.dart';
import '../../data/models/sos_alert_model.dart';
import '../../data/models/timeline_event_model.dart';
import '../../domain/notify/alert_policy.dart';
import '../../domain/notify/alert_priority.dart';
import '../../domain/ride/group_stop_rule.dart';

/// How urgent an alert from [AlertPolicy] is in the app.
///
/// Built on the same specs as the notifications, so the app and the
/// notification shade never disagree:
/// * `SOS:*` (crash too), `OFFLINE:*`, `NO_SIGNAL:*`, `SEPARATED:*` and a possible incident
///   about another rider (`INCIDENT:*`) are critical;
/// * `STOPPED:*`, `OFF_ROUTE:*`, `CLOSED:*`, `NO_REPLY:*`, my own possible incident, the meeting
///   point and the `alerts` channel (over the speed limit) are important;
/// * the `updates` and `activity` channels are normal (SOS responses).
/// 3.15: `ASSIST:*` (a request to help a nearby rider) is critical, `HAZARD:*` (accident
/// ahead, amber) important, `ASSIST_TAKEN:*` and `MEET:*` (other groups) normal.
/// 3.16: `STALE:*`, `BATTERY:*` and `BEHIND:*` (about another rider) are important, my own
/// `BEHIND:*` is normal, the fuel and follow-up prompts are important.
AlertTier tierFor(AlertSpec spec) {
  final k = spec.key;
  if (k.startsWith(AlertPolicy.behindPrefix)) return spec.aboutMe ? AlertTier.normal : AlertTier.important;
  if (k.startsWith(AlertPolicy.stalePrefix) || k.startsWith(AlertPolicy.batteryPrefix)) return AlertTier.important;
  if (k == AlertPolicy.fuelKey || k == AlertPolicy.followUpKey) return AlertTier.important;
  if (k.startsWith(AlertPolicy.assistTakenPrefix) || k.startsWith(AlertPolicy.encounterPrefix)) return AlertTier.normal;
  if (k.startsWith(AlertPolicy.assistPrefix)) return AlertTier.critical;
  if (k.startsWith(AlertPolicy.hazardPrefix)) return AlertTier.important;
  if (k.startsWith(AlertPolicy.incidentPrefix)) return spec.aboutMe ? AlertTier.important : AlertTier.critical;
  if (k.startsWith(AlertPolicy.sosPrefix) || k.startsWith('OFFLINE:') || k.startsWith(AlertPolicy.noSignalPrefix) || k.startsWith('SEPARATED:')) {
    return AlertTier.critical;
  }
  if (k.startsWith(AlertPolicy.closedPrefix) || k.startsWith(AlertPolicy.noReplyPrefix)) return AlertTier.important;
  if (k.startsWith('STOPPED:') || k.startsWith('OFF_ROUTE:') || k == AlertPolicy.meetingKey) return AlertTier.important;
  return switch (spec.channel) {
    AlertChannel.sos => AlertTier.critical,
    AlertChannel.alerts => AlertTier.important,
    AlertChannel.updates => AlertTier.normal,
    AlertChannel.activity => AlertTier.normal,
    AlertChannel.hazard => AlertTier.important,
    AlertChannel.social => AlertTier.normal,
  };
}

/// Who is looking at the alerts, with the same rule as the notification service:
/// the creator or a LEAD is the lead, a SWEEPER is the sweeper.
AlertViewer? alertViewerFor(ConvoyModel? convoy, String? userId) {
  if (convoy == null || userId == null || userId.isEmpty) return null;
  final me = convoy.riders[userId];
  final role = me?.role ?? 'PACK';
  // v3.64 field fix: paused / resume grace / stopped together with the group (same gate as the notifications).
  final now = DateTime.now().millisecondsSinceEpoch;
  final g = RideAlertGate.shared.observeConvoy(convoy, now);
  return AlertViewer(
    userId: userId,
    isLead: convoy.createdByUserId == userId || role == 'LEAD',
    isSweeper: role == 'SWEEPER',
    lat: me?.lat,
    lng: me?.lng,
    route: convoy.routeLine,
    quietAll: g.quietAll(now),
    quietRiders: g.quietRiders(),
    groupStoppedWithoutMe: g.groupStoppedWithoutMe(userId),
    mySpeedKmh: me?.speedKmh,
  );
}

/// v3.64: [v] with the active ride's alert gate (RideAlertGate.shared) applied, for callers without the convoy.
AlertViewer withRideGate(AlertViewer v, {int? nowMs}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final g = RideAlertGate.shared;
  return AlertViewer(
    userId: v.userId,
    isLead: v.isLead,
    isSweeper: v.isSweeper,
    lat: v.lat,
    lng: v.lng,
    route: v.route,
    quietAll: g.quietAll(now),
    quietRiders: g.quietRiders(),
    groupStoppedWithoutMe: g.groupStoppedWithoutMe(v.userId),
    mySpeedKmh: v.mySpeedKmh,
  );
}

/// One alert as the app shows it: the notification spec, its tier and the
/// timeline entry it came from (for "Show on map" and "Call").
class InAppAlert {
  final AlertSpec spec;
  final AlertTier tier;
  final TimelineEventModel? event;

  /// True while the cause lasts (an open SOS, a long stop); false for a one-time event.
  final bool standing;

  const InAppAlert({required this.spec, required this.tier, this.event, this.standing = true});

  String get key => spec.key;
  String? get userId => event?.userId;
  int get at => event?.startedAt ?? 0;
}

/// Alerts for the Alerts tab and the ride alert slot: what should be visible
/// now (standing) plus one-time events from the last [recent], newest first.
///
/// Each situation appears once (keyed like the notification), so nothing is
/// shown twice. Sorted by [AlertPriority] first (SOS, assistance request, hazard,
/// group safety, route, social), then critical, important, normal; within that the
/// newest first. [extra] (3.15: `AlertPolicy.network` specs) are merged, deduped by
/// key; [alerts] are the convoy's live SOS alerts (EMERGENCY form, see
/// `AlertPolicy.standing`). Pure: no timers, safe to call from build.
List<InAppAlert> inAppAlerts(
  Iterable<TimelineEventModel> events,
  AlertViewer viewer, {
  required int nowMs,
  AlertPolicy? policy,
  Duration recent = const Duration(minutes: 15),
  int maxRecent = 10,
  List<AlertSpec> extra = const [],
  Iterable<SosAlertModel> alerts = const [],
}) {
  final p = policy ?? AlertPolicy();
  final byKey = <String, InAppAlert>{};
  final oneShots = <InAppAlert>[];
  for (final e in events) {
    if (e.open) {
      for (final spec in p.standing([e], viewer, nowMs: nowMs, alerts: alerts)) {
        byKey[spec.key] = InAppAlert(spec: spec, tier: tierFor(spec), event: e);
      }
    }
    final age = nowMs - e.startedAt;
    if (age < 0 || age > recent.inMilliseconds) continue;
    final spec = p.oneShot(e, viewer);
    if (spec == null) continue;
    oneShots.add(InAppAlert(spec: spec, tier: tierFor(spec), event: e, standing: false));
  }
  oneShots.sort((a, b) => b.at.compareTo(a.at));
  // One row per key: a newer one-time alert with the same key (a new meeting point) replaces the older.
  for (final spec in extra) {
    byKey.putIfAbsent(spec.key, () => InAppAlert(spec: spec, tier: tierFor(spec)));
  }
  final seen = <String>{...byKey.keys};
  final out = <InAppAlert>[
    ...byKey.values,
    ...oneShots.where((a) => seen.add(a.key)).take(maxRecent),
  ];
  out.sort((a, b) {
    final pr = priorityForKey(a.key, channel: a.spec.channel).index.compareTo(priorityForKey(b.key, channel: b.spec.channel).index);
    if (pr != 0) return pr;
    final t = a.tier.index.compareTo(b.tier.index);
    return t != 0 ? t : b.at.compareTo(a.at);
  });
  return out;
}

/// The number on the Alerts tab: critical and important alerts only.
int alertBadgeCount(List<InAppAlert> alerts, {int local = 0}) =>
    local + alerts.where((a) => a.tier != AlertTier.normal).length;
