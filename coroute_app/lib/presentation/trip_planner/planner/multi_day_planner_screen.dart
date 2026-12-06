import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart' hide StopKind;
import '../../../data/services/api_client.dart';
import '../../../data/services/trip_planner_service.dart';
import '../../../domain/trip_planner/trip_planner_models.dart';
import '../../../domain/trip_planner/trip_planner_rules.dart';
import '../../../domain/trip_planner/trip_templates.dart';
import '../../../domain/trips/trip_checklist.dart';
import 'day_editor_screen.dart';
import 'itinerary_view.dart';
import 'planner_widgets.dart';

// v3.62 trip planner, host (canvases 1 start, 2 days overview, 6 carry list, 7 riders, 8 more, E publish review): one
// generic screen for trips, club rides and operator trips (PlannerOwner). The host works on a draft: Save keeps it,
// Publish shows riders the new version and tells joined + interested riders once. Riders who open this screen get the
// itinerary view instead.

class MultiDayPlannerScreen extends StatefulWidget {
  const MultiDayPlannerScreen({super.key, required this.owner, this.service, this.initialTab = 0});
  final PlannerOwner owner;
  final TripPlannerService? service;
  final int initialTab;

  static Future<void> open(BuildContext context, PlannerOwner owner, {TripPlannerService? service}) => Navigator.of(context).push<void>(
        MaterialPageRoute(settings: const RouteSettings(name: '/planner'), builder: (_) => MultiDayPlannerScreen(owner: owner, service: service)),
      );

  @override
  State<MultiDayPlannerScreen> createState() => _MultiDayPlannerScreenState();
}

class _MultiDayPlannerScreenState extends State<MultiDayPlannerScreen> {
  PlannerView? _view;
  Itinerary _it = const Itinerary();
  List<ChecklistItem> _carry = const [];
  Luggage _luggage = const Luggage();
  bool _someDays = false;
  bool _dirty = false;
  bool _busy = false;
  bool _loading = true;
  String? _error;
  List<PastTrip> _past = const [];

