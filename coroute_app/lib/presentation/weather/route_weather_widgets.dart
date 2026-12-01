import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/route_weather_service.dart';
import '../../domain/weather/route_weather.dart';

/// v3.64 route weather (#53) widgets: the planner card (strip of points + gear advice), the cockpit map badges and
/// the ride card advice / live change line. Data from [RouteWeatherService] (gateway src/route_weather.js).

IconData routeWeatherIcon(String icon) => switch (icon) {
      'storm' => Icons.thunderstorm_rounded,
      'heavy_rain' => Icons.umbrella_rounded,
      'rain' => Icons.umbrella_rounded,
      'drizzle' => Icons.grain_rounded,
      'snow' => Icons.ac_unit_rounded,
      'fog' => Icons.foggy,
      'wind' => Icons.air_rounded,
      'cloudy' => Icons.cloud_rounded,
      'partly' => Icons.wb_cloudy_outlined,
      'clear' => Icons.wb_sunny_rounded,
      _ => Icons.help_outline_rounded,
    };

String routeWeatherWord(String icon) => switch (icon) {
      'storm' => 'thunderstorm',
      'heavy_rain' => 'heavy rain',
      'rain' => 'rain',
      'drizzle' => 'drizzle',
      'snow' => 'snow',
      'fog' => 'fog',
      'wind' => 'strong wind',
      'cloudy' => 'cloudy',
      'partly' => 'partly cloudy',
      'clear' => 'clear',
      _ => 'no forecast',
    };

Color _iconColor(String icon) => switch (icon) {
      'storm' => StatusColors.critical,
      'heavy_rain' || 'rain' || 'drizzle' || 'snow' || 'fog' || 'wind' => AppTheme.warnText,
      'clear' => AppTheme.warning,
      _ => AppTheme.textMuted,
    };

String _hour(int atS) {
  final t = DateTime.fromMillisecondsSinceEpoch(atS * 1000).toLocal();
  var h = t.minute >= 30 ? t.hour + 1 : t.hour;
  h %= 24;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12 ${h < 12 ? 'AM' : 'PM'}';
}

/// Horizontal strip: one chip per sample (icon, temperature, time, place / km).
class RouteWeatherStrip extends StatelessWidget {
  const RouteWeatherStrip({super.key, required this.report});
  final RouteWeatherReport report;

  @override
  Widget build(BuildContext context) {
    final list = report.samples.where((s) => s.hasData).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 84,
      child: ListView.separated(
        key: const Key('route_weather_strip'),
        scrollDirection: Axis.horizontal,
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final s = list[i];
          final place = s.name.isNotEmpty ? s.name : (s.kind == 'start' ? 'Start' : '${s.km.round()} km');
          return Semantics(
            label: '$place at ${_hour(s.atS)}: ${routeWeatherWord(s.icon)}${s.tempC != null ? ', ${s.tempC!.round()} degrees' : ''}',
            child: Container(
              width: 78,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              decoration: BoxDecoration(color: AppTheme.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.border)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(routeWeatherIcon(s.icon), size: 22, color: _iconColor(s.icon)),
                Text(s.tempLabel, style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
                Text(_hour(s.atS), style: AppText.caption.copyWith(fontSize: 11)),
                Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(fontSize: 11, color: AppTheme.text)),
              ]),
            ),
          );
        },
      ),
    );
  }
}

/// Gear / safety advice lines (most serious first).
class RouteWeatherAdviceList extends StatelessWidget {
  const RouteWeatherAdviceList({super.key, required this.advice, this.max = 5});
  final List<RouteWeatherAdvice> advice;
  final int max;

  @override
  Widget build(BuildContext context) {
    if (advice.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in advice.take(max))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
              a.id == 'DEPART'
                  ? Icons.schedule_rounded
                  : a.level == 'danger'
                      ? Icons.warning_rounded
                      : a.level == 'warn'
                          ? Icons.info_rounded
                          : Icons.checkroom_rounded,
              size: 18,
              color: a.level == 'danger' ? StatusColors.critical : (a.level == 'warn' ? AppTheme.warnText : AppTheme.textMuted),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(a.text, style: AppText.caption.copyWith(color: AppTheme.text))),
          ]),
        ),
    ]);
  }
}

/// Trip planner: weather along the route at the departure time, with gear advice for the rider / group.
/// Asks once per route + departure (cached 20 min); nothing in data saver or when the weather switch is off.
class RouteWeatherPlanCard extends StatefulWidget {
  const RouteWeatherPlanCard({
    super.key,
    required this.polyline,
    required this.durationS,
    required this.departAt,
    this.stops = const [],
    this.destinationName = '',
  });

  final String polyline;
  final int durationS;
  final DateTime departAt;
  final List<(String, double, double)> stops;
  final String destinationName;

