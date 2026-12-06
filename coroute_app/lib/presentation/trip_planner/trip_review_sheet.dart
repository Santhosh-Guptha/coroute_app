import '../ride/essentials_sheet.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import 'stop_weather_list.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/route_model.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/weather_service.dart';
import '../../domain/safety/sun_helper.dart';

/// The last step before a ride starts: what the trip looks like (distance,
/// estimated time, stops, riders, departure), the weather along the route
/// and whether the ride ends after dark (3.16), "Save route map", how the
/// group is invited, the optional group speed limit, then [Start Ride].
///
/// [show] returns the chosen speed limit in km/h (0 = off) when the rider
/// presses Start Ride, or null when the sheet is closed.
class TripReviewSheet extends StatefulWidget {
  final String name;
  final String? startName;
  final String? destinationName;
  final RouteModel? route;
  final int stops;
  final int speedLimitKmh;

  /// Planned stops (name, lat, lng) for the weather sample points.
  final List<(String, double, double)> namedStops;
  final double? startLat;
  final double? startLng;
  final double? destinationLat;
  final double? destinationLng;

  /// For the sunset line in tests; defaults to now.
  final DateTime? now;


  /// Label for final confirmation action button.
  final String confirmLabel;

  const TripReviewSheet({
    super.key,
    required this.name,
    this.startName,
    this.destinationName,
    this.route,
    this.stops = 0,
    this.speedLimitKmh = 0,
    this.namedStops = const [],
    this.startLat,
    this.startLng,
    this.destinationLat,
    this.destinationLng,
    this.now,
    this.confirmLabel = 'Confirm and Create Trip',
  });

  static const String checkingWeather = 'Checking weather...';

  static Future<int?> show(
    BuildContext context, {
    required String name,
    String? startName,
    String? destinationName,
    RouteModel? route,
    int stops = 0,
    int speedLimitKmh = 0,
    List<(String, double, double)> namedStops = const [],
    double? startLat,
    double? startLng,
    double? destinationLat,
    double? destinationLng,
    String confirmLabel = 'Confirm and Create Trip',
  }) {
    return showAppSheet<int>(
      context,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: 600,
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      builder: (_) => TripReviewSheet(
        name: name,
        startName: startName,
        destinationName: destinationName,
        route: route,
        stops: stops,
        speedLimitKmh: speedLimitKmh,
        namedStops: namedStops,
        startLat: startLat,
        startLng: startLng,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
        confirmLabel: confirmLabel,
      ),
    );
  }

  /// The sunset line for this trip (pure): null by day. The destination position,
  /// else the route's last point, decides the sunset.
  static String? darkLine({
    required DateTime now,
    required RouteModel? route,
    double? destinationLat,
    double? destinationLng,
    required String Function(DateTime) fmtTime,
  }) {
    if (route == null) return null;
    var lat = destinationLat ?? 0.0, lng = destinationLng ?? 0.0;
    if ((lat == 0 && lng == 0) && route.points.isNotEmpty) {
      final (la, ln) = route.points.last;
      lat = la;
      lng = ln;
    }
    if (lat == 0 && lng == 0) return null;
    return DarkCheck.reviewLine(departure: now, eta: Duration(seconds: route.durationS), lat: lat, lng: lng, fmtTime: fmtTime);
  }

  /// v3.62 fix C: the review's after-dark and weather lines for a start that skips this sheet ("Lone wolf, right
  /// now"), for the Ready to ride screen or the start note. Same rules: the sunset from [darkLine], one weather check
  /// (cached; none under data saver, none without a route). Never throws; empty when nothing applies.
  static Future<List<String>> rideNotes(
    BuildContext context, {
    required RouteModel? route,
    double? destinationLat,
    double? destinationLng,
    String destinationName = '',
    List<(String, double, double)> namedStops = const [],
    DateTime? now,
  }) async {
    final r = route;
    if (r == null) return const [];
    final at = now ?? DateTime.now();
    final loc = MaterialLocalizations.of(context);
    final h24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final notes = <String>[];
    final dark = darkLine(
      now: at,
      route: r,
      destinationLat: destinationLat,
      destinationLng: destinationLng,
      fmtTime: (d) => loc.formatTimeOfDay(TimeOfDay.fromDateTime(d), alwaysUse24HourFormat: h24),
    );
    if (dark != null) notes.add(dark);
    final weather = Provider.of<WeatherService?>(context, listen: false);
    final lowData = Provider.of<SettingsService?>(context, listen: false)?.lowData ?? false;
    if (weather != null && !lowData && r.points.isNotEmpty) {
      try {
        final w = await weather
            .check(WeatherService.samplePoints(
              line: r.points,
              durationS: r.durationS,
              departS: at.millisecondsSinceEpoch ~/ 1000,
              namedStops: namedStops,
              destinationName: destinationName,
            ))
            .timeout(const Duration(seconds: 8));
        final line = w?.line.trim() ?? '';
        if (line.isNotEmpty) notes.add(line);
      } catch (_) {}
    }
    return notes;
  }

