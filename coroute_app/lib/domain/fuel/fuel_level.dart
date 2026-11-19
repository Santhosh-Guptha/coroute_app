import 'dart:math' as math;

/// v3.64 fuel round (docs/scenarios_fuel_perf_safety_v364.md, A1-A20). Pure Dart: no Flutter, no I/O, clock passed in.
///
/// The phone has no fuel sensor. What it knows: the range at the last confirmation (a fill, the rider's gauge
/// answer, or "On reserve") and the km ridden since, counted from every ride's fixes. Rides the app did not see
/// (riding without CoRoute) are unknown, so a long break between rides widens the band and, after a while,
/// asks the rider for the gauge again instead of assuming a full tank.

/// The rider's one-tap gauge answer (A1, A5).
enum GaugeLevel { full, threeQuarter, half, quarter, reserve }

extension GaugeLevelX on GaugeLevel {
  /// Share of the tank (before the reserve rules); reserve is handled separately.
  double get fraction => switch (this) {
        GaugeLevel.full => 1.0,
        GaugeLevel.threeQuarter => 0.75,
        GaugeLevel.half => 0.5,
        GaugeLevel.quarter => 0.25,
        GaugeLevel.reserve => 0.0,
      };

  String get label => switch (this) {
        GaugeLevel.full => 'Full',
        GaugeLevel.threeQuarter => '3/4',
        GaugeLevel.half => '1/2',
        GaugeLevel.quarter => '1/4',
        GaugeLevel.reserve => 'Reserve',
      };

  String get wire => name;

  static GaugeLevel? parse(String? v) {
    for (final g in GaugeLevel.values) {
      if (g.name == v) return g;
    }
    return null;
  }
}

/// How sure the estimate is.
enum FuelConfidence {
  /// Never confirmed on this bike: no number is shown; the app asks for the gauge.
  unknown,

  /// Confirmed recently and every km since was seen.
  confirmed,

  /// Confirmed, but rides happened that the app may not have seen, or it is old.
  estimated,
}

/// Fuel left in km at a gauge level: litres mode uses the tank, the simple mode the full range.
/// [reserveKm] is the distance the reserve gives (litres: reserveL x mileage; simple: reserveKm).
double kmAtGauge(GaugeLevel g, {required double fullRangeKm, required double reserveKm}) {
  if (!fullRangeKm.isFinite || fullRangeKm <= 0) return 0;
  if (g == GaugeLevel.reserve) return reserveKm.isFinite && reserveKm > 0 ? math.min(reserveKm, fullRangeKm) : math.min(30.0, fullRangeKm * 0.1);
  return fullRangeKm * g.fraction;
}

/// Confidence of a fuel estimate from what is known about it.
FuelConfidence fuelConfidence({required int confirmedAtMs, required bool hasBaseline, required int gapRides,
    required bool gpsUncertain, required int nowMs}) {
  if (confirmedAtMs <= 0 || !hasBaseline) return FuelConfidence.unknown;
  final ageDays = (nowMs - confirmedAtMs) / 86400000;
  if (gapRides > 0 || gpsUncertain || ageDays > 7) return FuelConfidence.estimated;
  return FuelConfidence.confirmed;
}

/// Ask the gauge at ride start (A1): never confirmed; or rides were missed and the last confirmation is over
/// 12 h old; or it is more than 7 days old. [askedAtMs]: the last time the sheet was shown (skipped too),
/// so a skip is not asked again for 6 h.
bool needsGaugeAsk({required int confirmedAtMs, required bool hasBaseline, required int gapRides, required int nowMs, int askedAtMs = 0}) {
  if (askedAtMs > 0 && nowMs - askedAtMs < 6 * 3600000) return false;
  if (confirmedAtMs <= 0 || !hasBaseline) return true;
  final ageH = (nowMs - confirmedAtMs) / 3600000;
  if (gapRides > 0 && ageH > 12) return true;
  return ageH > 7 * 24;
}

/// A range band ("about 60-80 km", A6).
class FuelBand {
  const FuelBand(this.lowKm, this.highKm);
  final double lowKm, highKm;
  double get midKm => (lowKm + highKm) / 2;

  /// Plain text: a single figure when the band is narrow.
  String get text {
    final lo = lowKm.round(), hi = highKm.round();
    if (hi <= 0) return 'empty';
    if (hi - lo <= math.max(4, hi * 0.08)) return 'about ${((lo + hi) / 2).round()} km';
    return 'about $lo-$hi km';
  }
}

