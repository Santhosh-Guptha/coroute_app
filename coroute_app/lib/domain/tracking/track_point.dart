/// One GPS fix as recorded on the phone.
class TrackPoint {
  final int ts; // epoch ms
  final double lat;
  final double lng;
  final double speedKmh;
  final double accuracyM;

  /// 3.55 high-altitude care: GPS altitude in metres when the fix had one (null = unknown).
  /// v3.62 climb: also stored in the track queue and uploaded (chunk `alt`), with [altAccM].
  final double? altM;

  /// v3.62 climb: vertical accuracy of [altM] in metres (null = the phone did not report one).
  final double? altAccM;

  const TrackPoint({
    required this.ts,
    required this.lat,
    required this.lng,
    this.speedKmh = 0,
    this.accuracyM = 0,
    this.altM,
    this.altAccM,
  });

  Map<String, dynamic> toJson() => {'ts': ts, 'lat': lat, 'lng': lng, 'v': speedKmh, 'acc': accuracyM, 'alt': ?altM, 'altAcc': ?altAccM};

  factory TrackPoint.fromJson(Map<String, dynamic> j) => TrackPoint(
        ts: (j['ts'] as num).toInt(),
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        speedKmh: (j['v'] as num?)?.toDouble() ?? 0,
        accuracyM: (j['acc'] as num?)?.toDouble() ?? 0,
        altM: (j['alt'] as num?)?.toDouble(),
        altAccM: (j['altAcc'] as num?)?.toDouble(),
      );
}
