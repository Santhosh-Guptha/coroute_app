import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feed_service.dart';
import '../../domain/feed/feed_rules.dart';
import 'feed_widgets.dart';

// v3.62 Early join (canvas CommunityFeed_* board 7): the host picks when chosen riders can ask before everyone (at most
// 48 hours before), how many seats (at most 60 %) and who (followers, interested riders, past riders, members). The
// host can turn it off any time. It is a head start to ask, never paid.

class EarlyJoinSheet extends StatefulWidget {
  const EarlyJoinSheet({super.key, required this.crewId, required this.rideId, this.startAt});
  final String crewId;
  final String rideId;
  final DateTime? startAt;

  static Future<void> show(BuildContext context, {required String crewId, required String rideId, DateTime? startAt}) =>
      showAppSheet<void>(context, isScrollControlled: true, builder: (_) => EarlyJoinSheet(crewId: crewId, rideId: rideId, startAt: startAt));

  @override
  State<EarlyJoinSheet> createState() => _EarlyJoinSheetState();
}

class _EarlyJoinSheetState extends State<EarlyJoinSheet> {
  EarlyJoinSetup? _s;
  bool _failed = false;
  bool _on = false;
  late DateTime _everyone;
  late DateTime _opens;
  int _seats = 1;
  final Set<String> _groups = {'followers', 'interested'};
  bool _notify = true;
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final start = widget.startAt ?? now.add(const Duration(days: 7));
    _everyone = _hour(start.subtract(const Duration(days: 2)).isAfter(now.add(const Duration(hours: 2))) ? start.subtract(const Duration(days: 2)) : now.add(const Duration(hours: 26)));
    _opens = _everyone.subtract(const Duration(hours: 48));
    if (_opens.isBefore(now)) _opens = _hour(now.add(const Duration(hours: 1)));
    _load();
  }

  static DateTime _hour(DateTime t) => DateTime(t.year, t.month, t.day, t.hour);

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final s = svc == null ? null : await svc.earlyJoinOf(widget.crewId, widget.rideId);
    if (!mounted) return;
    setState(() {
      _s = s;
      _failed = s == null;
      if (s != null && s.on) {
        _on = true;
        _opens = s.opensAt ?? _opens;
        _everyone = s.everyoneAt ?? _everyone;
        _seats = s.seats.clamp(1, s.maxSeats < 1 ? 1 : s.maxSeats);
        _groups
          ..clear()
          ..addAll(s.groups);
      } else if (s != null) {
        _seats = (s.maxSeats / 2).ceil().clamp(1, s.maxSeats < 1 ? 1 : s.maxSeats);
      }
    });
  }

  Future<void> _pick(bool opens) async {
    final cur = opens ? _opens : _everyone;
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: cur.isBefore(now) ? now : cur, firstDate: DateTime(now.year, now.month, now.day), lastDate: widget.startAt ?? now.add(const Duration(days: 365)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(cur));
    if (t == null || !mounted) return;
    final v = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    setState(() {
      if (opens) {
        _opens = v;
      } else {
        _everyone = v;
      }
    });
  }

  Future<void> _save() async {
    final svc = feedServiceOf(context);
    final s = _s;
    if (svc == null || s == null || _busy) return;
    if (_on) {
      final p = EarlyJoinRules.problem(opensAt: _opens, everyoneAt: _everyone, seats: s.rideSeats, earlySeats: _seats, groups: _groups, startAt: widget.startAt);
      setState(() => _problem = p);
      if (p != null) return;
    }
    setState(() => _busy = true);
    final r = await svc.setEarlyJoin(widget.crewId, widget.rideId, on: _on, opensAt: _opens, everyoneAt: _everyone, seats: _seats, groups: _groups, notify: _notify);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return setState(() => _problem = r.error);
    Navigator.pop(context);
    feedSay(context, _on ? 'Early join saved. ${_notify ? 'Chosen riders hear when it opens.' : ''}' : 'Early join is off. Everyone asks at the same time.');
  }

  Widget _when(String key, String label, DateTime t, VoidCallback onTap) => ListTile(
        key: Key(key),
        contentPadding: EdgeInsets.zero,
        minTileHeight: 56,
        title: Text(label),
        subtitle: Text(FeedWords.when(t)),
        trailing: const Icon(Icons.edit_calendar_outlined),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: _failed ? Text('Could not load. Check your internet.', style: AppText.body.copyWith(color: AppTheme.text2)) : const Center(child: CircularProgressIndicator()),
      );
    }
    final max = s.maxSeats;
    return ListView(key: const Key('early_join_sheet'), shrinkWrap: true, children: [
      const AppSheetHeader(title: 'Early join', subtitle: 'Some riders can ask before everyone else'),
      DsSwitchRow(key: const Key('early_on'), label: 'Early join', subtitle: max < 1 ? 'This ride has too few seats for early join.' : 'Up to 48 hours, up to $max of ${s.rideSeats} seats', value: _on, onChanged: max < 1 ? (_) {} : (v) => setState(() => _on = v)),
      if (_on) ...[
        _when('early_opens', 'Early join opens', _opens, () => _pick(true)),
        _when('early_everyone', 'Open to everyone', _everyone, () => _pick(false)),
        const SizedBox(height: 8),
        Text('Seats for early join', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
        Row(children: [
          IconButton(key: const Key('early_seats_minus'), tooltip: 'One seat fewer', onPressed: _seats > 1 ? () => setState(() => _seats--) : null, icon: const Icon(Icons.remove_circle_outline)),
          Semantics(liveRegion: true, child: Text('$_seats of $max', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
          IconButton(key: const Key('early_seats_plus'), tooltip: 'One seat more', onPressed: _seats < max ? () => setState(() => _seats++) : null, icon: const Icon(Icons.add_circle_outline)),
        ]),
        const SizedBox(height: 8),
        Text('Who can join early', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in EarlyJoinRules.groupLabels.entries)
            FilterChip(
              key: Key('early_group_${e.key}'),
              label: Text(e.value),
              selected: _groups.contains(e.key),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (v) => setState(() => v ? _groups.add(e.key) : _groups.remove(e.key)),
            ),
        ]),
        DsSwitchRow(key: const Key('early_notify'), label: 'Tell them when it opens', value: _notify, onChanged: (v) => setState(() => _notify = v)),
      ],
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_problem!, key: const Key('early_problem'), style: AppText.label.copyWith(color: AppTheme.danger))),
      const SizedBox(height: 8),
      Text('A head start to ask for a seat. You still say yes to each rider. Nothing is paid.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 12),
      DsButton(key: const Key('early_save'), label: 'Save', onPressed: _save, loading: _busy),
    ]);
  }
}

/// The host's entry to early join (ride manage screen): one row, opens the sheet.
class EarlyJoinManageRow extends StatelessWidget {
  const EarlyJoinManageRow({super.key, required this.crewId, required this.rideId, this.startAt});
  final String crewId;
  final String rideId;
  final DateTime? startAt;
  @override
  Widget build(BuildContext context) {
    if (!FeedService.communityOn) return const SizedBox.shrink();
    return ListTile(
      key: const Key('early_join_row'),
      minTileHeight: 56,
      leading: Icon(Icons.schedule_rounded, color: AppTheme.primary),
      title: const Text('Early join'),
      subtitle: const Text('Let followers or past riders ask first'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => EarlyJoinSheet.show(context, crewId: crewId, rideId: rideId, startAt: startAt),
    );
  }
}
