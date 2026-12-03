// v3.62 Road points (RP) ledger (contract "Road points (RP ledger)").
//
// Pure Dart. Road points are bragging rights only: patches, challenges and looks. The point values come from the
// gateway (the admin can change them), so the phone never hard-codes them; it only names the reason in plain words.
// Only a `takeback` (duplicates, hidden reviews) may be negative, and it always carries its reason text. Any other
// negative entry is dropped: safety (SOS, crashes, Calm Alerts, missing-rider checks) never costs a point.
import 'road_cred_levels.dart' show readCount;

enum RpReason {
  rideFinished('ride_finished', 'Finished ride'),
  packTogether('pack_together', 'Kept the pack together'),
  // v3.62 labels match the gateway's REASON_TEXT (gateway/src/road_cred.js).
  checkinsOnTime('checkins_on_time', 'Checked in at every stop'),
  hosted('hosted', 'Hosted the ride'),
  fullPack('full_pack', 'Everyone reached the destination'),
  checklistDone('checklist_done', 'Pre-ride checklist done'),
  helpedRider('helped_rider', 'Helped a stuck rider'),
  inviteRode('invite_rode', 'Invite joined and rode'),
  clubRide('club_ride', 'Club ride bonus'),
  review('review', 'Reviewed a stop'),
  reviewPhoto('review_photo', 'Added a photo'),
  reviewHelpful('review_helpful', 'A rider found your review helpful'),
  kudosReceived('kudos_received', 'Kudos from a rider'),
  voteAward('vote_award', 'Voted in the club awards'),
  setupStep('setup_step', 'Set-up step done'),
  // v3.62 gateway build notes: a new reason for finished challenges.
  challengeDone('challenge_done', 'Challenge done'),
  takeback('takeback', 'Fair play');

  const RpReason(this.wire, this.label);
  final String wire;
  final String label;

  static RpReason? parse(Object? v) {
    final s = '${v ?? ''}'.trim();
    for (final r in values) {
      if (r.wire == s) return r;
    }
    return null;
  }

  /// The plain label for a reason id; an unknown id never shows raw ("Road points").
  static String labelFor(String wire) => parse(wire)?.label ?? 'Road points';
}

/// "+50" / "−10" (a real minus sign, as on the boards).
String fmtRp(int delta) => delta >= 0 ? '+$delta' : '−${-delta}';

/// One ledger entry `{ id, username, at, delta, reason, rideId?, ref? }` (+ `text` on a takeback).
class RpEntry {
  const RpEntry({required this.id, required this.at, required this.delta, required this.reason, this.rideId, this.ref, this.text = ''});
  final String id;
  final int at;
  final int delta;

  /// The gateway's reason id (kept as sent; [label] names it).
  final String reason;
  final String? rideId;
  final String? ref;

  /// The reason text of a takeback ("Duplicate check-in"), or extra words from the gateway ("Farhan marked you").
  final String text;

  RpReason? get kind => RpReason.parse(reason);

  /// "Finished ride", "Duplicate check-in · Fair play".
  /// v3.62 reconcile: the gateway always sends `text` (its own plain label, e.g. "Finished ride" or "Challenge done:
  /// Ride 3 sunrise routes"), so a non-takeback shows that text alone (never "Finished ride · Finished ride"). A
  /// takeback keeps "Fair play" next to its reason, unless the text already starts with it.
  String get label {
    final base = RpReason.labelFor(reason);
    if (text.isEmpty) return base;
    if (kind != RpReason.takeback) return text;
    return text.toLowerCase().startsWith('fair play') ? text : '$text · $base';
  }

  String get amount => fmtRp(delta);

