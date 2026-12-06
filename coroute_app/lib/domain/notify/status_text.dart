import '../timeline/timeline_text.dart';

/// One convoy-mate as seen from this phone, for the live status notification.
class StatusMember {
  final String name;
  final double distanceM;

  /// true = ahead of me, false = behind me, null = unknown.
  final bool? ahead;
  final double speedKmh;
  final Duration sinceUpdate;

  /// Set while the member is stopped.
  final Duration? stoppedFor;

  const StatusMember({
    required this.name,
    required this.distanceM,
    this.ahead,
    this.speedKmh = 0,
    this.sinceUpdate = Duration.zero,
    this.stoppedFor,
  });

  bool get noSignal => sinceUpdate >= const Duration(minutes: 2);
}

/// Builds the text of the ongoing trip notification.
///
/// The first line is what a collapsed notification shows: the nearest three
/// riders, then "+N". The expanded notification shows one line per rider and
/// the destination progress. Same input, same text, so the caller can skip
/// redrawing when nothing visible changed.
class StatusText {
  StatusText._();

  static const int collapsedEntries = 3;

  // v3.62 QA5: "QA Captain" and "QA Rookie" were both "QA" in SOS texts. v3.62 privacy review: now "QA C." and
  // "QA R." (never the surname); the rule is in [_firstName], the same as the gateway's shortNameOf.
  // Compact rider lines (the status notification) only: 10 characters, 16 with an initial, cut with ".".
  static String shortName(String name) {
    final (first, initial) = _firstName(name);
    if (first.isEmpty) return '';
    final max = initial ? 16 : 10;
    return first.length <= max ? first : '${first.substring(0, max - 1)}.';
  }

  /// v3.62 review: the name in SOS / crash / incident texts. Never shortened to a stub ("Chandrase."): the same as
  /// the gateway's shortNameOf(name, 20), cut at 20 characters with no ".". '' when there is no name (callers add a
  /// fallback such as 'A rider').
  static String safetyName(String name) {
    final (first, _) = _firstName(name);
    return (first.length <= 20 ? first : first.substring(0, 20)).trim();
  }

  /// v3.62 QA6: [safetyName] with a fallback for no name ("the rider", "A rider", ...), for ride / alert texts that
  /// used the first word only ("Call QA" for "QA Rookie").
  static String safetyNameOr(String? name, String fallback) {
    final n = safetyName(name ?? '');
    return n.isEmpty ? fallback : n;
  }

  /// v3.62 privacy review: never a surname. A first word of punctuation alone ("-") gives the next word, or '' when
  /// there is none (callers add a fallback). An initial ("K.", "K") gives the next word ("K. Srinivas" -> "Srinivas").
  /// A first word of two letters with a next word takes that word's initial ("QA Rookie" -> "QA R.", "Jo Smith" ->
  /// "Jo S."). Otherwise the first word. Same rule as the gateway's shortNameOf. The bool = the "QA R." form.
  static (String, bool) _firstName(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return ('', false);
    final first = words.first;
    final next = words.length > 1 ? words[1] : null;
    final letters = first.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').runes.length;
    if (letters == 0) return (next ?? '', false);
    if ((letters == 1 || first.endsWith('.')) && next != null) return (next, false);
    if (letters <= 2 && next != null) return ('$first ${String.fromCharCode(next.runes.first)}.', true);
    return (first, false);
  }

  /// Distance rounded so the text does not change with every GPS fix.
  static String roundedDistance(double m) {
    if (m < 1000) return '${(m / 50).round() * 50} m';
    if (m < 10000) return '${(m / 1000).toStringAsFixed(1)} km';
    return '${(m / 1000).round()} km';
  }

  static String _relation(StatusMember m) {
    final d = roundedDistance(m.distanceM);
    if (m.ahead == true) return '$d ahead';
    if (m.ahead == false) return '$d behind';
    return d;
  }

  static String _compact(StatusMember m) {
    final n = shortName(m.name);
    if (m.noSignal) return '$n no signal';
    final stopped = m.stoppedFor;
    if (stopped != null && stopped >= const Duration(minutes: 1)) return '$n stopped ${stopped.inMinutes}m';
    return '$n ${_relation(m)}';
  }

  /// Short flag for a rider in the big ride notification: "No signal",
  /// "Stopped 5 min", or '' when nothing is worth flagging.
  static String flagFor(StatusMember m) {
    if (m.noSignal) return 'No signal';
    final stopped = m.stoppedFor;
    if (stopped != null && stopped >= const Duration(minutes: 1)) return 'Stopped ${TimelineText.duration(stopped)}';
    return '';
  }

  static String _ago(Duration d) {
    if (d.inSeconds < 15) return 'now';
    if (d.inMinutes < 1) return '${(d.inSeconds / 10).round() * 10} s ago';
    return '${d.inMinutes} min ago';
  }

  static String _line(StatusMember m) {
    final parts = <String>[_relation(m)];
    final stopped = m.stoppedFor;
    if (m.noSignal) {
      parts.add('no signal');
    } else if (stopped != null && stopped >= const Duration(minutes: 1)) {
      parts.add('stopped ${TimelineText.duration(stopped)}');
    } else {
      parts.add('${m.speedKmh.round()} km/h');
    }
    parts.add(_ago(m.sinceUpdate));
    return '${shortName(m.name)}: ${parts.join(' · ')}';
  }

  /// Returns the notification title and text (first line = collapsed view).
  static ({String title, String text}) build({
    required String convoyName,
    required List<StatusMember> others,
    double? destinationRemainingM,
    String? nextStopName,
    double? nextStopRemainingM,
  }) {
    final sorted = List<StatusMember>.from(others)..sort((a, b) => a.distanceM.compareTo(b.distanceM));
    final riders = sorted.length + 1;
    final title = '$convoyName · $riders rider${riders == 1 ? '' : 's'}';
    if (sorted.isEmpty) {
      return (title: title, text: 'Waiting for your group to join. Share the join code.');
    }
    final head = sorted.take(collapsedEntries).map(_compact).join(' · ');
    final more = sorted.length > collapsedEntries ? ' · +${sorted.length - collapsedEntries}' : '';
    final lines = <String>['$head$more', ...sorted.map(_line)];
    final progress = <String>[];
    if (nextStopName != null && nextStopName.isNotEmpty && nextStopRemainingM != null) {
      progress.add('Next: $nextStopName ${roundedDistance(nextStopRemainingM)}');
    }
    if (destinationRemainingM != null) progress.add('Destination ${roundedDistance(destinationRemainingM)}');
    if (progress.isNotEmpty) lines.add(progress.join(' · '));
    return (title: title, text: lines.join('\n'));
  }
}
