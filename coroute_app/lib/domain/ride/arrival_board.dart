import 'dart:math' as math;

/// v3.57.7 "Who's on the way" (design boards 8 and 9): each rider's distance and rough ETA to a target (the
/// destination of a destination ride, or the meeting point while a meet-up gathers), who has arrived and who has
/// not started yet. Pure Dart; the cockpit feeds it the riders it already has.
class ArrivalInput {
  final String userId;
  final String name;
  final double? lat;
  final double? lng;
  final double speedKmh;

  /// Epoch ms of the rider's last position (0 = never).
  final int lastSeenMs;

  /// Epoch ms the gateway recorded this rider at the destination (0 = not yet).
  final int arrivedAtMs;

  /// v3.58: optional parking note ("B2 Pillar 4") shared after arriving.
  final String parkingNote;
  const ArrivalInput({
    required this.userId,
    required this.name,
    this.lat,
    this.lng,
    this.speedKmh = 0,
    this.lastSeenMs = 0,
    this.arrivedAtMs = 0,
    this.parkingNote = '',
  });
}

enum ArrivalState { arrived, riding, notStarted }

class ArrivalRow {
  final String userId;
  final String name;
  final ArrivalState state;
  final double? distanceM;
  final int? etaMin;
  final int arrivedAtMs;
  final bool isMe;
  final String parkingNote;
  const ArrivalRow({
    required this.userId,
    required this.name,
    required this.state,
    this.distanceM,
    this.etaMin,
    this.arrivedAtMs = 0,
    this.isMe = false,
    this.parkingNote = '',
  });

  /// "4.1 km away", "Arrived 6:41 PM", "Hasn't started yet".
  String detail(String Function(int ms) clock) => switch (state) {
        ArrivalState.arrived => [
            arrivedAtMs > 0 ? 'Arrived ${clock(arrivedAtMs)}' : 'Here',
            if (parkingNote.isNotEmpty) 'Parked: $parkingNote',
          ].join(' · '),
        ArrivalState.notStarted => "Hasn't started yet",
        ArrivalState.riding => distanceM == null ? 'On the way' : '${ArrivalBoard.distanceLabel(distanceM!)} away',
      };

  /// "9 min", "" for arrived / not started.
  String get etaLabel => state == ArrivalState.riding && etaMin != null ? (etaMin! >= 60 ? '${etaMin! ~/ 60} h ${etaMin! % 60} min' : '$etaMin min') : '';
}

class ArrivalBoard {
  ArrivalBoard._();

  /// Within this of the target counts as arrived even before the gateway said so.
  static const double arrivedM = 150;

  /// A rider with no position for this long, never moved, is "not started".
  static const int staleMs = 10 * 60000;

  static double distanceM(double aLat, double aLng, double bLat, double bLng) {
    const r = 6371000.0, rad = math.pi / 180;
    final dLat = (bLat - aLat) * rad, dLng = (bLng - aLng) * rad;
    final x = math.pow(math.sin(dLat / 2), 2) + math.cos(aLat * rad) * math.cos(bLat * rad) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(x)));
  }

  static String distanceLabel(double m) => m < 1000 ? '${(m / 50).round() * 50} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} km';

  /// Rough minutes to cover [m] straight-line metres: by road (x1.3), at the rider's speed when moving
  /// (15-80 km/h), else 25 km/h in town.
  static int etaMinutes(double m, double speedKmh) {
    final v = speedKmh >= 15 ? speedKmh.clamp(15, 80).toDouble() : 25.0;
    return math.max(1, ((m * 1.3) / (v * 1000 / 60)).round());
  }

  /// The rows, arrived first (by arrival time), then riding by ETA, then not started; my row marked.
  static List<ArrivalRow> rows(List<ArrivalInput> riders, {required double targetLat, required double targetLng, required String myId, required int nowMs}) {
    final out = <ArrivalRow>[];
    for (final r in riders) {
      final hasPos = r.lat != null && r.lng != null && !(r.lat == 0 && r.lng == 0);
      final d = hasPos ? distanceM(r.lat!, r.lng!, targetLat, targetLng) : null;
      final ArrivalState state;
      if (r.arrivedAtMs > 0 || (d != null && d <= arrivedM)) {
        state = ArrivalState.arrived;
      } else if (!hasPos || (r.lastSeenMs > 0 && nowMs - r.lastSeenMs > staleMs && r.speedKmh < 3)) {
        state = ArrivalState.notStarted;
      } else {
        state = ArrivalState.riding;
      }
      out.add(ArrivalRow(
        userId: r.userId,
        name: r.userId == myId ? 'You' : r.name,
        state: state,
        distanceM: d,
        etaMin: state == ArrivalState.riding && d != null ? etaMinutes(d, r.speedKmh) : null,
        arrivedAtMs: r.arrivedAtMs,
        isMe: r.userId == myId,
        parkingNote: r.parkingNote,
      ));
    }
    int order(ArrivalRow x) => x.state.index;
    out.sort((a, b) {
      if (order(a) != order(b)) return order(a).compareTo(order(b));
      if (a.state == ArrivalState.arrived) return (a.arrivedAtMs == 0 ? 1 << 62 : a.arrivedAtMs).compareTo(b.arrivedAtMs == 0 ? 1 << 62 : b.arrivedAtMs);
      if (a.state == ArrivalState.riding) return (a.etaMin ?? 1 << 30).compareTo(b.etaMin ?? 1 << 30);
      return a.name.compareTo(b.name);
    });
    return out;
  }

  /// "1 arrived · 3 riding".
  static String summary(List<ArrivalRow> rows) {
    final a = rows.where((r) => r.state == ArrivalState.arrived).length;
    final r = rows.where((x) => x.state == ArrivalState.riding).length;
    final n = rows.where((x) => x.state == ArrivalState.notStarted).length;
    return [if (a > 0) '$a arrived', if (r > 0) '$r riding', if (n > 0) '$n not started'].join(' · ');
  }
}
