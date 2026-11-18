import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/weather/route_weather.dart';

RouteWeatherSample s(double km, {String icon = 'clear', bool data = true, double t = 24}) =>
    RouteWeatherSample(lat: 17, lng: 78, km: km, hasData: data, icon: icon, tempC: t);

void main() {
  test('reads the gateway answer, fills a missing icon from the fields', () {
    final r = RouteWeatherReport.fromJson({
      'available': true,
      'departAt': 100,
      'samples': [
        {'lat': 17.0, 'lng': 78.4, 'km': 0, 'kind': 'start', 'at': 100, 'hasData': true, 'icon': 'partly', 'tempC': 22.4},
        {'lat': 17.5, 'lng': 78.4, 'km': 55, 'name': 'Warangal', 'kind': 'stop', 'at': 3700, 'hasData': true, 'precipProb': 80, 'precipMm': 1.2, 'code': 63, 'tempC': 20},
        {'lat': 18.0, 'lng': 78.4, 'km': 110, 'kind': 'destination', 'hasData': false},
        {'bad': true},
      ],
      'summary': {'minTemp': 20, 'maxTemp': 22},
      'advice': [
        {'id': 'RAIN', 'level': 'warn', 'text': 'Rain likely near Warangal around 3 PM. Pack a rain suit.'},
        {'id': 'X', 'level': 'weird', 'text': 'Info line'},
        {'id': 'EMPTY', 'level': 'info', 'text': ''},
      ],
      'departure': {'shiftMin': 60, 'text': 'Leave 1 hour later'},
      'attribution': 'MET Norway',
    });
    expect(r.available, isTrue);
    expect(r.hasData, isTrue);
    expect(r.samples.length, 3);
    expect(r.samples[1].icon, 'rain');
    expect(r.samples[1].name, 'Warangal');
    expect(r.samples[2].icon, 'unknown');
    expect(r.advice.length, 2);
    expect(r.advice[1].level, 'info');
    expect(r.advice.first.serious, isTrue);
    expect(r.rangeLabel, '20–22°C');
    expect(r.departShiftMin, 60);
    expect(r.samples.first.tempLabel, '22°');
    expect(RouteWeatherReport.fromJson(null).available, isFalse);
  });

  test('icons follow the gateway rules', () {
    RouteWeatherSample f({int? code, int? prob, double? mm, int? cloud, int? gust, double? vis}) =>
        RouteWeatherSample(lat: 0, lng: 0, hasData: true, code: code, precipProb: prob, precipMm: mm, cloudPct: cloud, gustKmh: gust, visKm: vis);
    expect(RouteWeatherIcons.of(f(code: 95)), 'storm');
    expect(RouteWeatherIcons.of(f(code: 73)), 'snow');
    expect(RouteWeatherIcons.of(f(mm: 5)), 'heavy_rain');
    expect(RouteWeatherIcons.of(f(code: 53)), 'drizzle');
    expect(RouteWeatherIcons.of(f(prob: 70, mm: 1)), 'rain');
    expect(RouteWeatherIcons.of(f(code: 45)), 'fog');
    expect(RouteWeatherIcons.of(f(vis: 0.4)), 'fog');
    expect(RouteWeatherIcons.of(f(gust: 55)), 'wind');
    expect(RouteWeatherIcons.of(f(cloud: 80)), 'cloudy');
    expect(RouteWeatherIcons.of(f(cloud: 40)), 'partly');
    expect(RouteWeatherIcons.of(f(cloud: 5, prob: 0)), 'clear');
    expect(RouteWeatherIcons.of(const RouteWeatherSample(lat: 0, lng: 0)), 'unknown');
  });

  test('badges: ahead only, spaced, notable first, in route order', () {
    final list = [s(0), s(10), s(30, icon: 'rain'), s(35), s(60), s(90, icon: 'fog'), s(120), s(150, data: false)];
    final b = RouteWeatherBadges.select(list, fromKm: 20, max: 3, minSpacingKm: 15);
    expect(b.map((x) => x.km).toList(), [30, 60, 90]);
    expect(RouteWeatherBadges.select(list, fromKm: 200), isEmpty);
    expect(RouteWeatherBadges.select(list, max: 0), isEmpty);
    final all = RouteWeatherBadges.select(list, max: 10, minSpacingKm: 15);
    expect(all.any((x) => x.km == 150), isFalse, reason: 'no badge without data');
    expect(all.first.km, 0);
  });

  test('live banner: material changes only, never during SOS, once per 30 min; speech for warn/danger with voice on', () {
    final u = WeatherUpdate.fromMessage({
      'type': 'WEATHER_UPDATE',
      'weather': {'available': true, 'samples': []},
      'material': true,
      'reasons': ['RAIN_AHEAD'],
      'level': 'warn',
      'banner': 'Rain likely near Warangal around 3 PM.',
    })!;
    final quiet = WeatherUpdate.fromMessage({'type': 'WEATHER_UPDATE', 'weather': {'available': true}, 'material': false})!;
    final g = WeatherBannerGate();
    expect(g.shouldShow(quiet, sosOpen: false, nowMs: 0), isFalse);
    expect(g.shouldShow(u, sosOpen: true, nowMs: 0), isFalse);
    expect(g.shouldShow(u, sosOpen: false, nowMs: 1000), isTrue);
    expect(g.shouldShow(u, sosOpen: false, nowMs: 10 * 60000), isFalse, reason: 'same change again within 30 min');
    expect(g.shouldShow(u, sosOpen: false, nowMs: 40 * 60000), isTrue);
    expect(WeatherBannerGate.shouldSpeak(u, voiceOn: true, sosOpen: false), isTrue);
    expect(WeatherBannerGate.shouldSpeak(u, voiceOn: false, sosOpen: false), isFalse);
    expect(WeatherBannerGate.shouldSpeak(u, voiceOn: true, sosOpen: true), isFalse);
    final info = WeatherUpdate(report: RouteWeatherReport.empty, material: true, reasons: const ['RAIN_CLEARED'], level: 'info', banner: 'Rain ahead has cleared.');
    expect(WeatherBannerGate.shouldSpeak(info, voiceOn: true, sosOpen: false), isFalse);
    expect(u.changeKey, 'RAIN_AHEAD');
    expect(WeatherUpdate.fromMessage({'type': 'OTHER'}), isNull);
  });
}
