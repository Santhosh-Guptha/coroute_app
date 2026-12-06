import 'medical_info.dart';
import 'network_models.dart';
import 'network_wire.dart';
import 'safety_wire.dart';

class SosAlertModel {
  final String alertId;
  final String userId;
  final String userName;
  final double lat;
  final double lng;
  final String alertType; // 'EMERGENCY', 'CRASH_OR_EMERGENCY', 'CRASH', 'MEDICAL', 'MECHANICAL', 'POLICE'
  final int timestamp;
  final bool resolved;

  /// Set by the phone that raised it, so a retried SOS is recognised (empty for older alerts).
  final String clientId;

  /// Raised automatically (crash detection), not by a button press.
  final bool auto;

  /// Speed just before the impact (crash alerts only).
  final double? speedBeforeKmh;

  /// Impact strength in g (crash alerts only).
  final double? impactG;

  /// When it happened on the rider's phone (epoch ms); the raise time for older alerts.
  final int occurredAt;

  /// Riders who answered "I'm going" / "I'm with them".
  final List<SosResponder> responders;

  /// The rider's medical details, sent by the gateway only while the alert is open.
  final MedicalInfo? medical;

  // ---- 3.15 EmergencyEvent fields (all optional; a 3.14 gateway sends none of them).
  /// Server status; null from an older gateway (see [effectiveStatus]).
  final EmergencyStatus? status;
  final EmergencySource? source;
  final EmergencySeverity? severity;

  /// Last known heading (degrees), speed (km/h) and GPS accuracy (m) of the rider.
  final double? heading;
  final double? speedKmh;
  final double? accuracyM;

  /// Last time the rider's position or the status changed (epoch ms).
  final int? lastUpdateAt;

  /// Who reported it, for a "Rider down" report by another rider ('' otherwise).
  final String reportedBy;
  final String reportedByName;

  /// The search for nearby riders (memory only on the server, sent while open).
  final EmergencyNetwork? network;

  /// The nearest rider of my group to the emergency.
  final OwnNearest? ownNearest;

  /// 3.16: the nearest hospital the server found (HIGH/CRITICAL alerts, when it could).
  final NearbyPlace? nearestHospital;

  /// 3.16: the live emergency link state (`liveLink {expiresAt, revokedAt}`), 0 when none.
  /// The token itself is never sent to the group (see [LiveLink] in ConvoyService).
  final int liveLinkExpiresAt;
  final int liveLinkRevokedAt;

  SosAlertModel({
    required this.alertId,
    required this.userId,
    required this.userName,
    required this.lat,
    required this.lng,
    this.alertType = 'EMERGENCY',
    required this.timestamp,
    this.resolved = false,
    this.clientId = '',
    this.auto = false,
    this.speedBeforeKmh,
    this.impactG,
    int? occurredAt,
    this.responders = const [],
    this.medical,
    this.status,
    this.source,
    this.severity,
    this.heading,
    this.speedKmh,
    this.accuracyM,
    this.lastUpdateAt,
    this.reportedBy = '',
    this.reportedByName = '',
    this.network,
    this.ownNearest,
    this.nearestHospital,
    this.liveLinkExpiresAt = 0,
    this.liveLinkRevokedAt = 0,
    this.level,
    this.check,
    this.pendingClose,
    this.frequentFalseAlarms = 0,
  }) : occurredAt = occurredAt ?? timestamp;

  /// v3.62 part D (item 30): how many of their own SOS this rider cancelled in the 24 h before this one, sent by the
  /// gateway to the Lead only, and only at 3 or more (0 otherwise). A note for the Lead: the SOS is real and loud as ever.
  final int frequentFalseAlarms;

  /// v3.58.2 Calm Alerts state.
  final String? level;
  final CalmCheckState? check;
  final CalmPendingClose? pendingClose;

  bool get isChecking => level == 'CHECKING' || status == EmergencyStatus.checking;

  bool get isCrash => alertType == SosTypes.crash;