  @override
  State<RouteWeatherPlanCard> createState() => _RouteWeatherPlanCardState();
}

class _RouteWeatherPlanCardState extends State<RouteWeatherPlanCard> {
  RouteWeatherReport? _report;
  String _askedKey = '';

  String get _key => '${widget.polyline.hashCode}:${widget.departAt.millisecondsSinceEpoch ~/ 1800000}:${widget.stops.length}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void didUpdateWidget(covariant RouteWeatherPlanCard old) {
    super.didUpdateWidget(old);
    if (_key != _askedKey) WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    if (!mounted || widget.polyline.isEmpty) return;
    final key = _key;
    if (key == _askedKey) return;
    _askedKey = key;
    final svc = context.read<RouteWeatherService?>();
    if (svc == null) return;
    final r = await svc.plan(
      polyline: widget.polyline,
      durationS: widget.durationS,
      departAt: widget.departAt,
      stops: widget.stops,
      destinationName: widget.destinationName,
    );
    if (!mounted || key != _key) return;
    setState(() => _report = r);
  }

  @override
  Widget build(BuildContext context) {
    final busy = context.select<RouteWeatherService?, bool>((s) => s?.planning ?? false);
    final r = _report;
    if (r == null || !r.hasData) {
      if (!busy) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Checking weather on the route...', style: AppText.caption),
      );
    }
    final range = r.rangeLabel;
    return Padding(
      key: const Key('route_weather_plan_card'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Weather on the route', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const Spacer(),
          if (range.isNotEmpty) Text(range, style: AppText.caption.copyWith(color: AppTheme.text)),
        ]),
        const SizedBox(height: 6),
        RouteWeatherStrip(report: r),
        const SizedBox(height: 6),
        Text('What to wear and plan', style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text)),
        RouteWeatherAdviceList(advice: r.advice),
        if (r.attribution.isNotEmpty) Text(r.attribution, style: AppText.caption.copyWith(fontSize: 11)),
      ]),
    );
  }
}

/// Cockpit map: small weather badges (icon + temperature) at a few points ahead. Hidden while an alert is open.
class RouteWeatherBadgeLayer extends StatelessWidget {
  const RouteWeatherBadgeLayer({super.key, this.hidden = false, this.max = 5});
  final bool hidden;
  final int max;

  @override
  Widget build(BuildContext context) {
    final report = context.select<RouteWeatherService?, RouteWeatherReport?>((s) => s?.liveReport);
    final badges = hidden || report == null ? const <RouteWeatherSample>[] : RouteWeatherBadges.select(report.samples, max: max);
    return MarkerLayer(rotate: true, markers: [
      for (final s in badges)
        Marker(
          key: ValueKey('route_weather_${s.km}'),
          point: LatLng(s.lat, s.lng),
          width: 64,
          height: 30,
          child: Semantics(
            label: '${routeWeatherWord(s.icon)}${s.tempC != null ? ', ${s.tempC!.round()} degrees' : ''} at ${_hour(s.atS)}',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.surface.withOpacity(0.92),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: s.notable ? AppTheme.warnText : AppTheme.border, width: s.notable ? 1.5 : 1),
                boxShadow: const [BoxShadow(color: AppScrims.shadow20, blurRadius: 3, offset: Offset(0, 1))],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(routeWeatherIcon(s.icon), size: 16, color: _iconColor(s.icon)),
                if (s.tempLabel.isNotEmpty) ...[
                  const SizedBox(width: 3),
                  Text(s.tempLabel, style: AppText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.text)),
                ],
              ]),
            ),
          ),
        ),
    ]);
  }
}

/// Ride card: the live change line (if any) and the gear advice for the group.
class RouteWeatherRideCard extends StatelessWidget {
  const RouteWeatherRideCard({super.key, this.max = 3});
  final int max;

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<RouteWeatherService?>();
    final r = svc?.liveReport;
    final banner = svc?.banner;
    if ((r == null || !r.hasData) && banner == null) return const SizedBox.shrink();
    final advice = r?.advice.where((a) => a.text != banner).toList() ?? const <RouteWeatherAdvice>[];
    return Padding(
      key: const Key('route_weather_ride_card'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Weather ahead', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const Spacer(),
          if (r != null && r.rangeLabel.isNotEmpty) Text(r.rangeLabel, style: AppText.caption.copyWith(color: AppTheme.text)),
        ]),
        if (banner != null)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppTheme.warnBorder)),
            child: Row(children: [
              Icon(Icons.campaign_rounded, size: 18, color: AppTheme.warnText),
              const SizedBox(width: 8),
              Expanded(child: Text(banner, style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600))),
              IconButton(
                tooltip: 'Dismiss',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: svc?.dismissBanner,
              ),
            ]),
          ),
        RouteWeatherAdviceList(advice: advice, max: max),
      ]),
    );
  }
}
