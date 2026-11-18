// v3.64 route weather (#53): the weather along the route at the hour the rider gets there, gear advice and the
// live WEATHER_UPDATE messages (gateway: src/route_weather.js). Pure Dart: no Flutter, no I/O.
//
//  * [RouteWeatherReport.fromJson] reads the gateway answer (planning POST /api/geo/weather/route, live
//    WEATHER_UPDATE / GET /api/convoys/:id/weather).
//  * [RouteWeatherIcons.of] picks the badge icon (same names and rules as the gateway's iconOf), used when an
//    older gateway sent no icon.
//  * [RouteWeatherBadges.select] picks the few samples shown as map badges (notable weather first, spaced out,
//    only ahead of the rider).
//  * [WeatherBannerGate] decides whether a live change is shown / spoken: never during an SOS, the same change
//    at most once per 30 minutes, speech only for warn / danger and only while voice is on.

/// One point along the route with the forecast for the hour the rider gets there.
class RouteWeatherSample {
  final double lat;
  final double lng;

  /// Km along the whole route.
  final double km;
  final String name;

  /// start | stop | road | destination
  final String kind;

  /// Expected time there, epoch seconds.
  final int atS;
  final bool hasData;
  final String icon;
  final double? tempC;
  final double? feelsC;

  /// What the rider feels at riding speed (moving-air chill).
  final double? rideFeelsC;
  final int? cloudPct;
  final int? precipProb;
  final double? precipMm;
  final int? windKmh;
  final int? gustKmh;
  final double? visKm;
  final int? code;

  const RouteWeatherSample({
    required this.lat,
    required this.lng,
    this.km = 0,
    this.name = '',
    this.kind = 'road',
    this.atS = 0,
    this.hasData = false,
    this.icon = 'unknown',
    this.tempC,
    this.feelsC,
    this.rideFeelsC,
    this.cloudPct,
    this.precipProb,
    this.precipMm,
    this.windKmh,
    this.gustKmh,
    this.visKm,
    this.code,
  });

  static double? _d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
  static int? _i(Object? v) => v is num && v.isFinite ? v.round() : null;

  static RouteWeatherSample? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = _d(j['lat']), lng = _d(j['lng']);
    if (lat == null || lng == null) return null;
    final s = RouteWeatherSample(
      lat: lat,
      lng: lng,
      km: _d(j['km']) ?? 0,
      name: (j['name'] ?? '').toString(),
      kind: (j['kind'] ?? 'road').toString(),
      atS: _i(j['at']) ?? 0,
      hasData: j['hasData'] == true,
      icon: (j['icon'] ?? '').toString().isEmpty ? 'unknown' : j['icon'].toString(),
      tempC: _d(j['tempC']),
      feelsC: _d(j['feelsC']),
      rideFeelsC: _d(j['rideFeelsC']),
      cloudPct: _i(j['cloudPct']),
      precipProb: _i(j['precipProb']),
      precipMm: _d(j['precipMm']),
      windKmh: _i(j['windKmh']),
      gustKmh: _i(j['gustKmh']),
      visKm: _d(j['visKm']),
      code: _i(j['code']),
    );
    if (!s.hasData || (s.icon.isNotEmpty && s.icon != 'unknown')) return s;
    return s.withIcon(RouteWeatherIcons.of(s));
  }

  RouteWeatherSample withIcon(String i) => RouteWeatherSample(
        lat: lat, lng: lng, km: km, name: name, kind: kind, atS: atS, hasData: hasData, icon: i, tempC: tempC, feelsC: feelsC,
        rideFeelsC: rideFeelsC, cloudPct: cloudPct, precipProb: precipProb, precipMm: precipMm, windKmh: windKmh, gustKmh: gustKmh,
        visKm: visKm, code: code);

  /// Rain, storm, snow, fog or strong wind: worth a badge before plain sunshine.
  bool get notable => const {'storm', 'heavy_rain', 'rain', 'drizzle', 'snow', 'fog', 'wind'}.contains(icon);

  /// "24°" (no decimals), '' when unknown.
  String get tempLabel => tempC == null ? '' : '${tempC!.round()}°';
}

/// One line of advice: id (RAIN, COLD, HEAT, WIND, FOG, DEPART...), level danger | warn | info, plain text.
class RouteWeatherAdvice {
  final String id;
  final String level;
  final String text;
  const RouteWeatherAdvice({required this.id, required this.level, required this.text});

  static RouteWeatherAdvice? fromJson(Object? j) {
    if (j is! Map) return null;
    final text = (j['text'] ?? '').toString().trim();
    if (text.isEmpty) return null;
    final level = (j['level'] ?? 'info').toString();
    return RouteWeatherAdvice(id: (j['id'] ?? '').toString(), level: const {'danger', 'warn', 'info'}.contains(level) ? level : 'info', text: text);
  }

  bool get serious => level == 'danger' || level == 'warn';
}

class RouteWeatherReport {
  final bool available;
  final int departAtS;
  final int generatedAtMs;
  final List<RouteWeatherSample> samples;
  final List<RouteWeatherAdvice> advice;
  final double? minTemp;
  final double? maxTemp;
  final String attribution;

  /// Departure hint while planning ({shiftMin, text}); null when none.
  final int? departShiftMin;

  const RouteWeatherReport({
    required this.available,
    this.departAtS = 0,
    this.generatedAtMs = 0,
    this.samples = const [],
    this.advice = const [],
    this.minTemp,
    this.maxTemp,
    this.attribution = '',
    this.departShiftMin,
  });

  static const empty = RouteWeatherReport(available: false);

