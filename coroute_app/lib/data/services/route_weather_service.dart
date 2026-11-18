import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/weather/route_weather.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';
import 'settings_service.dart';

/// v3.64 route weather (#53) through the gateway (src/route_weather.js; MET Norway behind the proxy, phones never
/// call a weather provider):
///  * planning: [plan] -> POST /api/geo/weather/route (samples every ~30 km + stops at the hour you get there, gear
///    advice, departure hint). Cached per route + departure hour; one request at a time; nothing in data saver.
///  * riding: [attachRide] listens for WEATHER_UPDATE on the ride socket (sent by the gateway only when the badges
///    or something material changed) and loads the latest one once (GET /api/convoys/:id/weather). A material change
///    sets [banner] and is spoken at normal priority (music ducks), never while an SOS is open.
class RouteWeatherService extends ChangeNotifier {
  RouteWeatherService(this._api, this._settings, {int Function()? clock}) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ApiClient _api;
  final SettingsService _settings;
  final int Function() _clock;

  // ---- planning
  RouteWeatherReport? _plan;
  String? _planKey;
  int _planAt = 0;
  bool _planning = false;
  String? _inFlightKey;

  /// The latest planning answer (null before the first one).
  RouteWeatherReport? get planReport => _plan;
  bool get planning => _planning;

  static const Duration _cacheFor = Duration(minutes: 20);

  /// Weather along a planned route. [polyline]: the route's encoded line; [departAt]: when the ride starts.
  Future<RouteWeatherReport?> plan({
    required String polyline,
    required int durationS,
    required DateTime departAt,
    List<(String, double, double)> stops = const [],
    String destinationName = '',
    bool force = false,
  }) async {
    if (_settings.lowData || polyline.isEmpty) return null;
    if (!FeatureFlagsService.on('weather')) return null;
    final departS = departAt.millisecondsSinceEpoch ~/ 1000;
    final key = '${polyline.hashCode}:${departS ~/ 1800}:${stops.length}';
    if (!force && _plan != null && _planKey == key && _clock() - _planAt < _cacheFor.inMilliseconds) return _plan;
    if (_inFlightKey != null) return null; // one request at a time
    _inFlightKey = key;
    _planning = true;
    notifyListeners();
    RouteWeatherReport? out;
    try {
      final res = await _api.post('/geo/weather/route', {
        'polyline': polyline,
        'durationS': durationS,
        'departAt': departS,
        'tzOffsetMin': departAt.timeZoneOffset.inMinutes,
        'destinationName': destinationName,
        'stops': [
          for (final s in stops.take(25))
            {'name': s.$1, 'lat': double.parse(s.$2.toStringAsFixed(4)), 'lng': double.parse(s.$3.toStringAsFixed(4))},
        ],
      }, const Duration(seconds: 20));
      out = RouteWeatherReport.fromJson(res);
    } on ApiException catch (e) {
      debugPrint('route weather note: ${e.statusCode} ${e.code ?? ''}');
    } catch (e) {
      debugPrint('route weather note: ${e.runtimeType}');
    } finally {
      _planning = false;
      _inFlightKey = null;
    }
    if (out != null) {
      _plan = out;
      _planKey = key;
      _planAt = _clock();
    }
    notifyListeners();
    return out;
  }

  // ---- riding
  String? _groupId;
  RouteWeatherReport? _live;
  WeatherUpdate? _lastUpdate;
  StreamSubscription<Map<String, dynamic>>? _sub;
  final WeatherBannerGate _gate = WeatherBannerGate();
  bool Function() _sosOpen = _never;
  void Function(String text, String key)? _speak;
  String? _banner;
  String _bannerLevel = '';
  int _bannerAt = 0;

  static bool _never() => false;

  /// The ride's latest route weather (badges on the cockpit map and advice in the ride card).
  RouteWeatherReport? get liveReport => _live;

  /// A live material change worth showing ("Rain likely near Warangal around 3 PM..."), for 90 minutes.
  String? get banner => _banner != null && _clock() - _bannerAt < const Duration(minutes: 90).inMilliseconds && !_sosOpen() ? _banner : null;
  String get bannerLevel => _bannerLevel;

  /// Starts listening for the ride's weather. [events]: the ride socket's events; [speak]: normal-priority speech
  /// (music ducks); [sosOpen]: true while any SOS / crash alert is open (nothing is shown or spoken then).
  void attachRide(String groupId, {Stream<Map<String, dynamic>>? events, void Function(String text, String key)? speak, bool Function()? sosOpen}) {
    if (_groupId != groupId) {
      _live = null;
      _banner = null;
      _lastUpdate = null;
    }
    _groupId = groupId;
    _speak = speak;
    _sosOpen = sosOpen ?? _never;
    _sub?.cancel();
    _sub = events?.listen((m) {
      if (m['type'] == 'WEATHER_UPDATE') onMessage(m);
    });
    _loadLatest(groupId).ignore();
  }

  void detachRide(String groupId) {
    if (_groupId != groupId) return;
    _sub?.cancel();
    _sub = null;
    _groupId = null;
    _speak = null;
    _sosOpen = _never;
  }

  Future<void> _loadLatest(String groupId) async {
    if (_settings.lowData || !FeatureFlagsService.on('weather')) return;
    try {
      final res = await _api.get('/convoys/${Uri.encodeComponent(groupId)}/weather');
      if (_groupId != groupId || res is! Map || res['weather'] == null) return;
      if (_live != null) return; // a socket update arrived first
      _live = RouteWeatherReport.fromJson(res['weather']);
      notifyListeners();
    } catch (_) {/* weather is never in the way */}
  }

  /// A WEATHER_UPDATE message (public for tests).
  void onMessage(Map<String, dynamic> m) {
    final u = WeatherUpdate.fromMessage(m);
    if (u == null) return;
    _lastUpdate = u;
    if (u.report.available) _live = u.report;
    final sos = _sosOpen();
    if (_gate.shouldShow(u, sosOpen: sos, nowMs: _clock())) {
      _banner = u.banner;
      _bannerLevel = u.level;
      _bannerAt = _clock();
      if (WeatherBannerGate.shouldSpeak(u, voiceOn: true, sosOpen: sos)) {
        try {
          _speak?.call(u.banner, 'route_weather_${u.changeKey}');
        } catch (_) {/* speech is best effort */}
      }
    } else if (u.reasons.contains('RAIN_CLEARED') && _banner != null) {
      _banner = null;
    }
    notifyListeners();
  }

  WeatherUpdate? get lastUpdate => _lastUpdate;

  void dismissBanner() {
    if (_banner == null) return;
    _banner = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