  /// "From Home to Fort", "From Home", "To Fort" or "".
  static String fromTo(String? start, String? destination) {
    final s = (start ?? '').trim();
    final d = (destination ?? '').trim();
    if (s.isNotEmpty && d.isNotEmpty) return 'From $s to $d';
    if (s.isNotEmpty) return 'From $s';
    if (d.isNotEmpty) return 'To $d';
    return '';
  }

  @override
  State<TripReviewSheet> createState() => _TripReviewSheetState();
}

class _TripReviewSheetState extends State<TripReviewSheet> {
  late int _limit = widget.speedLimitKmh;
  WeatherSummary? _weather;
  bool _checking = false;
  bool _isStarting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkWeather());
  }

  /// One weather check when the sheet opens (cached 30 min; none under data saver).
  Future<void> _checkWeather() async {
    if (!mounted) return;
    final r = widget.route;
    final weather = Provider.of<WeatherService?>(context, listen: false);
    if (r == null || weather == null || r.points.isEmpty) return;
    final now = widget.now ?? DateTime.now();
    final pts = WeatherService.samplePoints(
      line: r.points,
      durationS: r.durationS,
      departS: now.millisecondsSinceEpoch ~/ 1000,
      namedStops: widget.namedStops,
      destinationName: widget.destinationName ?? '',
    );
    setState(() => _checking = true);
    WeatherSummary? w;
    try {
      w = await weather.check(pts);
    } catch (_) {
      w = null;
    }
    if (!mounted) return;
    setState(() {
      _weather = w;
      _checking = false;
    });
  }

  String _clock(DateTime d) => MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(d),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  @override
  Widget build(BuildContext context) {
    final r = widget.route;
    final hasDestination = (widget.destinationName ?? '').trim().isNotEmpty;
    final lowData = Provider.of<SettingsService?>(context)?.lowData ?? false;
    final weatherLine = _checking ? TripReviewSheet.checkingWeather : (lowData ? L10n.t('weather.off') : _weather?.line);
    final dark = TripReviewSheet.darkLine(
      now: widget.now ?? DateTime.now(),
      route: r,
      destinationLat: widget.destinationLat,
      destinationLng: widget.destinationLng,
      fmtTime: _clock,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSheetHeader(
          title: widget.name,
          subtitle: TripReviewSheet.fromTo(widget.startName, widget.destinationName),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const BouncingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              if (r != null)
                _Stats(
                  distance: formatDistance(r.distanceM),
                  time: formatDuration(Duration(seconds: r.durationS)),
                  stops: widget.stops,
                  departs: RouteSummary.departureText(context, DateTime.now()),
                )
              else
                _Note(
                  icon: Icons.route_rounded,
                  text: hasDestination
                      ? 'No route preview yet. It is made when the ride starts.'
                      : 'No destination yet. You can set it during the ride.',
                ),
              if (r != null && !r.approximate) ...[
                const SizedBox(height: Space.s12),
                EssentialsPreview(route: r),
              ],
              if (r != null && r.approximate)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s8),
                  child: Text('Distance and time are a straight-line estimate.', style: AppText.caption),
                ),
              if (r != null && weatherLine != null) ...[
                const SizedBox(height: Space.s12),
                _Note(icon: Icons.umbrella_rounded, text: weatherLine),
                if (!_checking && _weather != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s4, left: 32),
                    // The credit the gateway sent for its provider (MET Norway by default), else the built-in line.
                    child: Text(_weather?.attribution.isNotEmpty == true ? _weather!.attribution : L10n.t('weather.by'), style: AppText.caption),
                  ),
                // v3.63 trip planning lite: rain chance, temperature and wind at each named stop at its ETA.
                if (!_checking && _weather != null) const Padding(padding: EdgeInsets.only(left: 32), child: StopWeatherList()),
              ],
              if (dark != null) ...[
                const SizedBox(height: Space.s12),
                _Note(icon: Icons.nights_stay_outlined, text: dark, warning: true),
              ],
              const SizedBox(height: Space.s16),
              const _Note(
                icon: Icons.group_add_outlined,
                text: 'After you start, share the ride code so your group can join.',
              ),
              // v3.63: optional pre-ride checklist (never blocks the start).
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('trip_review_checklist'),
                  onPressed: () => PreRideChecklistScreen.open(context),
                  icon: const Icon(Icons.checklist_rounded),
                  label: const Text('Pre-ride checklist'),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Icon(Icons.speed_rounded, size: 22, color: AppTheme.accentText),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('Group speed limit', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
                  ),
                  Text(_limit > 0 ? '$_limit km/h' : 'Off', style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: Space.s8,
                runSpacing: Space.s8,
                children: [
                  for (final v in AppConstants.speedLimitChoices)
                    ChoiceChip(
                      label: Text(v == 0 ? 'Off' : '$v'),
                      selected: _limit == v,
                      onSelected: (_) => setState(() => _limit = v),
                      selectedColor: AppTheme.brand,
                      backgroundColor: AppTheme.card,
                      labelStyle: TextStyle(color: _limit == v ? Colors.white : AppTheme.text, fontSize: 13, fontWeight: FontWeight.w600),
                      side: BorderSide(color: _limit == v ? AppTheme.brand : AppTheme.border, width: 2),
                      showCheckmark: false,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                ],
              ),
              const SizedBox(height: Space.s8),
              Text(
                'Over it for 10 s: the group is told once.',
                style: AppText.caption,
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s16),
        // A FilledButton (tests measure it): 56 dp, teal, radius 16.
        FilledButton.icon(
          key: const Key('trip_review_confirm_button'),
          onPressed: _isStarting
              ? null
              : () {
                  if (!mounted) return;
                  setState(() => _isStarting = true);
                  Navigator.pop(context, _limit);
                },
          icon: _isStarting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.play_arrow_rounded),
          label: Text(
            _isStarting ? 'Preparing your trip...' : widget.confirmLabel,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
      ],
    );
  }
}