  /// The status, or for an alert from an older gateway: resolved, else assistance requested.
  EmergencyStatus get effectiveStatus => status ?? (resolved ? EmergencyStatus.resolved : EmergencyStatus.assistanceRequested);

  /// Where it came from; for an older alert: crash detection when automatic, else manual.
  EmergencySource get effectiveSource => source ?? (auto ? EmergencySource.crashAuto : EmergencySource.manual);

  /// Most recent known time of the rider's position ([lastUpdateAt], else the raise time).
  int get lastKnownAt => lastUpdateAt ?? timestamp;

  /// Reported by another rider ("Rider down here"), not raised by the rider themself.
  bool get isReport => effectiveSource == EmergencySource.memberReport || effectiveSource == EmergencySource.nearbyReport;

  /// A live emergency link exists and was not revoked (as the server told the group).
  bool liveLinkActiveAt(int nowMs) => liveLinkExpiresAt > nowMs && liveLinkRevokedAt == 0;

  /// A (possible) accident: crash, crash detection or a rider reported down.
  bool get isAccident =>
      alertType == SosTypes.crash || alertType == SosTypes.riderDown || effectiveSource == EmergencySource.crashAuto || effectiveSource == EmergencySource.needHelp;

  SosAlertModel copyWith({
    String? alertId,
    String? userId,
    String? userName,
    double? lat,
    double? lng,
    String? alertType,
    int? timestamp,
    bool? resolved,
    String? clientId,
    bool? auto,
    double? speedBeforeKmh,
    double? impactG,
    int? occurredAt,
    List<SosResponder>? responders,
    MedicalInfo? medical,
    bool clearMedical = false,
    EmergencyStatus? status,
    EmergencySource? source,
    EmergencySeverity? severity,
    double? heading,
    double? speedKmh,
    double? accuracyM,
    int? lastUpdateAt,
    String? reportedBy,
    String? reportedByName,
    EmergencyNetwork? network,
    OwnNearest? ownNearest,
    bool clearOwnNearest = false,
    NearbyPlace? nearestHospital,
    int? liveLinkExpiresAt,
    int? liveLinkRevokedAt,
    String? level,
    CalmCheckState? check,
    bool clearCheck = false,
    CalmPendingClose? pendingClose,
    bool clearPendingClose = false,
    int? frequentFalseAlarms,
  }) {
    return SosAlertModel(
      alertId: alertId ?? this.alertId,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      alertType: alertType ?? this.alertType,
      timestamp: timestamp ?? this.timestamp,
      resolved: resolved ?? this.resolved,
      clientId: clientId ?? this.clientId,
      auto: auto ?? this.auto,
      speedBeforeKmh: speedBeforeKmh ?? this.speedBeforeKmh,
      impactG: impactG ?? this.impactG,
      occurredAt: occurredAt ?? this.occurredAt,
      responders: responders ?? this.responders,
      medical: clearMedical ? null : (medical ?? this.medical),
      status: status ?? this.status,
      source: source ?? this.source,
      severity: severity ?? this.severity,
      heading: heading ?? this.heading,
      speedKmh: speedKmh ?? this.speedKmh,
      accuracyM: accuracyM ?? this.accuracyM,
      lastUpdateAt: lastUpdateAt ?? this.lastUpdateAt,
      reportedBy: reportedBy ?? this.reportedBy,
      reportedByName: reportedByName ?? this.reportedByName,
      network: network ?? this.network,
      ownNearest: clearOwnNearest ? null : (ownNearest ?? this.ownNearest),
      nearestHospital: nearestHospital ?? this.nearestHospital,
      liveLinkExpiresAt: liveLinkExpiresAt ?? this.liveLinkExpiresAt,
      liveLinkRevokedAt: liveLinkRevokedAt ?? this.liveLinkRevokedAt,
      level: level ?? this.level,
      check: clearCheck ? null : (check ?? this.check),
      pendingClose: clearPendingClose ? null : (pendingClose ?? this.pendingClose),
      frequentFalseAlarms: frequentFalseAlarms ?? this.frequentFalseAlarms,
    );
  }

