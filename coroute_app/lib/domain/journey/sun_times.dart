import 'dart:math' as math;

/// v3.65 ride journey: sunrise and sunset for a place and day (pure, no plugins, no network).
///
/// The NOAA / US Naval Observatory "Almanac for Computers" method with the standard zenith 90.833°
/// (refraction + sun's radius). Accurate to about a minute between the polar circles, which is
/// plenty for telling a ride's story ("rode into sunrise", night / first light / day chapters).
/// Returns null for [sunrise] / [sunset] when the sun does not rise or set that day (polar).
class SunTimes {
  /// UTC instants; null on a polar day / night.
  final DateTime? sunrise;
  final DateTime? sunset;

  const SunTimes(this.sunrise, this.sunset);

  static const double _zenith = 90.833;

  /// Sun times for the calendar day of [day] at [lat], [lng]. The day is taken from [day] as given
  /// (use the ride's local date), the result is in UTC.
  static SunTimes forDay(DateTime day, double lat, double lng) {
    final n = _dayOfYear(day);
    final rise = _event(n, lat, lng, rising: true);
    final set = _event(n, lat, lng, rising: false);
    DateTime? at(double? utHours) {
      if (utHours == null) return null;
      final base = DateTime.utc(day.year, day.month, day.day);
      var dt = base.add(Duration(milliseconds: (utHours * 3600000).round()));
      // The UT hour can fall on the previous / next UTC day for the local date (e.g. India sunrise is
      // the previous UTC evening only far east; keep it within ±12 h of local noon).
      final localNoonUtc = base.add(Duration(milliseconds: ((12 - lng / 15) * 3600000).round()));
      if (dt.difference(localNoonUtc).inHours > 12) dt = dt.subtract(const Duration(days: 1));
      if (localNoonUtc.difference(dt).inHours > 12) dt = dt.add(const Duration(days: 1));
      return dt;
    }

    return SunTimes(at(rise), at(set));
  }

  static int _dayOfYear(DateTime d) {
    final start = DateTime.utc(d.year, 1, 1);
    return DateTime.utc(d.year, d.month, d.day).difference(start).inDays + 1;
  }

  static double _rad(double deg) => deg * math.pi / 180;
  static double _deg(double rad) => rad * 180 / math.pi;
  static double _norm(double v, double m) => ((v % m) + m) % m;

  /// UT hours of sunrise / sunset, or null if it does not happen that day.
  static double? _event(int n, double lat, double lng, {required bool rising}) {
    final lngHour = lng / 15;
    final t = n + ((rising ? 6 : 18) - lngHour) / 24;
    final m = 0.9856 * t - 3.289;
    var l = m + 1.916 * math.sin(_rad(m)) + 0.020 * math.sin(_rad(2 * m)) + 282.634;
    l = _norm(l, 360);
    var ra = _deg(math.atan(0.91764 * math.tan(_rad(l))));
    ra = _norm(ra, 360);
    final lQuadrant = (l / 90).floor() * 90;
    final raQuadrant = (ra / 90).floor() * 90;
    ra = (ra + (lQuadrant - raQuadrant)) / 15;
    final sinDec = 0.39782 * math.sin(_rad(l));
    final cosDec = math.cos(math.asin(sinDec));
    final cosH = (math.cos(_rad(_zenith)) - sinDec * math.sin(_rad(lat))) / (cosDec * math.cos(_rad(lat)));
    if (cosH > 1 || cosH < -1) return null;
    var h = rising ? 360 - _deg(math.acos(cosH)) : _deg(math.acos(cosH));
    h /= 15;
    final localT = h + ra - 0.06571 * t - 6.622;
    return _norm(localT - lngHour, 24);
  }
}