/// The band around [usableKm] (range before the reserve). Width grows with the km since the confirmation
/// (mileage error ~8 %), with rides the app may have missed (15 km each, up to 4), a GPS gap and the age.
FuelBand? fuelBand({required double? usableKm, required FuelConfidence confidence, required double kmSinceConfirm,
    int gapRides = 0, bool gpsUncertain = false, double fullRangeKm = 0}) {
  if (usableKm == null || !usableKm.isFinite || confidence == FuelConfidence.unknown) return null;
  final u = math.max(0.0, usableKm);
  var err = 3 + 0.08 * math.max(0.0, kmSinceConfirm);
  err += 15.0 * math.min(4, math.max(0, gapRides));
  if (gpsUncertain) err += 10;
  if (fullRangeKm.isFinite && fullRangeKm > 0) err = math.min(err, fullRangeKm * 0.5);
  // Missed rides only ever use fuel: the band reaches further down than up.
  final up = gapRides > 0 ? err * 0.3 : err;
  return FuelBand(math.max(0.0, u - err), u + up);
}

/// Need-based low line (A9): low only when the range is under 50 km, or under 1.5 x the distance to the next
/// reliable pump ahead (known only when pumps are loaded that far).
bool fuelLowByNeed({required double usableKm, double? nextReliablePumpKm, double lowKm = 50}) {
  if (!usableKm.isFinite) return false;
  if (usableKm <= lowKm) return true;
  final next = nextReliablePumpKm;
  return next != null && next.isFinite && next > 0 && usableKm < 1.5 * next;
}

/// A pump around the rider (no route): bearing-based "ahead" (A13).
class PumpNear {
  const PumpNear({required this.id, required this.name, required this.lat, required this.lng, this.open24h = false, this.openNow});
  final String id, name;
  final double lat, lng;
  final bool open24h;
  final bool? openNow;
}

class PumpAhead {
  const PumpAhead(this.pump, this.distanceKm, this.offAngleDeg);
  final PumpNear pump;
  final double distanceKm, offAngleDeg;
}

double _hav(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180, dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.min(1.0, math.sqrt(a.toDouble())));
}

