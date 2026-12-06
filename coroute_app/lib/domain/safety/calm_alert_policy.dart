import '../../data/models/network_wire.dart';
import '../../data/models/rider_model.dart';
import '../../data/models/safety_wire.dart';
import '../../data/models/sos_alert_model.dart';
import '../notify/status_text.dart';
import '../tracking/geo_math.dart';

/// Alert visibility/severity levels for Calm Alerts (v3.58.2).
enum CalmAlertLevel {
  checking,
  emergency,
  clear;

  String get wire => switch (this) {
        CalmAlertLevel.checking => 'CHECKING',
        CalmAlertLevel.emergency => 'EMERGENCY',
        CalmAlertLevel.clear => 'CLEAR',
      };

  static CalmAlertLevel fromAlert(SosAlertModel? a) {
    if (a == null) return CalmAlertLevel.clear;
    if (a.resolved || a.status == EmergencyStatus.peerVerifiedSafe || a.status == EmergencyStatus.falseAlarm || a.status == EmergencyStatus.cancelled || a.status == EmergencyStatus.resolved) {
      return CalmAlertLevel.clear;
    }
    if (a.level == 'CHECKING' || a.status == EmergencyStatus.checking) {
      return CalmAlertLevel.checking;
    }
    return CalmAlertLevel.emergency;
  }
}

/// Vote from a asked nearby rider on a CHECKING alert.
enum CalmCheckVoteKind {
  ok('OK'),
  help('HELP'),
  notInSight('NOT_IN_SIGHT');

  const CalmCheckVoteKind(this.wire);
  final String wire;
}

/// Decision for a queued dead-zone SOS when signal returns (Rule 8).
enum LateSosDecision { sendDirect, promptChecking }

class LateSosEvaluation {
  final LateSosDecision decision;
  final int queuedForMs;
  final double movedSinceM;
  final double speedKmh;
  final bool isLate;

  const LateSosEvaluation({
    required this.decision,
    required this.queuedForMs,
    required this.movedSinceM,
    required this.speedKmh,
    required this.isLate,
  });
}

class CalmPeerOutcome {
  final bool escalateToRed;
  final String? redStatusWire;
  final bool startVeto;
  final bool rollUpRequired;
  final String? checkerName;

  const CalmPeerOutcome({
    this.escalateToRed = false,
    this.redStatusWire,
    this.startVeto = false,
    this.rollUpRequired = false,
    this.checkerName,
  });
}

/// Pure rules and approved UX copy for Calm Alerts (v3.58.2).
class CalmAlertPolicy {
  CalmAlertPolicy._();

  static const double checkRadiusM = 350.0;
  static const int freshFixMaxMs = 15000;
  static const int maxAskedRiders = 2;
  static const Duration checkExtraAfterCountdown = Duration(seconds: 15);
  static const Duration vetoDuration = Duration(seconds: 10);
  static const double closePresenceM = 100.0;
  static const int lateQueuedMs = 30000;
  static const double lateMovedM = 250.0;
  static const double clearMovingKmh = 20.0;
  static const Duration clearMovingSteadyFor = Duration(seconds: 3);
  static const double latePromptMinKmh = 20.0;
  static const double lateDirectMaxKmh = 5.0;
  static const Duration lateAutoSendDelay = Duration(seconds: 10);
  static const Duration clearBannerDuration = Duration(seconds: 20);
  static const Duration bleHoldDuration = Duration(seconds: 1000);

  /// Rule 1: only CRASH_AUTO and Late SOS ever enter CHECKING.
  static bool canStartAsChecking(EmergencySource source, {bool isLateSos = false, bool confirmedLate = false}) {
    if (confirmedLate) return false;
    return source == EmergencySource.crashAuto || isLateSos;
  }

