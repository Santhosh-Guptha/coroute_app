// v3.62 club join conditions (contract "Hard rules" and the join-rules / eligibility endpoints, switch `clubJoinRules`).
//
// Pure Dart. A club may only ask for: a minimum rider level, verified km, finished rides, earned Common or Rare
// patches, and a separate "min level to lead" (which never stops anyone joining). Never SOS, crashes, alerts, speed
// or medical data: anything else in a gateway answer is dropped, and [JoinRules.toJson] can only write the allowed
// fields.
import 'badges.dart';
import 'road_cred_levels.dart';

/// The only keys a join condition may use.
class JoinKeys {
  JoinKeys._();
  static const String minLevel = 'minLevel';
  static const String minKm = 'minKm';
  static const String minRides = 'minRides';

  /// One required patch: `badge:<id>`.
  static const String badgePrefix = 'badge:';
  static const String leadMinLevel = 'leadMinLevel';

  static const Set<String> plain = {minLevel, minKm, minRides};

  /// Older or shorter spellings the gateway may use.
  static const Map<String, String> _aliases = {'level': minLevel, 'km': minKm, 'rides': minRides, 'leadLevel': leadMinLevel};

  /// The allowed key for [raw], or null (dropped). `badgeIds` with a single id is read as `badge:<id>`.
  static String? normalise(String raw, {Object? need}) {
    final k = _aliases[raw] ?? raw;
    if (plain.contains(k) || k == leadMinLevel) return k;
    if (k.startsWith(badgePrefix) && RiderBadge.idPattern.hasMatch(k.substring(badgePrefix.length))) return k;
    if ((k == 'badgeIds' || k == 'badge') && need is String && RiderBadge.idPattern.hasMatch(need)) return '$badgePrefix$need';
    return null;
  }

  static bool isAllowed(String key) => normalise(key) == key;
}

/// PUT /crews/:id/join-rules body (admin only).
class JoinRules {
  const JoinRules({this.minLevel, this.minKm, this.minRides, this.badgeIds = const [], this.leadMinLevel, this.allowApprovalOverride = true});

  static const int maxBadges = 5;

  final int? minLevel;
  final int? minKm;
  final int? minRides;
  final List<String> badgeIds;
  final int? leadMinLevel;

  /// Admins can still let a rider in by approval.
  final bool allowApprovalOverride;

  static const JoinRules none = JoinRules();

  bool get isEmpty => (minLevel ?? 1) <= 1 && (minKm ?? 0) <= 0 && (minRides ?? 0) <= 0 && badgeIds.isEmpty;

  static int? _pos(Object? v) {
    final n = readCount(v);
    return n > 0 ? n : null;
  }

  static JoinRules fromJson(Object? j) {
    if (j is! Map) return none;
    final lvl = _pos(j['minLevel']);
    final lead = _pos(j['leadMinLevel']);
    return JoinRules(
      minLevel: lvl?.clamp(1, RoadLevels.rider.length),
      minKm: _pos(j['minKm']),
      minRides: _pos(j['minRides']),
      badgeIds: [
        if (j['badgeIds'] is List)
          for (final b in (j['badgeIds'] as List).take(maxBadges))
            if (b is String && RiderBadge.idPattern.hasMatch(b)) b,
      ],
      leadMinLevel: lead?.clamp(1, RoadLevels.rider.length),
      allowApprovalOverride: j['allowApprovalOverride'] != false,
    );
  }

  /// Only the contract fields. Never anything about SOS, crashes, alerts, speed or medical data.
  Map<String, Object?> toJson() => {
        if (minLevel != null && minLevel! > 1) 'minLevel': minLevel,
        if (minKm != null && minKm! > 0) 'minKm': minKm,
        if (minRides != null && minRides! > 0) 'minRides': minRides,
        if (badgeIds.isNotEmpty) 'badgeIds': badgeIds,
        if (leadMinLevel != null && leadMinLevel! > 1) 'leadMinLevel': leadMinLevel,
        'allowApprovalOverride': allowApprovalOverride,
      };

  /// Why these rules cannot be saved, or null when fine: only Common or Rare patches may be required (epic and
  /// legendary stay a surprise). [catalogue] is the patch list the editor shows.
  static String? problem(JoinRules r, Iterable<RiderBadge> catalogue) {
    if (r.badgeIds.length > maxBadges) return 'Pick at most $maxBadges patches.';
    final tiers = {for (final b in catalogue) b.id: b.tier};
    for (final id in r.badgeIds) {
      final t = tiers[id];
      if (t == null) return 'That patch is not in the list.';
      if (t.isMysteryTier) return 'Epic and Legendary patches stay a surprise, so they can\'t be required.';
    }
    return null;
  }