  TripPlannerService? get _svc {
    if (widget.service != null) return widget.service;
    try {
      return TripPlannerService.of(context.read<ApiClient>());
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _take(PlannerView v) {
    _view = v;
    _it = v.itinerary ?? const Itinerary();
    _carry = v.carry;
    _luggage = v.luggage ?? const Luggage();
    _someDays = v.someDays;
    _dirty = false;
  }

  Future<void> _load() async {
    final svc = _svc;
    if (svc == null) return setState(() => _loading = false);
    setState(() {
      _loading = true;
      _error = null;
    });
    PlannerView? v;
    try {
      v = await svc.load(widget.owner);
    } catch (_) {
      v = svc.cached(widget.owner);
    }
    final past = v != null && v.canEdit && (v.itinerary?.days.isEmpty ?? true) ? await svc.mine() : const <PastTrip>[];
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (v == null) {
        _error = 'Could not open the plan. Check your signal and try again.';
      } else {
        _take(v);
        _past = past.where((p) => p.owner != widget.owner).toList();
      }
    });
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  void _edit(void Function() f) => setState(() {
        f();
        _dirty = true;
      });

  Future<bool> _save({bool quiet = false}) async {
    final svc = _svc;
    if (svc == null) return false;
    setState(() => _busy = true);
    final r = await svc.save(widget.owner, itinerary: _it, carry: _carry, luggage: _luggage, someDays: _someDays);
    if (!mounted) return false;
    setState(() {
      _busy = false;
      if (r.view != null) _take(r.view!);
    });
    if (!r.ok) {
      _say(r.error ?? 'Could not save.');
      return false;
    }
    if (!quiet) _say('Saved. Riders see it after you publish.');
    return true;
  }

  Future<void> _publish() async {
    final problem = PlannerRules.publishProblem(_it);
    if (problem != null) return _say(problem);
    if (_dirty && !await _save(quiet: true)) return;
    if (!mounted || _view == null) return;
    final note = await PublishSheet.show(context, _view!);
    if (note == null || !mounted) return;
    setState(() => _busy = true);
    final r = await _svc!.publish(widget.owner, note: note);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.view != null) _take(r.view!);
    });
    if (!r.ok) return _say(r.error ?? 'Could not publish.');
    _say(r.told > 0 ? 'Published. ${r.told} ${r.told == 1 ? 'rider was' : 'riders were'} told.' : 'Published.');
  }

  Future<void> _fromTemplate(TripTemplate t) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      helpText: 'Date of Day 1',
      initialDate: now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (!mounted) return;
    _edit(() {
      _it = t.itinerary(startDate: picked == null ? '' : PlannerRules.isoDate(picked));
      if (_carry.isEmpty) _carry = t.carryList();
      _luggage = t.luggage;
    });
  }

  Future<void> _duplicate(PastTrip p) async {
    final svc = _svc;
    if (svc == null) return;
    setState(() => _busy = true);
    final r = await svc.duplicate(widget.owner, p.owner);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.view != null) _take(r.view!);
    });
    if (!r.ok) _say(r.error ?? 'Could not copy that trip.');
  }

  Future<void> _openDay(int n) async {
    final res = await DayEditorScreen.open(context, _it, n, title: _view?.title ?? '');
    if (res != null && mounted && !identical(res, _it)) _edit(() => _it = res);
  }

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final cur = DateTime.tryParse(_it.startDate);
    final picked = await showDatePicker(
      context: context,
      helpText: 'Date of Day 1',
      initialDate: cur != null && !cur.isBefore(DateTime(now.year, now.month, now.day)) ? cur : now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) _edit(() => _it = _it.copyWith(startDate: PlannerRules.isoDate(picked)));
  }

  Future<void> _planB(int day, bool on) async {
    final svc = _svc;
    if (svc == null) return;
    final ok = await confirmAction(
      context,
      title: on ? 'Switch to Plan B for Day $day?' : 'Back to the main route for Day $day?',
      message: 'Everyone riding Day $day gets one notice.',
      confirmLabel: on ? 'Use Plan B' : 'Use main route',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final r = await svc.planB(widget.owner, day, on);
    if (!mounted) return;
    setState(() {
      _busy = false;
      // With unsaved edits keep them; only the server view (the Plan B switches read it) moves on.
      if (r.view != null) _dirty ? _view = r.view : _take(r.view!);
    });
    if (!r.ok) _say(r.error ?? 'Could not change Plan B.');
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    return confirmAction(context, title: 'Leave without saving?', message: 'Your changes to the plan are not saved yet.', confirmLabel: 'Leave', destructive: true);
  }

  @override
  Widget build(BuildContext context) {
    final v = _view;
    if (v != null && !v.canEdit) {
      return Scaffold(appBar: AppBar(title: Text(v.title.isEmpty ? 'Itinerary' : v.title)), body: ItineraryView(owner: widget.owner, initial: v, embedded: false, service: _svc));
    }
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmLeave()) {
          _dirty = false;
          nav.pop();
        }
      },
      child: PlannerLayout(builder: (context, bold) {
        final empty = _it.days.isEmpty;
        return DefaultTabController(
          length: 4,
          initialIndex: widget.initialTab.clamp(0, 3),
          child: Scaffold(
            appBar: AppBar(
              title: Text(v?.title.isNotEmpty == true ? v!.title : 'Plan the trip', maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                if (v != null && !empty)
                  TextButton(key: const Key('planner_save'), onPressed: _busy || !_dirty ? null : () => _save(), child: const Text('Save')),
              ],
              bottom: v == null || empty
                  ? null
                  : const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                      Tab(key: Key('planner_tab_days'), text: 'Days'),
                      Tab(key: Key('planner_tab_carry'), text: 'Carry list'),
                      Tab(key: Key('planner_tab_riders'), text: 'Riders'),
                      Tab(key: Key('planner_tab_more'), text: 'More'),
                    ]),
            ),
            body: _loading
                ? const Center(child: CircularProgressIndicator())
                : v == null
                    ? _errorBody()
                    : empty
                        ? _startBody(bold)
                        : TabBarView(children: [_daysTab(bold), _carryTab(bold), _ridersTab(bold), _moreTab(bold)]),
            bottomNavigationBar: v == null || empty
                ? null
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: DsButton(
                        key: const Key('planner_publish'),
                        label: v.published ? (_dirty || v.draftChanged ? 'Review and publish changes' : 'Published') : 'Review and publish',
                        icon: Icons.campaign_rounded,
                        loading: _busy,
                        onPressed: _busy || (v.published && !_dirty && !v.draftChanged) ? null : _publish,
                      ),
                    ),
                  ),
          ),
        );
      }),
    );
  }

  Widget _errorBody() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error ?? 'Could not open the plan.', textAlign: TextAlign.center, style: AppText.body),
            const SizedBox(height: 12),
            DsButton(label: 'Try again', onPressed: _load),
          ]),
        ),
      );

  // Canvas 1: start from a template or copy a past trip.
  Widget _startBody(bool bold) => ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        PlannerHeader(overline: 'Plan the trip', title: 'How do you want to start?', line: 'Up to ${PlannerLimits.days} days. You can change everything later.', bold: bold),
        PlannerSection(bold: bold, icon: Icons.auto_awesome_motion_rounded, title: 'Start from a template', children: [
          for (final t in TripTemplates.all)
            DsListRow(
              key: Key('planner_tpl_${t.id}'),
              icon: t.days.isEmpty ? Icons.add_rounded : Icons.map_outlined,
              label: t.name,
              value: t.summary,
              onTap: _busy ? null : () => _fromTemplate(t),
            ),
        ]),
        if (_past.isNotEmpty)
          PlannerSection(bold: bold, icon: Icons.content_copy_rounded, title: 'Copy a past trip', children: [
            for (final p in _past.take(8))
              DsListRow(
                icon: Icons.history_rounded,
                label: p.title.isEmpty ? 'Untitled trip' : p.title,
                value: [if (p.days > 0) '${p.days} ${p.days == 1 ? 'day' : 'days'}', if (p.riders > 0) '${p.riders} riders'].join(' · '),
                onTap: _busy ? null : () => _duplicate(p),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Text('Copies the days, stops, carry list and luggage. Riders, dates and ticks are not copied.', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ),
          ]),
      ]);

  // Canvas 2: the days overview.
  Widget _daysTab(bool bold) {
    final it = _it;
    final v = _view!;
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          PlannerStat('${it.days.length}', it.days.length == 1 ? 'day' : 'days'),
          PlannerStat(plannerNumber(PlannerRules.totalKm(it)), 'km'),
          PlannerStat('${PlannerRules.nights(it)}', PlannerRules.nights(it) == 1 ? 'night' : 'nights'),
          if (PlannerRules.restDays(it) > 0) PlannerStat('${PlannerRules.restDays(it)}', 'rest'),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: DsListRow(
          key: const Key('planner_start_date'),
          icon: Icons.event_rounded,
          label: it.startDate.isEmpty ? 'Pick the date of Day 1' : 'Day 1 · ${PlannerRules.dayDate(it, 1)}',
          value: it.startDate.isEmpty ? null : PlannerRules.dateRange(it),
          divider: false,
          onTap: _pickStart,
        ),
      ),
      if (v.published && (_dirty || v.draftChanged))
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: PlannerNote(icon: Icons.edit_note_rounded, text: 'You have changes riders do not see yet. Publish to tell them.', warning: true),
        ),
      const SizedBox(height: 8),
      for (final d in it.days)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: DayCard(key: Key('planner_day_${d.n}'), itinerary: it, day: d, bold: bold, planBOn: d.planB?.on == true, onTap: () => _openDay(d.n)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('planner_add_day'),
                onPressed: it.days.length >= PlannerLimits.days ? null : () => _edit(() => _it = PlannerRules.addDay(_it) ?? _it),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add a day'),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('planner_add_rest'),
                onPressed: it.days.length >= PlannerLimits.days ? null : () => _edit(() => _it = PlannerRules.addDay(_it, rest: true) ?? _it),
                icon: const Icon(Icons.bedtime_outlined),
                label: const Text('Rest day'),
              ),
            ),
          ),
        ]),
      ),
      if (it.days.length >= PlannerLimits.days)
        Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text('Trips are up to ${PlannerLimits.days} days.', style: AppText.caption.copyWith(color: AppTheme.text2))),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text('Each ride day is its own live ride: you start it on the day from the ride page.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ),
    ]);
  }

  // Canvas 6: the carry list (up to 40 items, Required / Suggested by category).
  Widget _carryTab(bool bold) {
    final have = {for (final c in _carry) c.id};
    final extra = TripTemplates.carryItems.values.where((c) => !have.contains(c.id)).toList();
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text('${PlannerRules.carrySummary(_carry)} · up to ${PlannerLimits.carry}', key: const Key('planner_carry_count'), style: AppText.body.copyWith(color: AppTheme.text2)),
      ),
      for (final (cat, items) in PlannerRules.byCategory(_carry))
        PlannerSection(bold: bold, icon: Icons.backpack_outlined, title: cat.label, children: [
          for (final i in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(i.text, style: AppText.body)),
                  IconButton(
                    key: Key('planner_carry_remove_${i.id}'),
                    tooltip: 'Remove ${i.text}',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => _edit(() => _carry = _carry.where((c) => c.id != i.id).toList()),
                  ),
                ]),
                RequiredToggle(item: i.text, required: i.required, onChanged: (r) => _edit(() => _carry = [for (final c in _carry) c.id == i.id ? c.copyWith(required: r) : c])),
              ]),
            ),
        ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            key: const Key('planner_carry_add'),
            onPressed: _carry.length >= PlannerLimits.carry ? null : _addCarry,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add an item'),
          ),
        ),
      ),
      if (extra.isNotEmpty && _carry.length < PlannerLimits.carry)
        PlannerSection(bold: bold, icon: Icons.playlist_add_rounded, title: 'Quick add', children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in extra)
              ActionChip(
                key: Key('planner_carry_quick_${c.id}'),
                label: Text(c.text),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onPressed: _carry.length >= PlannerLimits.carry ? null : () => _edit(() => _carry = [..._carry, c]),
              ),
          ]),
        ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text('Required means "please bring". It never stops the ride from starting.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ),
    ]);
  }

  Future<void> _addCarry() async {
    final res = await CarryItemSheet.show(context);
    if (res == null || !mounted) return;
    final used = {for (final c in _carry) c.id};
    var n = DateTime.now().millisecondsSinceEpoch % 1000000;
    String id;
    do {
      id = 'c${(n++).toRadixString(36)}';
    } while (used.contains(id));
    _edit(() => _carry = [..._carry, ChecklistItem(id: id, text: res.text, required: res.required, category: res.category)]);
  }

  // Canvas 7: readiness per rider and who rides which day.
  Widget _ridersTab(bool bold) {
    final v = _view!;
    final days = _it.days;
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text(
          '${v.joinedCount} joined · ${v.interestedCount} interested${v.seats > 0 ? ' · ${v.seats} seats' : ''}',
          key: const Key('planner_riders_counts'),
          style: AppText.body.copyWith(color: AppTheme.text2),
        ),
      ),
      if (v.perDay.isNotEmpty && days.isNotEmpty)
        PlannerSection(bold: bold, icon: Icons.calendar_view_week_rounded, title: 'Who rides which day', children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < days.length && i < v.perDay.length; i++)
              Semantics(
                label: 'Day ${i + 1}: ${days[i].isRest ? 'rest day' : '${v.perDay[i]} riding'}',
                excludeSemantics: true,
                child: DsChip('Day ${i + 1} · ${days[i].isRest ? 'rest' : v.perDay[i]}', key: Key('planner_perday_${i + 1}')),
              ),
          ]),
        ]),
      PlannerSection(bold: bold, icon: Icons.groups_rounded, title: 'Ready to ride', children: [
        if (v.riders.isEmpty) Text('Nobody has joined yet.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final r in v.riders)
          Padding(
            key: Key('planner_rider_${r.userId}'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 12),
                child: Icon(
                  (r.ready?.requiredOpen.isEmpty ?? false) ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  color: (r.ready?.requiredOpen.isEmpty ?? false) ? AppTheme.primary : AppTheme.text2,
                ),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.name, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                  if (r.days != null || r.ready != null)
                    Text([if (r.days != null) PlannerRules.daysLabel(r.days), if (r.ready != null) r.ready!.label].join(' · '), style: AppText.caption.copyWith(color: AppTheme.text2)),
                  if (r.ready != null && r.ready!.requiredOpen.isNotEmpty)
                    Text('Still to pack: ${r.ready!.requiredOpen.take(3).join(', ')}', style: AppText.caption.copyWith(color: AppTheme.text2)),
                  if (r.ready != null && r.ready!.requiredOpen.isNotEmpty && r.userId.isNotEmpty)
                    SizedBox(
                      height: 48,
                      child: TextButton.icon(
                        onPressed: _busy ? null : () => _nudge(r),
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: Text('Nudge', semanticsLabel: 'Nudge ${r.name}'),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
      ]),
    ]);
  }

  Future<void> _nudge(PlannerRider r) async {
    final res = await _svc?.nudge(widget.owner, r.userId);
    if (!mounted || res == null) return;
    _say(res.ok ? 'Reminder sent to ${r.name}.' : (res.error ?? 'Could not send a reminder.'));
  }

  // Canvas 8: luggage limits, join for some days, Plan B switches.
  Widget _moreTab(bool bold) {
    final v = _view!;
    final l = _luggage;
    // A plain row (not DsListRow with a trailing pair of buttons): fits 360 dp at text x2.0.
    Widget litres(String label, int value, int max, ValueChanged<int> set, String k) => ConstrainedBox(
          key: Key(k),
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(children: [
            Icon(Icons.luggage_outlined, size: 22, color: AppTheme.accentText),
            const SizedBox(width: 12),
            Expanded(child: Text('$label: ${value == 0 ? 'any' : '$value L'}', style: AppText.body.copyWith(fontWeight: FontWeight.w500))),
            IconButton(tooltip: 'Less', onPressed: value <= 0 ? null : () => set((value - 5).clamp(0, max)), icon: const Icon(Icons.remove_rounded)),
            IconButton(tooltip: 'More', onPressed: value >= max ? null : () => set((value + 5).clamp(0, max)), icon: const Icon(Icons.add_rounded)),
          ]),
        );
    final planBDays = (v.itinerary?.days ?? const <PlanDay>[]).where((d) => d.planB != null).toList();
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      PlannerSection(bold: bold, icon: Icons.luggage_rounded, title: 'Luggage limits', children: [
        litres('Saddle bags (total)', l.saddleL, 80, (x) => _edit(() => _luggage = l.copyWith(saddleL: x)), 'planner_lug_saddle'),
        litres('Tank bag', l.tankL, 40, (x) => _edit(() => _luggage = l.copyWith(tankL: x)), 'planner_lug_tank'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: DsSegment<Backpack>(values: Backpack.values, selected: l.backpack, label: (b) => b.label, onChanged: (b) => _edit(() => _luggage = l.copyWith(backpack: b))),
        ),
        DsSwitchRow(label: 'Pillion can carry a small bag', value: l.pillionBag, divider: false, onChanged: (x) => _edit(() => _luggage = l.copyWith(pillionBag: x))),
        TextFormField(
          key: const Key('planner_lug_note'),
          initialValue: l.note,
          maxLength: PlannerLimits.luggageNote,
          decoration: const InputDecoration(labelText: 'Luggage note (optional)'),
          onChanged: (x) => _edit(() => _luggage = _luggage.copyWith(note: x)),
        ),
      ]),
      PlannerSection(bold: bold, icon: Icons.date_range_rounded, title: 'Joining', children: [
        DsSwitchRow(
          key: const Key('planner_somedays'),
          label: 'Riders can join for some days',
          subtitle: 'They pick their days and where to join and leave. Off: everyone rides the whole trip.',
          value: _someDays,
          divider: false,
          onChanged: (x) => _edit(() => _someDays = x),
        ),
      ]),
      PlannerSection(bold: bold, icon: Icons.umbrella_rounded, title: 'Plan B (bad weather)', children: [
        if (planBDays.isEmpty)
          Text(v.published ? 'No day has a Plan B route yet. Add one in the day editor.' : 'Publish first; then you or the trip lead can switch a day to Plan B.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final d in planBDays)
          DsSwitchRow(
            key: Key('planner_planb_${d.n}'),
            label: 'Day ${d.n}: use Plan B',
            subtitle: d.planB!.note.isEmpty ? 'Decide by ${PlannerRules.clock12(d.planB!.decideBy)} the night before' : d.planB!.note,
            value: d.planB!.on,
            divider: false,
            onChanged: _busy || !v.canPlanB ? null : (x) => _planB(d.n, x),
          ),
      ]),
    ]);
  }
}

