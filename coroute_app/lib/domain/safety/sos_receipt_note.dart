/// v3.57.4 safety audit (S1): what the rider in trouble is told about who has the SOS.
///
/// The gateway counts the phones that received the alarm and raised it (SOS_SEEN, gateway
/// src/sos_receipts.js) and riders who answered. From that and the time since the server confirmed the SOS,
/// this decides one honest line for the SOS sheet. Pure (no clock, no I/O).
///
///  * confirmed by at least one phone: "Alarm reached 2 of 4 riders" (all: "... all 4 riders");
///  * nobody yet, under [warnAfterMs]: "Waiting for riders' phones to confirm...";
///  * nobody after [warnAfterMs] (45 s): urgent, "No rider has confirmed yet. Call 112 or your emergency
///    contact now." The emergency texts to the contacts go out by themselves either way.
class SosReceiptNote {
  const SosReceiptNote(this.text, {this.urgent = false, this.speech});

  final String text;

  /// True for the "nobody confirmed" state: shown as a warning and spoken once.
  final bool urgent;

  /// The line to say once (urgent only).
  final String? speech;

  static const int warnAfterMs = 45000;

  /// [supported]: the gateway counts receipts ('seen1'). [others]: riders in the ride besides me.
  /// [seen] / [total]: the gateway's last SOS_SEEN_BY (null before the first one). [responders]: riders
  /// who answered "I'm going" / "I'm with them". [sinceDeliveredMs]: since the server confirmed my SOS.
  static SosReceiptNote? of({
    required bool supported,
    required int others,
    required int? seen,
    required int? total,
    required int responders,
    required int sinceDeliveredMs,
  }) {
    if (!supported || others <= 0) return null;
    final all = (total != null && total > 0) ? total : others;
    var got = seen ?? 0;
    if (responders > got) got = responders; // an answer proves the rider knows
    if (got > all) got = all;
    if (got > 0) {
      return SosReceiptNote(got >= all ? 'Alarm reached all $all ${all == 1 ? 'rider' : 'riders'}.' : 'Alarm reached $got of $all riders.');
    }
    if (sinceDeliveredMs < warnAfterMs) return const SosReceiptNote("Waiting for riders' phones to confirm...");
    return const SosReceiptNote(
      'No rider has confirmed yet. Call 112 or your emergency contact now.',
      urgent: true,
      speech: 'No rider has confirmed your SOS yet. Call one one two or your emergency contact.',
    );
  }
}