  /// Rule 2: 1-2 nearest riders within 350 m (or over BLE) with a telemetry fix < 15 s old.
  static List<String> selectCheckCandidates({
    required String ownerUserId,
    required double lat,
    required double lng,
    required Map<String, RiderModel> riders,
    required int nowMs,
    Set<String> bleNeighborIds = const <String>{},
  }) {
    final scored = <(String id, double distM)>[];
    for (final entry in riders.entries) {
      final uid = entry.key;
      final r = entry.value;
      if (uid == ownerUserId || uid.isEmpty) continue;
      if (r.lastSeenEpochMs <= 0 || nowMs - r.lastSeenEpochMs > freshFixMaxMs) continue;
      final ble = bleNeighborIds.contains(uid) || (r.isMeshPeer && nowMs - r.lastMeshEpochMs <= freshFixMaxMs);
      final hasPos = (lat != 0 || lng != 0) && (r.lat != 0 || r.lng != 0);
      final distM = hasPos ? GeoMath.haversine(lat, lng, r.lat, r.lng) : (ble ? 0.0 : double.infinity);
      if (distM <= checkRadiusM || ble) {
        scored.add((uid, distM));
      }
    }
    scored.sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final item in scored.take(maxAskedRiders)) item.$1];
  }

  /// Rules 4 & 5: evaluates a peer vote against current rider speed and votes.
  static CalmPeerOutcome evaluateVote({
    required CalmCheckVoteKind vote,
    required String voterName,
    required int existingOkCount,
    required bool ownerMovingSteadyAbove20Kmh,
    bool alreadyRed = false,
  }) {
    if (alreadyRed) return const CalmPeerOutcome();
    switch (vote) {
      case CalmCheckVoteKind.help:
        return CalmPeerOutcome(escalateToRed: true, redStatusWire: 'CONFIRMED_ACCIDENT', checkerName: voterName);
      case CalmCheckVoteKind.notInSight:
        return CalmPeerOutcome(escalateToRed: true, redStatusWire: 'ASSISTANCE_REQUESTED', checkerName: voterName);
      case CalmCheckVoteKind.ok:
        final totalOk = existingOkCount + 1;
        if (ownerMovingSteadyAbove20Kmh || totalOk >= 2) {
          return CalmPeerOutcome(startVeto: true, checkerName: voterName);
        }
        return CalmPeerOutcome(rollUpRequired: true, checkerName: voterName);
    }
  }

  /// Rule 7: checks whether [viewerUserId] needs proof of presence (< 100 m or WITH_THEM responder)
  /// to close [alert] owned by someone else.
  static bool needsPresenceToClose({
    required SosAlertModel alert,
    required String viewerUserId,
    required RiderModel? viewerRider,
  }) {
    if (viewerUserId.isEmpty || alert.userId == viewerUserId) return false;
    final hasWithThem = alert.responders.any((r) => r.userId == viewerUserId && r.kind == SosResponseKind.withThem);
    if (hasWithThem) return false;
    if (viewerRider != null && (viewerRider.lat != 0 || viewerRider.lng != 0) && (alert.lat != 0 || alert.lng != 0)) {
      final dist = GeoMath.haversine(viewerRider.lat, viewerRider.lng, alert.lat, alert.lng);
      if (dist <= closePresenceM) return false;
    }
    return true;
  }

  /// Returns the name of a rider currently marked `WITH_THEM` on [alert], or null.
  static String? withThemRiderName(SosAlertModel alert, Map<String, RiderModel> riders) {
    for (final r in alert.responders) {
      if (r.kind == SosResponseKind.withThem) {
        final liveName = (riders[r.userId]?.name ?? r.name).trim();
        return liveName.isNotEmpty ? liveName : 'nearby rider';
      }
    }
    return null;
  }

  /// Rule 8: dead-zone queued SOS gate.
  static LateSosEvaluation evaluateLateSos({
    required int queuedForMs,
    required double movedSinceM,
    required double speedKmh,
    bool confirmedLate = false,
  }) {
    final isLate = queuedForMs > lateQueuedMs && movedSinceM > lateMovedM;
    if (!isLate || confirmedLate || speedKmh < lateDirectMaxKmh) {
      return LateSosEvaluation(
        decision: LateSosDecision.sendDirect,
        queuedForMs: queuedForMs,
        movedSinceM: movedSinceM,
        speedKmh: speedKmh,
        isLate: isLate,
      );
    }
    if (speedKmh > latePromptMinKmh) {
      return LateSosEvaluation(
        decision: LateSosDecision.promptChecking,
        queuedForMs: queuedForMs,
        movedSinceM: movedSinceM,
        speedKmh: speedKmh,
        isLate: true,
      );
    }
    return LateSosEvaluation(
      decision: LateSosDecision.sendDirect,
      queuedForMs: queuedForMs,
      movedSinceM: movedSinceM,
      speedKmh: speedKmh,
      isLate: true,
    );
  }
}

/// Approved Calm Alerts on-screen, voice, and SMS strings (§5).
class CalmAlertCopy {
  CalmAlertCopy._();

  // v3.62 QA6: these texts showed the full name ("QA Rookie") or a bare "QA". They use the short safety name
  // (StatusText.safetyName: "QA R.", "K. Srinivas" -> "Srinivas", never a surname); [_s] starts a sentence.
  static String _s(String name) {
    final n = StatusText.safetyName(name);
    return n.isEmpty ? 'A rider' : n;
  }

  static String _m(String name) {
    final n = StatusText.safetyName(name);
    return n.isEmpty ? 'the rider' : n;
  }

  // Countdown card (Main)
  static const String mainTitle = 'Possible fall. Are you OK?';
  static const String mainBody = "Your phone felt a hard jolt. If you don't answer, we ask for help when the timer ends.";
  static const String mainOkButton = "I'm OK, cancel";
  static const String mainHelpButton = 'Get help now';
  static String checkingOnYou(String checkerName) => '$checkerName is checking on you';

  // Nearby peer ask card (NearbyAsk)
  static String nearbyAskTitle(String riderName) => '${_s(riderName)} may have fallen. Close to you';
  static const String nearbyAskBody = 'You are the closest rider. Confirm only if you can see them.';
  static const String askOkButton = 'OK, riding';
  static const String askHelpButton = 'Needs help';
  static const String askCantSeeButton = "Can't see them";
  static const String nearestGoTitle = "No one saw him. Go help.";
  static const String rollUpHint = 'Slow or stopped. Ride closer or ask another rider to confirm.';