/// Add a carry list item: text, category, Required or Suggested.
class CarryItemSheet extends StatefulWidget {
  const CarryItemSheet({super.key});
  static Future<({String text, String category, bool required})?> show(BuildContext context) =>
      showAppSheet<({String text, String category, bool required})>(context, isScrollControlled: true, title: 'Add to the carry list', builder: (_) => const CarryItemSheet());
  @override
  State<CarryItemSheet> createState() => _CarryItemSheetState();
}

class _CarryItemSheetState extends State<CarryItemSheet> {
  final _text = TextEditingController();
  CarryCategory _cat = CarryCategory.gear;
  bool _required = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        TextField(key: const Key('carry_item_text'), controller: _text, maxLength: TripChecklist.maxText, decoration: const InputDecoration(labelText: 'Item'), onChanged: (_) => setState(() {})),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in CarryCategory.values)
            ChoiceChip(key: Key('carry_item_cat_${c.wire}'), label: Text(c.label), selected: _cat == c, onSelected: (_) => setState(() => _cat = c), materialTapTargetSize: MaterialTapTargetSize.padded),
        ]),
        const SizedBox(height: 8),
        DsSwitchRow(label: 'Required', subtitle: 'Off: Suggested', value: _required, divider: false, onChanged: (v) => setState(() => _required = v)),
        const SizedBox(height: 12),
        DsButton(
          key: const Key('carry_item_save'),
          label: 'Add item',
          onPressed: _text.text.trim().length < 2 ? null : () => Navigator.of(context).pop((text: _text.text.trim(), category: _cat.wire, required: _required)),
        ),
      ]);
}