  /// What a rider would need, in the "Riders will see" preview: "Road rider and up", "1,000 km", "10 finished rides".
  List<String> previewLines({Map<String, String> badgeNames = const {}}) => [
        if ((minLevel ?? 1) > 1) '${RoadLevels.riderName(minLevel!)} and up',
        if ((minKm ?? 0) > 0) '${fmtThousands(minKm!)} km',
        if ((minRides ?? 0) > 0) '${fmtThousands(minRides!)} finished rides',
        for (final b in badgeIds) badgeNames[b] ?? b,
      ];
}

/// One met / unmet condition.
class EligibilityCheck {
  const EligibilityCheck({required this.key, required this.ok, this.need, this.have});
  final String key;
  final bool ok;

  /// The level / km / rides needed, or the patch id.
  final Object? need;

  /// Only for the asking rider (never another rider's numbers).
  final Object? have;

  bool get isBadge => key.startsWith(JoinKeys.badgePrefix);

  /// The same check with its [need] filled from the club's rules (when the gateway sent none).
  EligibilityCheck withNeedFrom(JoinRules rules) {
    if (need != null) return this;
    final n = switch (key) {
      JoinKeys.minLevel => rules.minLevel,
      JoinKeys.minKm => rules.minKm,
      JoinKeys.minRides => rules.minRides,
      JoinKeys.leadMinLevel => rules.leadMinLevel,
      _ => null,
    };
    return n == null ? this : EligibilityCheck(key: key, ok: ok, need: n, have: have);
  }
  String? get badgeId => isBadge ? key.substring(JoinKeys.badgePrefix.length) : null;

  /// "Pack rider or above", "4,000 verified km", "10 finished rides", "Ghats explorer patch".
  /// Without [need] (the contract's `met:[{key, ok}]` carries none; see [withNeedFrom]) a key-only label is used:
  /// "Rider level", "Verified km", "Finished rides", "Patch".
  String label({Map<String, String> badgeNames = const {}}) {
    final n = need;
    if (n == null && !isBadge) {
      return switch (key) {
        JoinKeys.minLevel => 'Rider level',
        JoinKeys.leadMinLevel => 'Level to lead club rides',
        JoinKeys.minKm => 'Verified km',
        _ => 'Finished rides',
      };
    }
    switch (key) {
      case JoinKeys.minLevel:
      case JoinKeys.leadMinLevel:
        return '${RoadLevels.riderName(readCount(n))} or above';
      case JoinKeys.minKm:
        return '${fmtThousands(readCount(n))} verified km';
      case JoinKeys.minRides:
        return '${fmtThousands(readCount(n))} finished rides';
    }
    final id = badgeId ?? '';
    return '${badgeNames[id] ?? id} patch';
  }

  /// "You're a Pack rider", "3,660 so far · 340 km to go", "6 so far · 4 to go", or '' without [have].
  String get youLine {
    final h = have;
    if (h == null) return '';
    switch (key) {
      case JoinKeys.minLevel:
      case JoinKeys.leadMinLevel:
        return "You're a ${RoadLevels.riderName(readCount(h))}";
      case JoinKeys.minKm:
        final gap = readCount(need) - readCount(h);
        return ok || gap <= 0 ? 'You: ${fmtThousands(readCount(h))} km' : '${fmtThousands(readCount(h))} so far · ${fmtThousands(gap)} km to go';
      case JoinKeys.minRides:
        final gap = readCount(need) - readCount(h);
        return ok || gap <= 0 ? 'You: ${fmtThousands(readCount(h))}' : '${fmtThousands(readCount(h))} so far · ${fmtThousands(gap)} to go';
    }
    // v3.62 reconcile: the gateway sends a patch's `have` as 1 / 0 (the phone's own check uses true / false).
    return h == true || (h is num && h >= 1) ? 'On your card' : 'Not earned yet';
  }
}

/// GET /crews/:id/eligibility, or the same worked out on the phone ([ClubEligibility.evaluate]).
class EligibilityResult {
  const EligibilityResult({
    required this.qualifies,
    this.met = const [],
    this.missing = const [],
    this.lead,
    this.member = false,
    this.allowApprovalOverride = true,
    this.rules = JoinRules.none,
  });
  final bool qualifies;
  final List<EligibilityCheck> met;
  final List<EligibilityCheck> missing;

  /// Already in the club.
  final bool member;

  /// The admins can still let the rider in by approval ("Ask the admin anyway").
  final bool allowApprovalOverride;

  /// The club's conditions as the gateway sent them.
  final JoinRules rules;

  /// "Leading club rides: Road captain" (separate: it never stops anyone joining). Null when the club has none.
  final EligibilityCheck? lead;

  static const EligibilityResult open = EligibilityResult(qualifies: true);

  int get total => met.length + missing.length;