double _bearing(double lat1, double lng1, double lat2, double lng2) {
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180, dl = (lng2 - lng1) * math.pi / 180;
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// Pumps in the direction of travel (within ±[coneDeg] of [headingDeg]) and within [maxKm], nearest first
/// (straight-line distance x 1.3 as a road estimate). With no heading (standing), all within range.
List<PumpAhead> pumpsByHeading({required double lat, required double lng, double? headingDeg, required Iterable<PumpNear> pumps,
    required double maxKm, double coneDeg = 40, double roadFactor = 1.3}) {
  final out = <PumpAhead>[];
  for (final p in pumps) {
    if (!p.lat.isFinite || !p.lng.isFinite || p.openNow == false) continue;
    final d = _hav(lat, lng, p.lat, p.lng) * roadFactor;
    if (d > maxKm) continue;
    double off = 0;
    if (headingDeg != null && headingDeg.isFinite && d > 0.15) {
      final diff = (_bearing(lat, lng, p.lat, p.lng) - headingDeg).abs() % 360;
      off = diff > 180 ? 360 - diff : diff;
      if (off > coneDeg) continue;
    }
    out.add(PumpAhead(p, d, off));
  }
  out.sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
  return out;
}

/// Night rule (A12): between 21:00 and 06:00 local, prefer pumps open 24 h. Returns a short note when the
/// pick is not known to be open, or null.
String? nightPumpNote({required int localHour, required bool pickOpen24h, bool? pickOpenNow}) {
  final night = localHour >= 21 || localHour < 6;
  if (!night || pickOpen24h || pickOpenNow == true) return null;
  return 'It is late: this pump may be closed. A 24-hour pump is safer.';
}

/// At night, put pumps open 24 h (or known open now) first when they cost at most [extraKm] more.
List<PumpAhead> preferOpenAtNight(List<PumpAhead> list, {required int localHour, double extraKm = 8}) {
  final night = localHour >= 21 || localHour < 6;
  if (!night || list.isEmpty) return list;
  final nearest = list.first.distanceKm;
  final open = list.where((p) => (p.pump.open24h || p.pump.openNow == true) && p.distanceKm <= nearest + extraKm).toList();
  if (open.isEmpty) return list;
  return [...open, ...list.where((p) => !open.contains(p))];
}

/// Alert levels once each per fill, voice only from urgent, nothing during an SOS / alarm (A17).
enum FuelAlertLevel { none, low, urgent, critical }

class FuelAlertLedger {
  FuelAlertLevel _shown = FuelAlertLevel.none;
  FuelAlertLevel get shown => _shown;

  /// What to do for [level] now: show (and speak?) or nothing. A level is shown once; a higher level shows
  /// again; going back down (a fill) re-arms.
  ({bool show, bool speak}) decide(FuelAlertLevel level, {required bool emergencyOpen}) {
    if (level == FuelAlertLevel.none) {
      _shown = FuelAlertLevel.none;
      return (show: false, speak: false);
    }
    if (emergencyOpen || level.index <= _shown.index) return (show: false, speak: false);
    _shown = level;
    return (show: true, speak: level.index >= FuelAlertLevel.urgent.index);
  }

  void reset() => _shown = FuelAlertLevel.none;
}

/// A20: a pump the rider was sent to (or that was the one in range) is passed while the range keeps falling.
/// Escalates once with "Turn back: NAME is N km behind" when the rider is more than 0.5 km past it, it is
/// within reach of the reserve, and no other pump ahead is reachable.
class PassedPumpWatch {
  String? _watchId;
  double _watchLat = 0, _watchLng = 0;
  String _watchName = '';
  double _closestKm = double.infinity;
  bool _fired = false;

  void watch({required String id, required String name, required double lat, required double lng}) {
    if (_watchId == id) return;
    _watchId = id;
    _watchName = name;
    _watchLat = lat;
    _watchLng = lng;
    _closestKm = double.infinity;
    _fired = false;
  }

  void clear() {
    _watchId = null;
    _fired = false;
    _closestKm = double.infinity;
  }

  String? get watchedId => _watchId;

  /// Returns the escalation text once, or null.
  String? onFix({required double lat, required double lng, required double usableKm, required double marginKm, required bool otherReachableAhead}) {
    final id = _watchId;
    if (id == null || _fired || !lat.isFinite || !lng.isFinite) return null;
    final d = _hav(lat, lng, _watchLat, _watchLng) * 1.2;
    if (d < _closestKm) {
      _closestKm = d;
      return null;
    }
    final passed = _closestKm < 1.0 ? d - _closestKm > 0.5 : d - _closestKm > 1.0;
    if (!passed || otherReachableAhead) return null;
    if (d > usableKm + marginKm) return null; // can't make it back either: the range-risk warning covers it
    _fired = true;
    final km = d < 10 ? d.toStringAsFixed(1).replaceAll('.0', '') : d.round().toString();
    final name = _watchName.trim().isEmpty ? 'The last pump' : _watchName.trim();
    return 'Turn back: $name is $km km behind and there is no pump in range ahead.';
  }
}

/// A4: a group fuel stop counts as a fill for a rider who stopped within [radiusM] of it for [minStopMin]+ min.
bool groupStopCountsAsFill({required double stopLat, required double stopLng, required double riderLat, required double riderLng,
    required int stoppedMs, double radiusM = 120, int minStopMin = 2}) {
  if (!stopLat.isFinite || !riderLat.isFinite) return false;
  return _hav(stopLat, stopLng, riderLat, riderLng) * 1000 <= radiusM && stoppedMs >= minStopMin * 60000;
}

/// A3: "Filled up?" answer, parsed from the rider's amount (₹ or litres). Returns litres or null.
/// ₹ needs a price per litre (default 105 for petrol); amounts outside sane bounds are refused.
double? litresFromAmount({double? litres, double? rupees, double pricePerLitre = 105, double tankL = 0}) {
  double? l;
  if (litres != null && litres.isFinite && litres > 0) l = litres;
  if (l == null && rupees != null && rupees.isFinite && rupees > 0 && pricePerLitre > 0) l = rupees / pricePerLitre;
  if (l == null || l > 100) return null;
  if (tankL > 0 && l > tankL * 1.1) return null;
  return (l * 10).round() / 10;
}

/// The cockpit fuel chip (A6/A10): "Fuel about 60-80 km · pump 12 km" / "Set fuel level" / "On reserve".
String fuelChipText({required FuelBand? band, required FuelConfidence confidence, double? nextPumpKm, bool onReserve = false, bool ev = false}) {
  final noun = ev ? 'Battery' : 'Fuel';
  if (confidence == FuelConfidence.unknown || band == null) return ev ? 'Set battery level' : 'Set fuel level';
  final head = onReserve || band.highKm <= 0 ? '$noun: on reserve' : '$noun ${band.text}';
  if (nextPumpKm == null || !nextPumpKm.isFinite) return head;
  final km = nextPumpKm < 10 ? nextPumpKm.toStringAsFixed(1).replaceAll('.0', '') : nextPumpKm.round().toString();
  return '$head · ${ev ? 'charger' : 'pump'} $km km';
}