/// Canvas E: review the changes and publish. Returns the note ('' = no note), null = not now.
class PublishSheet extends StatefulWidget {
  const PublishSheet({super.key, required this.view});
  final PlannerView view;
  static Future<String?> show(BuildContext context, PlannerView view) =>
      showAppSheet<String>(context, isScrollControlled: true, title: view.published ? 'Publish the changes' : 'Publish the plan', builder: (_) => PublishSheet(view: view));
  @override
  State<PublishSheet> createState() => _PublishSheetState();
}

class _PublishSheetState extends State<PublishSheet> {
  final _note = TextEditingController();
  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final changes = v.pendingChanges;
    final tell = v.published ? PlannerRules.tellLine(v.joinedCount, v.interestedCount) : 'Riders see the plan on the ride page';
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
      if (v.published) ...[
        if (changes.isEmpty) Text('No changes riders would notice.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final c in changes.take(10))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.change_circle_outlined, size: 20, color: AppTheme.accentText),
              const SizedBox(width: 8),
              Expanded(child: Text(c.text, style: AppText.body)),
            ]),
          ),
        if (changes.length > 10) Text('and ${changes.length - 10} more', style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        TextField(
          key: const Key('publish_note'),
          controller: _note,
          maxLength: PlannerLimits.changeNote,
          decoration: const InputDecoration(labelText: 'A line for riders (optional)', hintText: 'Landslide near Paderu, so we stay in Araku'),
        ),
      ] else
        Text('Riders who open the ride see the days, stops, stay areas and the carry list. Exact stay places show only to riders who are in.', style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      Text(tell, key: const Key('publish_tell'), style: AppText.label),
      const SizedBox(height: 12),
      // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
      FitRow(gap: 12, runGap: 8, children: [
        DsButton(label: 'Not now', tone: DsButtonTone.outline, onPressed: () => Navigator.of(context).pop()),
        DsButton(key: const Key('publish_go'), label: 'Publish', icon: Icons.campaign_rounded, onPressed: () => Navigator.of(context).pop(_note.text.trim())),
      ]),
    ]);
  }
}
