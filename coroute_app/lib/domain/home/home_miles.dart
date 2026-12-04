/// v3.62 Home "Your miles" fix (emulator QA: the card said 3 km / 1 ride while Road cred showed level 4, 5,574
/// points). The card counted only the rides saved on this phone (local trip storage: a reinstall, a second phone or
/// rides before this install are missing). It now shows the rider's totals from the server (GET /me/profile `stats`,
/// the same numbers as Profile's "Your miles"), with the phone's count while they load or when offline.
///
/// Distance and ride count only: never speed, and never a ranking. Pure Dart.
class HomeMiles {
  const HomeMiles({required this.km, required this.rides, required this.fromServer});

  final double km;
  final int rides;

  /// The server's totals were used (false: the phone's own rides, while loading or offline).
  final bool fromServer;

  /// Something to show (the card hides itself at zero rides and zero km).
  bool get hasAny => rides > 0 || km > 0;

  /// [serverKm] / [serverRides] are null until the server answered. Each number never drops below the phone's own
  /// count: a ride that just ended may not have reached the server yet, and the card must not go down when it answers.
  static HomeMiles pick({required double localKm, required int localRides, double? serverKm, int? serverRides}) {
    if (serverKm == null || serverRides == null) return HomeMiles(km: _clean(localKm), rides: localRides < 0 ? 0 : localRides, fromServer: false);
    return HomeMiles(
      km: _clean(serverKm > localKm ? serverKm : localKm),
      rides: serverRides > localRides ? serverRides : (localRides < 0 ? 0 : localRides),
      fromServer: true,
    );
  }

  static double _clean(double v) => v.isFinite && v > 0 ? v : 0;

  /// "5.6k" from 1,000 km, else whole km.
  static String kmLabel(double km) => km >= 1000 ? '${(km / 1000).toStringAsFixed(1)}k' : km.toStringAsFixed(0);
}