  /// "2 of 3 met" / "4 of 4 met".
  String get countLine => '${met.length} of $total met';

  /// "You qualify", "Almost there, 340 km to go" (one km gap), or "Not yet".
  String get headline {
    if (qualifies) return 'You qualify';
    if (missing.length == 1) {
      final m = missing.first;
      if (m.key == JoinKeys.minKm && m.have != null) {
        final gap = readCount(m.need) - readCount(m.have);
        if (gap > 0) return 'Almost there, ${fmtThousands(gap)} km to go';
      }
      return 'Almost there';
    }
    return 'Not yet';
  }

  /// `{qualifies, met:[{key,ok}], missing:[{key,need,have?}]}`. Keys outside the allowed list are dropped.
  ///
  /// v3.62 reconcile with the gateway (crew_routes `GET /crews/:id/eligibility`):
  ///  * `met` lists EVERY check with its `ok`; the failing ones come again in `missing` with `need` / `have`. Each key
  ///    is kept once (the `missing` entry wins), so a failing check is never counted twice;
  ///  * `met` entries carry no `need`: it is filled from the top-level `rules` ([JoinRules]);
  ///  * the lead level is not a check: `canLead` (bool) with `rules.leadMinLevel`;
  ///  * `member` and `allowApprovalOverride` are read too.
  static EligibilityResult fromJson(Object? j) {
    if (j is! Map) return open;
    final rules = JoinRules.fromJson(j['rules']);
    final byKey = <String, EligibilityCheck>{};
    EligibilityCheck? lead;
    void take(Object? raw, bool inMissing) {
      if (raw is! Map) return;
      final key = JoinKeys.normalise(raw['key']?.toString() ?? '', need: raw['need']);
      if (key == null) return;
      final need = raw['need'];
      final have = raw['have'];
      final ok = inMissing ? false : raw['ok'] != false;
      final c = EligibilityCheck(key: key, ok: ok, need: need is num || need is String ? need : null, have: have is num || have is bool ? have : null)
          .withNeedFrom(rules);
      if (key == JoinKeys.leadMinLevel) {
        lead = c;
      } else if (inMissing || !byKey.containsKey(key)) {
        byKey[key] = c;
      }
    }

    if (j['met'] is List) {
      for (final x in j['met'] as List) {
        take(x, false);
      }
    }
    if (j['missing'] is List) {
      for (final x in j['missing'] as List) {
        take(x, true);
      }
    }
    final met = [for (final c in byKey.values) if (c.ok) c];
    final missing = [for (final c in byKey.values) if (!c.ok) c];
    final canLead = j['canLead'];
    if (lead == null && canLead is bool && (rules.leadMinLevel ?? 1) > 1) {
      lead = EligibilityCheck(key: JoinKeys.leadMinLevel, ok: canLead, need: rules.leadMinLevel);
    }
    return EligibilityResult(
      qualifies: j['qualifies'] == true && missing.isEmpty,
      met: met,
      missing: missing,
      lead: lead,
      member: j['member'] == true,
      allowApprovalOverride: j['allowApprovalOverride'] != false,
      rules: rules,
    );
  }
}

class ClubEligibility {
  ClubEligibility._();

  /// The rider against the club's conditions, on the phone (the editor's "231 of 248 would qualify", and a preview
  /// before the gateway answers). Uses verified riding only: level, km, rides and earned patches.
  static EligibilityResult evaluate(JoinRules rules, {required int level, required RiderCounters counters, required Set<String> earnedBadgeIds}) {
    final met = <EligibilityCheck>[];
    final missing = <EligibilityCheck>[];
    void check(String key, Object need, Object have, bool ok) => (ok ? met : missing).add(EligibilityCheck(key: key, ok: ok, need: need, have: have));
    if ((rules.minLevel ?? 1) > 1) check(JoinKeys.minLevel, rules.minLevel!, level, level >= rules.minLevel!);
    if ((rules.minKm ?? 0) > 0) check(JoinKeys.minKm, rules.minKm!, counters.km, counters.km >= rules.minKm!);
    if ((rules.minRides ?? 0) > 0) check(JoinKeys.minRides, rules.minRides!, counters.rides, counters.rides >= rules.minRides!);
    for (final id in rules.badgeIds) {
      final has = earnedBadgeIds.contains(id);
      check('${JoinKeys.badgePrefix}$id', id, has, has);
    }
    final lead = (rules.leadMinLevel ?? 1) > 1
        ? EligibilityCheck(key: JoinKeys.leadMinLevel, ok: level >= rules.leadMinLevel!, need: rules.leadMinLevel, have: level)
        : null;
    return EligibilityResult(qualifies: missing.isEmpty, met: met, missing: missing, lead: lead);
  }
}
