import 'dart:math' as math;

/// v3.64 B15: "Download map around me" (pure).
///
/// After the first sign-in (and then once every [every]) the map around the rider's last known position is saved
/// in the background so the first ride, and riding in a dead zone near home, has a map. Rules:
///  * never during a live ride, an SOS or a crash countdown ([safetyBusy]);
///  * only with the setting on, a last known position (no permission prompt: without permission it waits),
///    on Wi-Fi (or mobile data when the rider allowed it), with battery above [minBattery] % or charging;
///  * a skipped run is checked again later (the caller asks on app start / resume, at most every [checkEvery]);
///  * a moved rider (more than [movedKm] from the last saved area) gets a new area even before the month is over.
enum MapAroundMeSkip { off, notDue, safetyBusy, noLocation, noNetwork, mobileData, lowBattery }

class MapAroundMeDecision {
  const MapAroundMeDecision.run() : skip = null;
  const MapAroundMeDecision.skip(MapAroundMeSkip this.skip);
  final MapAroundMeSkip? skip;
  bool get shouldRun => skip == null;
}

class MapAroundMe {
  const MapAroundMe._();

  static const Duration every = Duration(days: 30);
  static const Duration checkEvery = Duration(hours: 1);
  static const int minBattery = 30;
  static const double movedKm = 40;
  static const double radiusKm = 25;
  static const int maxTiles = 3500;

  /// Zoom -> radius (km) around the point. Wide context zooms cover the whole 25 km; the street zooms only the
  /// nearer part (the far street detail would cost most of the tiles for little use).
  static const Map<int, double> zoomRadiusKm = {9: 25, 10: 25, 11: 25, 12: 25, 13: 15, 14: 8, 15: 4};

  static MapAroundMeDecision decide({
    required bool enabled,
    required int nowMs,
    required int lastRunMs, // 0 = never
    double? lastLat,
    double? lastLng,
    required bool safetyBusy,
    double? lat,
    double? lng,
    required String network, // 'wifi' | 'mobile' | 'none'
    required bool mobileAllowed,
    required int batteryPct, // -1 unknown
    required bool charging,
  }) {
    if (!enabled) return const MapAroundMeDecision.skip(MapAroundMeSkip.off);
    if (safetyBusy) return const MapAroundMeDecision.skip(MapAroundMeSkip.safetyBusy);
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) {
      return const MapAroundMeDecision.skip(MapAroundMeSkip.noLocation);
    }
    final moved = lastLat != null && lastLng != null && distanceKm(lat, lng, lastLat, lastLng) > movedKm;
    final due = lastRunMs <= 0 || nowMs - lastRunMs >= every.inMilliseconds || moved;
    if (!due) return const MapAroundMeDecision.skip(MapAroundMeSkip.notDue);
    if (network == 'none') return const MapAroundMeDecision.skip(MapAroundMeSkip.noNetwork);
    if (network != 'wifi' && !mobileAllowed) return const MapAroundMeDecision.skip(MapAroundMeSkip.mobileData);
    if (!charging && batteryPct >= 0 && batteryPct <= minBattery) {
      return const MapAroundMeDecision.skip(MapAroundMeSkip.lowBattery);
    }
    return const MapAroundMeDecision.run();
  }

  /// Web Mercator tile of a point.
  static (int, int) tileOf(double lat, double lng, int z) {
    final n = 1 << z;
    final x = ((lng + 180) / 360 * n).floor();
    final latR = lat.clamp(-85.05112878, 85.05112878) * math.pi / 180;
    final y = ((1 - math.log(math.tan(latR) + 1 / math.cos(latR)) / math.pi) / 2 * n).floor();
    return (x.clamp(0, n - 1).toInt(), y.clamp(0, n - 1).toInt());
  }

  /// The tiles to save around ([lat], [lng]), wide zooms first, at most [cap]. When the plan is over the cap the
  /// street zooms shrink first (never the context zooms), so the map is always usable.
  static List<(int, int, int)> tiles(double lat, double lng, {int cap = maxTiles}) {
    final radii = Map<int, double>.of(zoomRadiusKm);
    var out = _tiles(lat, lng, radii);
    var guard = 0;
    while (out.length > cap && guard++ < 20) {
      final z = (radii.keys.toList()..sort()).last;
      final r = radii[z]!;
      if (r <= 1) {
        radii.remove(z);
      } else {
        radii[z] = r / 2;
      }
      out = _tiles(lat, lng, radii);
    }
    return out.length > cap ? out.sublist(0, cap) : out;
  }

  static List<(int, int, int)> _tiles(double lat, double lng, Map<int, double> radii) {
    final out = <(int, int, int)>[];
    final zooms = radii.keys.toList()..sort();
    final cosLat = math.cos(lat.clamp(-85.0, 85.0) * math.pi / 180).abs();
    for (final z in zooms) {
      final n = 1 << z;
      final kmPerTile = 40075.016686 * cosLat / n;
      final span = (radii[z]! / kmPerTile).ceil();
      final c = tileOf(lat, lng, z);
      for (var dx = -span; dx <= span; dx++) {
        for (var dy = -span; dy <= span; dy++) {
          final x = c.$1 + dx, y = c.$2 + dy;
          if (x < 0 || y < 0 || x >= n || y >= n) continue;
          // Round area: skip the corners outside the radius.
          if ((dx * dx + dy * dy) * kmPerTile * kmPerTile > (radii[z]! + kmPerTile) * (radii[z]! + kmPerTile)) continue;
          out.add((z, x, y));
        }
      }
    }
    return out;
  }

  static double distanceKm(double aLat, double aLng, double bLat, double bLng) {
    const r = 6371.0;
    final dLat = (bLat - aLat) * math.pi / 180;
    final dLng = (bLng - aLng) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(aLat * math.pi / 180) * math.cos(bLat * math.pi / 180) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(h)));
  }
}
