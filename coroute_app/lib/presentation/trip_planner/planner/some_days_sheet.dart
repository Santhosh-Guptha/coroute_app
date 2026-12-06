import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart' hide StopKind;
import '../../../domain/trip_planner/trip_planner_models.dart';
import '../../../domain/trip_planner/trip_planner_rules.dart';

// v3.62 trip planner (canvas D "Join for some days"): pick the days, where to join and where to leave. Only when the
// host turned "Riders can join for some days" on (off by default). The rider gets only their days in the itinerary,
// the carry list and the live rides; getting there and back is their own plan.

class SomeDaysSheet extends StatefulWidget {
  const SomeDaysSheet({super.key, required this.itinerary, this.initial, required this.hostName});
  final Itinerary itinerary;
  final RiderDays? initial;
  final String hostName;

  /// Returns the chosen days; `(null)` record value = the whole trip; null = closed without a choice.
  static Future<({RiderDays? days})?> show(BuildContext context, {required Itinerary itinerary, RiderDays? initial, String hostName = 'The host'}) =>
      showAppSheet<({RiderDays? days})>(context, isScrollControlled: true, builder: (_) => SomeDaysSheet(itinerary: itinerary, initial: initial, hostName: hostName));

  @override
  State<SomeDaysSheet> createState() => _SomeDaysSheetState();
}

class _SomeDaysSheetState extends State<SomeDaysSheet> {
  late int _from = widget.initial?.fromDay ?? 1;
  late int _to = widget.initial?.toDay ?? widget.itinerary.days.length;
  late String _join = widget.initial?.joinStopId ?? 'start';
  late String _leave = widget.initial?.leaveStopId ?? 'end';

  int get _count => widget.itinerary.days.length;

  void _tapDay(int n) => setState(() {
        if (n < _from) {
          _from = n;
          _join = 'start';
        } else if (n > _to) {
          _to = n;
          _leave = 'end';
        } else if (n == _from && n < _to) {
          _from = n + 1;
          _join = 'start';
        } else if (n == _to && n > _from) {
          _to = n - 1;
          _leave = 'end';
        } else {
          _from = n;
          _to = n;
          _join = 'start';
          _leave = 'end';
        }
      });

  bool get _whole => _from == 1 && _to == _count;

  @override
  Widget build(BuildContext context) {
    final it = widget.itinerary;
    final label = PlannerRules.daysLabel(RiderDays(fromDay: _from, toDay: _to));
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
      Semantics(header: true, child: Text('Which days are you riding?', style: AppText.headline.copyWith(fontSize: 20))),
      Text('${widget.hostName} allows joining for some days', style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (var n = 1; n <= _count; n++)
          Semantics(
            button: true,
            selected: n >= _from && n <= _to,
            label: 'Day $n${it.days[n - 1].isRest ? ', rest day' : ''}${n >= _from && n <= _to ? ', riding' : ''}',
            excludeSemantics: true,
            onTap: () => _tapDay(n),
            child: ChoiceChip(
              key: Key('someday_$n'),
              label: Text('Day $n'),
              selected: n >= _from && n <= _to,
              onSelected: (_) => _tapDay(n),
              materialTapTargetSize: MaterialTapTargetSize.padded,
            ),
          ),
      ]),
      const SizedBox(height: 16),
      _picker('Join at', _from, _join, false, (v) => setState(() => _join = v)),
      const SizedBox(height: 8),
      _picker('Leave at', _to, _leave, true, (v) => setState(() => _leave = v)),
      const SizedBox(height: 12),
      Text(
        'You get only your days in the itinerary, the carry list and the live rides. Getting there and back on your own is your plan; the host sees "$label".',
        style: AppText.caption.copyWith(color: AppTheme.text2),
      ),
      const SizedBox(height: 16),
      DsButton(
        key: const Key('someday_save'),
        label: _whole ? 'Ride the whole trip' : 'Ride $label',
        icon: Icons.check_rounded,
        onPressed: () => Navigator.of(context).pop((days: _whole ? null : RiderDays(fromDay: _from, toDay: _to, joinStopId: _join, leaveStopId: _leave))),
      ),
    ]);
  }

  Widget _picker(String title, int day, String value, bool leave, ValueChanged<String> onChanged) {
    final d = widget.itinerary.days[day - 1];
    final options = <(String, String)>[
      (leave ? 'end' : 'start', PlannerRules.joinWords(widget.itinerary, day, leave ? 'end' : 'start', leave: leave)),
      for (final s in d.stops) (s.id, PlannerRules.joinWords(widget.itinerary, day, s.id)),
    ];
    final current = options.any((o) => o.$1 == value) ? value : options.first.$1;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: AppText.label.copyWith(color: AppTheme.text2)),
      DropdownButton<String>(
        isExpanded: true,
        value: current,
        itemHeight: 56,
        items: [for (final o in options) DropdownMenuItem(value: o.$1, child: Text(o.$2, maxLines: 2, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => v == null ? null : onChanged(v),
      ),
    ]);
  }
}