/// Four stat cells (Distance / Time / Stops / Departs) on a soft fill: one
/// row when there is room, otherwise two rows of two.
class _Stats extends StatelessWidget {
  final String distance;
  final String time;
  final int stops;
  final String departs;

  const _Stats({required this.distance, required this.time, required this.stops, required this.departs});

  @override
  Widget build(BuildContext context) {
    final cells = <Widget>[
      DsStatCell(label: 'Distance', value: distance),
      DsStatCell(label: 'Time', value: time),
      DsStatCell(label: stops == 1 ? 'Stop' : 'Stops', value: '$stops'),
      DsStatCell(label: 'Departs', value: departs),
    ];
    return LayoutBuilder(builder: (context, c) {
      final oneRow = c.maxWidth >= 420;
      // IntrinsicHeight bounds the row so the cells can stretch to one height.
      Widget row(List<Widget> items) => IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: items[i]),
                ],
              ],
            ),
          );
      if (oneRow) return row(cells);
      return Column(
        children: [
          row(cells.sublist(0, 2)),
          const SizedBox(height: 10),
          row(cells.sublist(2)),
        ],
      );
    });
  }
}

/// One line with a teal (or amber) outline icon in front of it.
class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool warning;

  const _Note({required this.icon, required this.text, this.warning = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: warning ? AppTheme.warnText : AppTheme.accentText),
        const SizedBox(width: 10),
        Expanded(child: Text(text, maxLines: 4, overflow: TextOverflow.ellipsis, style: AppText.body)),
      ],
    );
  }
}