  Map<String, dynamic> toJson() {
    final med = medical;
    return {
      'alertId': alertId,
      'userId': userId,
      'userName': userName,
      'lat': lat,
      'lng': lng,
      'alertType': alertType,
      'timestamp': timestamp,
      'resolved': resolved,
      if (clientId.isNotEmpty) 'clientId': clientId,
      if (auto) 'auto': true,
      if (speedBeforeKmh != null || impactG != null)
        'details': {'speedBeforeKmh': ?speedBeforeKmh, 'impactG': ?impactG},
      'occurredAt': occurredAt,
      if (responders.isNotEmpty) 'responders': [for (final r in responders) r.toJson()],
      if (med != null && !med.isEmpty) 'medical': med.toJson(),
      'status': ?status?.wire,
      'source': ?source?.wire,
      'severity': ?severity?.wire,
      'heading': ?heading,
      'speedKmh': ?speedKmh,
      'accuracyM': ?accuracyM,
      'lastUpdateAt': ?lastUpdateAt,
      if (reportedBy.isNotEmpty) 'reportedBy': reportedBy,
      if (reportedByName.isNotEmpty) 'reportedByName': reportedByName,
      'network': ?network?.toJson(),
      'ownNearest': ?ownNearest?.toJson(),
      'nearestHospital': ?nearestHospital?.toJson(),
      if (liveLinkExpiresAt > 0) 'liveLink': {'expiresAt': liveLinkExpiresAt, 'revokedAt': liveLinkRevokedAt},
      if (level != null) 'level': level,
      if (check != null) 'check': check!.toJson(),
      if (pendingClose != null) 'pendingClose': pendingClose!.toJson(),
      if (frequentFalseAlarms > 0) 'frequentFalseAlarms': frequentFalseAlarms,
    };
  }

  factory SosAlertModel.fromJson(Map<String, dynamic> json) {
    final details = json['details'] is Map ? Map<String, dynamic>.from(json['details'] as Map) : const <String, dynamic>{};
    double? toD(Object? v) => v is num ? v.toDouble() : null;
    final timestamp = (json['timestamp'] as num?)?.toInt() ?? 0;
    final link = json['liveLink'] is Map ? json['liveLink'] as Map : const {};
    return SosAlertModel(
      alertId: json['alertId'] ?? '',
      userId: json['userId'] ?? '',
      userName: json['userName'] ?? '',
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
      alertType: json['alertType'] ?? 'EMERGENCY',
      timestamp: timestamp,
      resolved: json['resolved'] == true,
      clientId: json['clientId']?.toString() ?? '',
      auto: json['auto'] == true,
      speedBeforeKmh: toD(details['speedBeforeKmh']) ?? toD(json['speedBeforeKmh']),
      impactG: toD(details['impactG']) ?? toD(json['impactG']),
      occurredAt: (json['occurredAt'] as num?)?.toInt() ?? timestamp,
      responders: SosResponder.listFrom(json['responders']),
      medical: MedicalInfo.fromJson(json['medical']),
      status: EmergencyStatus.fromWire(json['status']?.toString()),
      source: EmergencySource.fromWire(json['source']?.toString()),
      severity: EmergencySeverity.fromWire(json['severity']?.toString()),
      heading: toD(json['heading']),
      speedKmh: toD(json['speedKmh']),
      accuracyM: toD(json['accuracyM']),
      lastUpdateAt: toD(json['lastUpdateAt'])?.toInt(),
      reportedBy: json['reportedBy']?.toString() ?? '',
      reportedByName: json['reportedByName']?.toString() ?? '',
      network: EmergencyNetwork.fromJson(json['network']),
      ownNearest: OwnNearest.fromJson(json['ownNearest']),
      nearestHospital: NearbyPlace.fromJson(json['nearestHospital']),
      liveLinkExpiresAt: (link['expiresAt'] as num?)?.toInt() ?? 0,
      liveLinkRevokedAt: (link['revokedAt'] as num?)?.toInt() ?? 0,
      level: json['level']?.toString(),
      check: CalmCheckState.fromJson(json['check']),
      pendingClose: CalmPendingClose.fromJson(json['pendingClose']),
      frequentFalseAlarms: ((json['frequentFalseAlarms'] as num?)?.toInt() ?? 0).clamp(0, 99),
    );
  }
}