  // Veto window (Veto)
  static String vetoTitle(String checkerName, int secondsLeft) => '$checkerName says you are safe. Closing in ${secondsLeft}s.';
  static const String vetoKeepButton = 'Keep it open';
  static const String vetoOkButton = "Yes, I'm safe";

  // Pack-wide 1-line banners (PackCalm / PackGreen)
  static String packCalmBanner(String riderName, String? checkerName) {
    final c = (checkerName ?? '').trim();
    return c.isEmpty
        ? 'Checking on ${_m(riderName)}. Hold steady.'
        : 'Checking on ${_m(riderName)}. $c is closest. Hold steady.';
  }

  static String packGreenBanner(String riderName, {String? checkerName}) {
    final c = (checkerName ?? '').trim();
    return c.isEmpty ? '${_s(riderName)} is safe. Keep riding.' : '${_s(riderName)} is safe, confirmed by $c. Keep riding.';
  }

  // Pack Red & NearestGo
  static String packRedTitle(String riderName, String distanceText) =>
      distanceText.isEmpty ? '${_s(riderName)} needs help' : '${_s(riderName)} needs help. $distanceText';
  static const String packRedFollowHint = 'Tap to navigate. Stay safe on the road.';
  static const String nearestGoFollowHint = 'You are nearest. Follow the green route.';

  // Late SOS modal (LateSos)
  static String lateSosTitle(int secAgo) {
    if (secAgo >= 60) {
      final min = (secAgo / 60).round();
      return 'Queued alert from $min min ago. Send now?';
    }
    return 'Queued alert from ${secAgo}s ago. Send now?';
  }

  static const String lateSosSendButton = 'Need help';
  static const String lateSosSafeButton = "I'm safe";

  // Guarded close sheet (GuardedClose)
  static String guardedCloseTitle(String riderName) => 'Confirm ${_m(riderName)} is safe';
  static String guardedCloseAskRider(String withThemName) => 'Ask ${_m(withThemName)} (with them)';
  static const String guardedCloseAskFallback = 'Ask nearby rider';
  static const String guardedCloseInPerson = 'I confirmed it in person';
  static const String guardedCloseInPersonBusy = 'Telling the group you are with them...';

  /// v3.62 audit: "I confirmed it in person" could not record my presence, or the gateway still refused the close.
  static String guardedCloseInPersonFailed(String name) {
    return 'Could not close the SOS. Ask ${_m(name)} or wait for them.';
  }

  // Voice lines (§5)
  static String voiceAsk(String riderName) => '${_s(riderName)} may have fallen. Is he okay?';
  static const String voiceVeto = 'Closing your alert. Hold to keep open.';
  static String voiceClear(String riderName) => '${_s(riderName)} is safe. Keep riding.';

  // All-clear SMS (§5)
  static String allClearSms({required String name, String? checkerName, required DateTime at}) {
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    final cleanName = name.trim().isEmpty ? 'Rider' : name.trim();
    final c = (checkerName ?? '').trim();
    final confirmation = c.isNotEmpty ? 'confirmed by $c' : 'cancelled by rider';
    return 'CoRoute ALL CLEAR: $cleanName is safe. It was a false alarm, $confirmation at $hh:$mm. No action needed. The location link is now off.';
  }
}

/// Outcome of a remote non-owner attempt to close an open SOS (Rule 7).
/// v3.62: [stillOpen] = accepted but nothing closed yet (during CHECKING a "handled" is only an OK vote).
enum CloseSosOutcome { closed, vetoStarted, guardedNeedsPresence, failed, stillOpen }

/// Pack-wide green banner when a rider is cleared (auto-fades after 20 s).
class CalmClearNotice {
  final String alertId;
  final String userId;
  final String riderName;
  final String? checkerName;
  final int clearedAtMs;
  final int expiresAtMs;

  const CalmClearNotice({
    required this.alertId,
    required this.userId,
    required this.riderName,
    this.checkerName,
    required this.clearedAtMs,
    required this.expiresAtMs,
  });
}

/// Server 403 CLOSE_NEEDS_PRESENCE prompt model for far-away non-owners (Rule 7).
class GuardedClosePrompt {
  final String alertId;
  final String riderName;
  final String? withThemName;

  const GuardedClosePrompt({
    required this.alertId,
    required this.riderName,
    this.withThemName,
  });
}

/// Owner prompt when a distant rider taps "Ask `<owner>`" (`SOS_ASK_OK`).
class AskOkNotice {
  final String alertId;
  final String byUserId;
  final String byName;
  final int atMs;

  const AskOkNotice({
    required this.alertId,
    required this.byUserId,
    required this.byName,
    required this.atMs,
  });
}

/// Rule 8 dead-zone queued SOS confirmation model (>30 s, >250 m, >20 km/h).
class LateSosPrompt {
  final String clientId;
  final String groupId;
  final int queuedSec;
  final double movedSinceM;
  final double speedKmh;
  final int askedAtMs;

  const LateSosPrompt({
    required this.clientId,
    required this.groupId,
    required this.queuedSec,
    required this.movedSinceM,
    required this.speedKmh,
    required this.askedAtMs,
  });
}
