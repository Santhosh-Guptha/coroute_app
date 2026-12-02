import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../../core/ui/ui.dart';
import '../../domain/journey/journey_insights.dart';
import 'journey_data.dart';
import 'journey_map.dart';
import 'journey_palette.dart';

/// v3.65 ride journey, "Route and stops" (design artboard "RouteMap"): the route with numbered stop
/// markers 1..n (merged into "3-5" where they would overlap at this zoom) and a sheet listing them.
class JourneyStopsScreen extends StatefulWidget {
  final String title;
  final JourneyData data;
  final VoidCallback? onPlay;
  final bool embedded;
  const JourneyStopsScreen({super.key, required this.title, required this.data, this.onPlay, this.embedded = false});

  static Future<void> open(BuildContext context, JourneyStopsScreen screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Theme(data: JP.theme(context), child: screen)));

  @override
  State<JourneyStopsScreen> createState() => _JourneyStopsScreenState();
}

class _JourneyStopsScreenState extends State<JourneyStopsScreen> {
  final MapController _map = MapController();
  int? _selected;

  String _t(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));
  String _dur(int ms) => formatDuration(Duration(milliseconds: ms));

  void _select(JourneyStop s) {
    setState(() => _selected = s.number);
    try {
      final z = _map.camera.zoom;
      _map.move(LatLng(s.lat, s.lng), z < 14 ? 14 : z);
    } catch (_) {
      // Map not laid out yet.
    }
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final stops = d.stops;
    final stopped = stops.fold<int>(0, (a, s) => a + s.durationMs);
    final longest = stops.isEmpty ? 0 : stops.map((s) => s.durationMs).reduce((a, b) => a > b ? a : b);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final body = Stack(children: [
        Positioned.fill(
          child: d.hasRoute || stops.isNotEmpty
              ? JourneyMap(
                  data: d,
                  interactive: true,
                  controller: _map,
                  stops: stops,
                  selectedStop: _selected,
                  onStopTap: _select,
                  fitPadding: const EdgeInsets.fromLTRB(40, 40, 40, 260),
                )
              : Center(child: Text('No recorded route for this ride.', style: JP.body)),
        ),
        DraggableScrollableSheet(
          initialChildSize: 0.36,
          minChildSize: 0.16,
          maxChildSize: 0.85,
          builder: (context, scroll) => DecoratedBox(
            decoration: BoxDecoration(
              color: JP.card,
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              border: Border(top: BorderSide(color: JP.border)),
            ),
            child: ListView(
              controller: scroll,
              padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + bottom),
              children: [
                Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: JP.border, borderRadius: BorderRadius.circular(2)))),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Semantics(
                        header: true,
                        child: Text(stops.isEmpty ? 'No stops recorded' : '${stops.length} ${stops.length == 1 ? 'stop' : 'stops'} on the way', style: JP.h2),
                      ),
                      if (stops.isNotEmpty) Text('${_dur(stopped)} stopped · longest ${_dur(longest)}', style: JP.caption),
                    ]),
                  ),
                  if (widget.onPlay != null)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: JP.action, foregroundColor: JP.onAction, minimumSize: const Size(JP.tap, JP.tap)),
                      onPressed: widget.onPlay,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play'),
                    ),
                ]),
                const SizedBox(height: 12),
                for (final s in stops) _row(s),
              ],
            ),
          ),
        ),
      ]);
    if (widget.embedded) return body;
    return Scaffold(
      backgroundColor: JP.bg,
      appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: body,
    );
  }

  Widget _row(JourneyStop s) {
    final sel = s.number == _selected;
    final riders = s.riders.length;
    return Semantics(
      button: true,
      selected: sel,
      label: 'Stop ${s.number}, ${s.place.isEmpty ? 'unnamed place' : s.place}, ${_t(s.startMs)}, ${_dur(s.durationMs)}',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _select(s),
        child: ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            margin: const EdgeInsets.only(bottom: 6),
            decoration: sel ? JP.cardBox(color: JP.actionSoft, borderColor: JP.action) : null,
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: sel ? JP.action : JP.card, shape: BoxShape.circle, border: Border.all(color: JP.action, width: 2)),
                child: Text('${s.number}', style: JP.bodyStrong.copyWith(fontSize: 13, color: sel ? JP.onAction : JP.action)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.place.isEmpty ? 'Stop ${s.number}' : s.place, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.bodyStrong),
                  Text('${_t(s.startMs)} · ${_dur(s.durationMs)}${riders > 1 ? ' · $riders riders' : ''}', style: JP.caption),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