  /// Null for a broken entry, or a negative entry that is not a takeback (a takeback without text shows "Fair play").
  /// v3.62 reconcile: the gateway's history entries are `{at, delta, reason, text, ref?}` with no id; [fallbackId]
  /// (or one made from the time, reason and ref) stands in, so the logbook is never empty for want of an id.
  static RpEntry? fromJson(Object? j, {String? fallbackId}) {
    if (j is! Map) return null;
    final reason = j['reason']?.toString() ?? '';
    var id = (j['id'] ?? j['entryId'])?.toString() ?? '';
    if (id.isEmpty) id = fallbackId ?? '${readCount(j['at'])}:$reason:${j['ref'] ?? ''}';
    final d = j['delta'];
    if (reason.isEmpty || d is! num || !d.isFinite) return null;
    final delta = d.toInt();
    final text = (j['text'] ?? j['note'] ?? '').toString().trim();
    if (delta < 0 && RpReason.parse(reason) != RpReason.takeback) return null;
    final ride = j['rideId']?.toString();
    final ref = j['ref']?.toString();
    return RpEntry(
      id: id,
      at: readCount(j['at']),
      delta: delta,
      reason: reason,
      rideId: ride == null || ride.isEmpty ? null : ride,
      ref: ref == null || ref.isEmpty ? null : ref,
      text: text.length > 120 ? text.substring(0, 120) : text,
    );
  }
}

/// The entries of one ride (or the entries with no ride: reviews, invites, set-up).
class RpRideGroup {
  const RpRideGroup({this.rideId, this.title = '', this.subtitle = '', required this.entries});
  final String? rideId;

  /// "Srisailam ghat run" (from the gateway when it sends one).
  final String title;
  final String subtitle;
  final List<RpEntry> entries;

  int get total => entries.fold(0, (a, e) => a + e.delta);
  int get latestAt => entries.fold(0, (a, e) => e.at > a ? e.at : a);
}

/// GET /me/road-cred/history?before= : one page of the logbook, grouped by ride.
class RpHistoryPage {
  const RpHistoryPage({this.groups = const [], this.nextBefore, this.total});
  final List<RpRideGroup> groups;

  /// Pass as `before` for the next page; null at the end.
  final String? nextBefore;

  /// The rider's total RP, when the gateway includes it.
  final int? total;

  static const RpHistoryPage empty = RpHistoryPage();

  /// Groups entries by ride, newest group first, newest entry first within a group (entries with no ride each make
  /// their own group, so the logbook keeps time order).
  static List<RpRideGroup> group(Iterable<RpEntry> entries) {
    final byRide = <String, List<RpEntry>>{};
    final out = <RpRideGroup>[];
    for (final e in entries) {
      final r = e.rideId;
      if (r == null) {
        out.add(RpRideGroup(entries: [e]));
      } else {
        (byRide[r] ??= []).add(e);
      }
    }
    byRide.forEach((r, list) => out.add(RpRideGroup(rideId: r, entries: list..sort((a, b) => b.at.compareTo(a.at)))));
    out.sort((a, b) => b.latestAt.compareTo(a.latestAt));
    return out;
  }

  /// Takes either `{groups:[{rideId,at,total,entries}], next}` (the gateway: `next` is the `at` of the oldest entry,
  /// a number) or a flat `{entries:[...], next}`. An empty page is the end (the gateway sends `next: null` only then).
  static RpHistoryPage fromJson(Object? j) {
    if (j is! Map) return empty;
    var next = (j['next'] ?? j['nextBefore'] ?? j['before'])?.toString();
    final total = j['total'] is num ? (j['total'] as num).toInt() : null;
    var seq = 0;
    List<RpEntry> entries(Object? raw) => [if (raw is List) for (final x in raw) ?RpEntry.fromJson(x, fallbackId: 'e${seq++}:${x is Map ? x['at'] : ''}')];
    if (j['groups'] is List) {
      final groups = <RpRideGroup>[];
      for (final g in j['groups'] as List) {
        if (g is! Map) continue;
        final list = entries(g['entries']);
        if (list.isEmpty) continue;
        final r = g['rideId']?.toString();
        groups.add(RpRideGroup(rideId: r == null || r.isEmpty ? null : r, title: g['title']?.toString() ?? '', subtitle: g['subtitle']?.toString() ?? '', entries: list));
      }
      if (groups.isEmpty) next = null;
      return RpHistoryPage(groups: groups, nextBefore: next == null || next.isEmpty ? null : next, total: total);
    }
    return RpHistoryPage(groups: group(entries(j['entries'])), nextBefore: next == null || next.isEmpty ? null : next, total: total);
  }
}