class CalmCheckVoteEntry {
  final String userId;
  final String userName;
  final String vote;
  final int at;

  const CalmCheckVoteEntry({
    required this.userId,
    required this.userName,
    required this.vote,
    required this.at,
  });

  Map<String, dynamic> toJson() => {'userId': userId, 'userName': userName, 'vote': vote, 'at': at};

  static CalmCheckVoteEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final uid = raw['userId']?.toString() ?? '';
    final vote = raw['vote']?.toString() ?? '';
    if (uid.isEmpty || vote.isEmpty) return null;
    return CalmCheckVoteEntry(
      userId: uid,
      userName: raw['userName']?.toString() ?? '',
      vote: vote,
      at: (raw['at'] as num?)?.toInt() ?? 0,
    );
  }
}

class CalmCheckState {
  final List<String> asked;
  final int deadlineAt;
  final int vetoUntil;
  final String vetoBy;
  final bool rollUpRequired;
  final int rollUpAt;
  final String checkerId;
  final String checkerName;
  final List<CalmCheckVoteEntry> votes;

  const CalmCheckState({
    this.asked = const [],
    this.deadlineAt = 0,
    this.vetoUntil = 0,
    this.vetoBy = '',
    this.rollUpRequired = false,
    this.rollUpAt = 0,
    this.checkerId = '',
    this.checkerName = '',
    this.votes = const [],
  });

  Map<String, dynamic> toJson() => {
        if (asked.isNotEmpty) 'asked': asked,
        if (deadlineAt > 0) 'deadlineAt': deadlineAt,
        if (vetoUntil > 0) 'vetoUntil': vetoUntil,
        if (vetoBy.isNotEmpty) 'vetoBy': vetoBy,
        if (rollUpRequired) 'rollUpRequired': true,
        if (rollUpAt > 0) 'rollUpAt': rollUpAt,
        if (checkerId.isNotEmpty) 'checkerId': checkerId,
        if (checkerName.isNotEmpty) 'checkerName': checkerName,
        if (votes.isNotEmpty) 'votes': [for (final v in votes) v.toJson()],
      };

  static CalmCheckState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return CalmCheckState(
      asked: [for (final x in (raw['asked'] as List? ?? const [])) if (x != null) x.toString()],
      deadlineAt: (raw['deadlineAt'] as num?)?.toInt() ?? 0,
      vetoUntil: (raw['vetoUntil'] as num?)?.toInt() ?? 0,
      vetoBy: raw['vetoBy']?.toString() ?? '',
      rollUpRequired: raw['rollUpRequired'] == true,
      rollUpAt: (raw['rollUpAt'] as num?)?.toInt() ?? 0,
      checkerId: raw['checkerId']?.toString() ?? '',
      checkerName: raw['checkerName']?.toString() ?? '',
      votes: [for (final v in (raw['votes'] as List? ?? const [])) ?CalmCheckVoteEntry.fromJson(v)],
    );
  }
}

class CalmPendingClose {
  final int at;
  final String by;
  final String byName;
  final String reason;
  final int vetoUntil;

  const CalmPendingClose({
    required this.at,
    required this.by,
    required this.byName,
    required this.reason,
    required this.vetoUntil,
  });

  Map<String, dynamic> toJson() => {
        'at': at,
        'by': by,
        'byName': byName,
        'reason': reason,
        'vetoUntil': vetoUntil,
      };

  static CalmPendingClose? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final vetoUntil = (raw['vetoUntil'] as num?)?.toInt() ?? 0;
    if (vetoUntil <= 0) return null;
    return CalmPendingClose(
      at: (raw['at'] as num?)?.toInt() ?? 0,
      by: raw['by']?.toString() ?? '',
      byName: raw['byName']?.toString() ?? '',
      reason: raw['reason']?.toString() ?? '',
      vetoUntil: vetoUntil,
    );
  }
}