  static RouteWeatherReport fromJson(Object? j) {
    if (j is! Map) return empty;
    final sum = j['summary'];
    final dep = j['departure'];
    return RouteWeatherReport(
      available: j['available'] == true,
      departAtS: (j['departAt'] as num?)?.round() ?? 0,
      generatedAtMs: (j['generatedAt'] as num?)?.round() ?? 0,
      samples: [
        if (j['samples'] is List)
          for (final s in j['samples'] as List) ?RouteWeatherSample.fromJson(s),
      ],
      advice: [
        if (j['advice'] is List)
          for (final a in j['advice'] as List) ?RouteWeatherAdvice.fromJson(a),
      ],
      minTemp: sum is Map ? (sum['minTemp'] as num?)?.toDouble() : null,
      maxTemp: sum is Map ? (sum['maxTemp'] as num?)?.toDouble() : null,
      attribution: (j['attribution'] ?? '').toString(),
      departShiftMin: dep is Map ? (dep['shiftMin'] as num?)?.round() : null,
    );
  }

  bool get hasData => available && samples.any((s) => s.hasData);

  /// "18–29°C" or '' when unknown.
  String get rangeLabel {
    if (minTemp == null || maxTemp == null) return '';
    if (minTemp!.round() == maxTemp!.round()) return '${minTemp!.round()}°C';
    return '${minTemp!.round()}–${maxTemp!.round()}°C';
  }
}

/// A live WEATHER_UPDATE message.
class WeatherUpdate {
  final RouteWeatherReport report;
  final bool material;
  final List<String> reasons;

  /// danger | warn | info | '' (no change)
  final String level;
  final String banner;

  const WeatherUpdate({required this.report, this.material = false, this.reasons = const [], this.level = '', this.banner = ''});

  static WeatherUpdate? fromMessage(Map<String, dynamic> m) {
    if (m['type'] != 'WEATHER_UPDATE' && m['weather'] == null) return null;
    final rep = RouteWeatherReport.fromJson(m['weather']);
    return WeatherUpdate(
      report: rep,
      material: m['material'] == true,
      reasons: [if (m['reasons'] is List) for (final r in m['reasons'] as List) r.toString()],
      level: (m['level'] ?? '').toString(),
      banner: (m['banner'] ?? '').toString().trim(),
    );
  }

  /// Key of the change for de-duplication ("RAIN_AHEAD+COLDER").
  String get changeKey => ([...reasons]..sort()).join('+');
}

class RouteWeatherIcons {
  RouteWeatherIcons._();

  static bool _wetCode(int c) => (c >= 51 && c <= 67) || (c >= 80 && c <= 82) || c >= 95;

  /// Same rules as the gateway's iconOf (src/route_weather.js).
  static String of(RouteWeatherSample s) {
    if (!s.hasData) return 'unknown';
    final c = s.code;
    if (c != null && c >= 95) return 'storm';
    if (c != null && ((c >= 71 && c <= 77) || c == 85 || c == 86)) return 'snow';
    final wet = (s.precipProb ?? 0) >= 50 || (s.precipMm ?? 0) >= 0.5 || (c != null && _wetCode(c));
    if (wet) {
      final heavy = (s.precipMm ?? 0) >= 4 || c == 65 || c == 82 || c == 67;
      if (heavy) return 'heavy_rain';
      return c != null && c >= 51 && c <= 57 ? 'drizzle' : 'rain';
    }
    if (c == 45 || c == 48 || (s.visKm != null && s.visKm! < 1)) return 'fog';
    if ((s.gustKmh ?? 0) >= 50) return 'wind';
    if ((s.cloudPct ?? 0) >= 70 || c == 3) return 'cloudy';
    if ((s.cloudPct ?? 0) >= 30 || c == 2) return 'partly';
    return 'clear';
  }
}

class RouteWeatherBadges {
  RouteWeatherBadges._();

  /// The samples shown on the map: only with data and ahead of [fromKm] (minus 2 km), at least [minSpacingKm] apart,
  /// notable weather (rain, storm, fog, wind) picked before plain weather, at most [max], in route order.
  static List<RouteWeatherSample> select(List<RouteWeatherSample> samples, {double fromKm = 0, int max = 6, double minSpacingKm = 15}) {
    final ahead = samples.where((s) => s.hasData && s.km >= fromKm - 2).toList();
    if (ahead.isEmpty || max <= 0) return const [];
    final order = [...ahead]..sort((a, b) {
        if (a.notable != b.notable) return a.notable ? -1 : 1;
        return a.km.compareTo(b.km);
      });
    final picked = <RouteWeatherSample>[];
    for (final s in order) {
      if (picked.length >= max) break;
      if (picked.any((p) => (p.km - s.km).abs() < minSpacingKm)) continue;
      picked.add(s);
    }
    picked.sort((a, b) => a.km.compareTo(b.km));
    return picked;
  }
}

/// Whether a live change is shown and spoken.
class WeatherBannerGate {
  WeatherBannerGate({this.repeatAfter = const Duration(minutes: 30)});

  final Duration repeatAfter;
  final Map<String, int> _shownAt = {};

  /// Show the banner: a material change with text, no SOS open, not the same change within [repeatAfter].
  bool shouldShow(WeatherUpdate u, {required bool sosOpen, required int nowMs}) {
    if (!u.material || u.banner.isEmpty || sosOpen) return false;
    final key = u.changeKey;
    final last = _shownAt[key];
    if (last != null && nowMs - last < repeatAfter.inMilliseconds) return false;
    _shownAt[key] = nowMs;
    return true;
  }

  /// Speak it (normal priority: music ducks, never pauses): warn / danger only, voice on, no SOS.
  static bool shouldSpeak(WeatherUpdate u, {required bool voiceOn, required bool sosOpen}) =>
      voiceOn && !sosOpen && u.material && u.banner.isNotEmpty && (u.level == 'warn' || u.level == 'danger');
}
