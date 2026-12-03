import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/ride_kind.dart';
import '../../domain/trips/trip_checklist.dart';
import '../../domain/trips/trip_plan.dart';
import '../home_trips_v362/ht_widgets_v362.dart';
import 'trip_widgets.dart';

/// v3.57.7 the host builds the trip's pre-ride checklist (design board 5): start from a template or add items, and
/// mark the ones every rider must tick as Required. Riders tick their own copy (board 6).
class TripChecklistEditScreen extends StatefulWidget {
  final String tripId;
  const TripChecklistEditScreen({super.key, required this.tripId});

  static Future<void> open(BuildContext context, String tripId) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TripChecklistEditScreen(tripId: tripId), settings: RouteSettings(name: '/trip/$tripId/checklist/edit')),
      );

  @override
  State<TripChecklistEditScreen> createState() => _TripChecklistEditScreenState();
}

class _TripChecklistEditScreenState extends State<TripChecklistEditScreen> {
  late List<ChecklistItem> _items;
  final _add = TextEditingController();
  String? _error;
  bool _saving = false;
  int _seed = DateTime.now().millisecondsSinceEpoch % 100000;

  @override
  void initState() {
    super.initState();
    _items = [...?context.read<TripPlansService>().detail(widget.tripId)?.checklist];
  }

  @override
  void dispose() {
    _add.dispose();
    super.dispose();
  }

  void _useTemplate(ChecklistTemplate t) {
    setState(() {
      final have = {for (final i in _items) i.text.toLowerCase()};
      for (final i in t.items) {
        if (_items.length >= TripChecklist.maxItems) break;
        if (have.contains(i.text.toLowerCase())) continue;
        final id = _items.any((x) => x.id == i.id) ? TripChecklist.newId(_items, _seed++) : i.id;
        _items.add(ChecklistItem(id: id, text: i.text, required: i.required, auto: i.auto));
      }
      _error = null;
    });
  }

  void _addItem() {
    final text = _add.text.trim();
    final err = _items.length >= TripChecklist.maxItems ? 'A checklist has up to ${TripChecklist.maxItems} items.' : TripChecklist.textError(text, existing: _items);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _items.add(ChecklistItem(id: TripChecklist.newId(_items, _seed++), text: text));
      _add.clear();
      _error = null;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await context.read<TripPlansService>().setChecklist(widget.tripId, _items);
    if (!mounted) return;
    setState(() => _saving = false);
    if (await handleTripResult(context, r, okMessage: 'Checklist saved. Riders see it on the trip page.') && mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final required = _items.where((i) => i.required).length;
    final rideKind = context.read<TripPlansService>().detail(widget.tripId)?.summary.rideKind ?? RideKind.together;
    final recName = RideKindPolicy.defaultChecklistTemplateId(rideKind) == 'long' ? 'Long trip' : 'Day ride';
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: DsScreenHeader(title: 'Pre-ride checklist', subtitle: '${_items.length} items, $required required', onBack: () => Navigator.of(context).maybePop()),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
              Text('Start from', style: AppText.label),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final t in TripChecklist.templates)
                  ActionChip(
                    key: ValueKey('checklist_template_${t.name}'),
                    avatar: t.name == recName ? Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.brand) : null,
                    label: Text(t.name == recName && _items.isEmpty ? '${t.name} (Suggested)' : t.name),
                    onPressed: () => _useTemplate(t),
                  ),
              ]),
              const SizedBox(height: 12),
              if (_items.isEmpty)
                DsCard(
                  tinted: true,
                  padding: const EdgeInsets.all(14),
                  child: Text('Pick a template above or add your own items. Every rider ticks their own copy.', style: AppText.label.copyWith(color: AppTheme.text)),
                )
              else
                DsCard(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: _items.length,
                    onReorder: (from, to) => setState(() {
                      final x = _items.removeAt(from);
                      _items.insert(to > from ? to - 1 : to, x);
                    }),
                    itemBuilder: (_, i) {
                      final it = _items[i];
                      return Row(
                        key: ValueKey('checklist_item_${it.id}'),
                        children: [
                          ReorderableDragStartListener(
                            index: i,
                            child: Semantics(label: 'Drag to reorder ${it.text}', child: SizedBox(width: 44, height: 56, child: Icon(Icons.drag_indicator_rounded, color: AppTheme.muted))),
                          ),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(it.text, style: AppText.body),
                              if (it.auto.isNotEmpty) Text('CoRoute ticks this by itself', style: AppText.caption),
                            ]),
                          ),
                          Semantics(
                            label: '${it.text}: required',
                            toggled: it.required,
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              Switch(value: it.required, onChanged: (v) => setState(() => _items[i] = it.copyWith(required: v))),
                              Text('Required', style: AppText.caption),
                            ]),
                          ),
                          IconButton(tooltip: 'Remove ${it.text}', onPressed: () => setState(() => _items.removeAt(i)), icon: Icon(Icons.close_rounded, color: AppTheme.muted)),
                        ],
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const Key('checklist_new_item'),
                    controller: _add,
                    maxLength: TripChecklist.maxText,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _addItem(),
                    decoration: InputDecoration(labelText: 'Add an item', hintText: 'For example: Power bank', errorText: _error, counterText: ''),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(height: 52, child: FilledButton.tonal(onPressed: _addItem, child: const Text('Add'))),
              ]),
              const SizedBox(height: 8),
              Text('Hold and drag to reorder. A missing required item never stops the ride: the rider gets a reminder an hour before.', style: AppText.caption),
            ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
            child: DsButton(key: const Key('checklist_save'), label: 'Save checklist', icon: Icons.check_rounded, loading: _saving, onPressed: _saving ? null : _save),
          ),
        ]),
      ),
    );
  }
}

/// v3.57.7 a rider's own checklist for a trip (design board 6): tick items, required ones marked; items CoRoute can
/// check itself (emergency contact, Medical ID) tick on their own.
class TripChecklistScreen extends StatefulWidget {
  final String tripId;
  const TripChecklistScreen({super.key, required this.tripId});

  static Future<void> open(BuildContext context, String tripId) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TripChecklistScreen(tripId: tripId), settings: RouteSettings(name: '/trip/$tripId/checklist')),
      );

  @override
  State<TripChecklistScreen> createState() => _TripChecklistScreenState();
}

class _TripChecklistScreenState extends State<TripChecklistScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoTick());
  }

  /// Ticks what CoRoute knows is done (emergency contact set, Medical ID filled), once, if not ticked yet.
  Future<void> _autoTick() async {
    final svc = context.read<TripPlansService>();
    final d = svc.detail(widget.tripId);
    if (d == null || d.checklist.isEmpty) return;
    final auth = context.read<AuthService>();
    final auto = TripChecklist.autoTicks(
      d.checklist,
      hasContact: (auth.emergencyContact ?? '').trim().isNotEmpty,
      hasMedical: auth.bloodGroup.trim().isNotEmpty || auth.medicalNotes.trim().isNotEmpty,
    );
    final missing = {for (final id in auto) if (d.myChecks[id] != true) id: true};
    if (missing.isNotEmpty) await svc.setChecks(widget.tripId, missing);
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<TripPlansService>();
    final d = svc.detail(widget.tripId);
    final items = d?.checklist ?? const <ChecklistItem>[];
    final checks = d?.myChecks ?? const <String, bool>{};
    final r = TripChecklist.readinessOf(items, checks);
    if (htV362On(context)) return _buildV362(context, svc, d, items, checks, r);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: DsScreenHeader(title: 'Your checklist', subtitle: d?.summary.name ?? '', onBack: () => Navigator.of(context).maybePop()),
          ),
          Expanded(
            child: items.isEmpty
                ? const EmptyState(icon: Icons.checklist_rounded, title: 'No checklist yet', message: 'The host has not added one for this trip.')
                : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                    ChecklistProgressCard(readiness: r),
                    const SizedBox(height: 12),
                    DsCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        for (final it in items)
                          CheckboxListTile(
                            key: ValueKey('my_check_${it.id}'),
                            value: checks[it.id] == true,
                            onChanged: (v) => svc.setChecks(widget.tripId, {it.id: v == true}),
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(it.text, style: AppText.body.copyWith(fontWeight: it.required && checks[it.id] != true ? FontWeight.w700 : FontWeight.w400)),
                            secondary: it.required
                                ? DsChip('Required', warning: checks[it.id] != true)
                                : (it.auto.isNotEmpty ? const DsChip('Auto') : null),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Text('Emergency contact and Medical ID tick by themselves. Open required items get a reminder an hour before the start.', style: AppText.caption),
                  ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
            child: DsButton(label: 'Done', icon: Icons.check_rounded, onPressed: () => Navigator.of(context).maybePop()),
          ),
        ]),
      ),
    );
  }

  /// v3.62 wave 3 Trips_Checklist ("My pre-ride checklist"): the same items, keys, ticks and auto ticks in the new
  /// layout. No points and no patch line here: the checklist is safety-adjacent.
  Widget _buildV362(BuildContext context, TripPlansService svc, TripDetail? d, List<ChecklistItem> items, Map<String, bool> checks, ChecklistReadiness r) {
    return Scaffold(
      key: const Key('trip_checklist_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: DsScreenHeader(title: htT('v362.trips.check.title'), subtitle: d?.summary.name ?? '', onBack: () => Navigator.of(context).maybePop()),
            ),
            Expanded(
              child: items.isEmpty
                  ? const EmptyState(icon: Icons.checklist_rounded, title: 'No checklist yet', message: 'The host has not added one for this trip.')
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                      DsCard(
                        key: const Key('trip_checklist_v362_head'),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r.done} of ${r.total} checked', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text(
                            r.requiredMissing ? '${r.requiredOpen.length} required ${r.requiredOpen.length == 1 ? 'item' : 'items'} left' : htT('v362.trips.check.sub'),
                            style: AppText.caption.copyWith(color: AppTheme.text2),
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(value: r.total == 0 ? 0 : r.done / r.total, minHeight: 8, backgroundColor: AppTheme.tint, color: AppTheme.accent),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 12),
                      for (final it in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: DsCard(
                            padding: EdgeInsets.zero,
                            child: CheckboxListTile(
                              key: ValueKey('my_check_${it.id}'),
                              value: checks[it.id] == true,
                              onChanged: (v) => svc.setChecks(widget.tripId, {it.id: v == true}),
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(it.text, style: AppText.body.copyWith(fontWeight: it.required && checks[it.id] != true ? FontWeight.w700 : FontWeight.w400)),
                              secondary: it.required ? DsChip('Required', warning: checks[it.id] != true) : (it.auto.isNotEmpty ? const DsChip('Auto') : null),
                            ),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text('Emergency contact and Medical ID tick by themselves. Open required items get a reminder an hour before the start.', style: AppText.caption),
                    ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: DsButton(key: const Key('trip_checklist_done'), label: 'Done', icon: Icons.check_rounded, onPressed: () => Navigator.of(context).maybePop()),
            ),
          ]),
        ),
      ),
    );
  }
}

/// "4/6 · Almost ready · 1 required item left" with a ring.
class ChecklistProgressCard extends StatelessWidget {
  final ChecklistReadiness readiness;
  final VoidCallback? onTap;
  const ChecklistProgressCard({super.key, required this.readiness, this.onTap});

  @override
  Widget build(BuildContext context) {
    final r = readiness;
    final frac = r.total == 0 ? 0.0 : r.done / r.total;
    final title = r.ready ? 'Ready to ride' : (r.requiredMissing ? 'Almost ready' : 'Required items done');
    final sub = r.requiredMissing ? '${r.requiredOpen.length} required item${r.requiredOpen.length == 1 ? '' : 's'} left' : '${r.done} of ${r.total} ticked';
    return DsCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      semanticsLabel: '$title. ${r.done} of ${r.total} done. $sub${onTap == null ? '' : '. Open your checklist'}',
      child: Row(children: [
        SizedBox(
          width: 64,
          height: 64,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(child: CircularProgressIndicator(value: frac, strokeWidth: 7, backgroundColor: AppTheme.soft, color: r.ready ? AppTheme.success : AppTheme.primary)),
            Text('${r.done}/${r.total}', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            Text(sub, style: AppText.label.copyWith(color: r.requiredMissing ? AppTheme.sos : AppTheme.text2)),
          ]),
        ),
        if (onTap != null) Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
      ]),
    );
  }
}

/// The host's readiness card on the trip page: "3 of 5 riders ready", who misses a required item.
class TripReadinessCard extends StatelessWidget {
  final TripDetail detail;
  final VoidCallback onEdit;
  const TripReadinessCard({super.key, required this.detail, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final going = [for (final r in detail.riders) if (r.rsvp == TripRsvp.going) r];
    final withReady = [for (final r in going) if (r.ready != null) r];
    final ready = withReady.where((r) => r.ready!.ready || !r.ready!.requiredMissing).length;
    final missing = [for (final r in withReady) if (r.ready!.requiredMissing) r];
    final items = detail.checklist;
    final req = items.where((i) => i.required).length;
    return DsCard(
      key: const Key('trip_readiness'),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Ready to ride?', style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
          if (items.isNotEmpty) Text('$ready of ${going.length} riders ready', style: AppText.label),
        ]),
        if (items.isEmpty) ...[
          const SizedBox(height: 6),
          Text('Add a pre-ride checklist: helmet, papers, fuel. Mark what everyone must tick.', style: AppText.label),
        ] else ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(value: going.isEmpty ? 0 : ready / going.length, minHeight: 10, backgroundColor: AppTheme.soft, color: AppTheme.primary),
          ),
          for (final r in missing.take(3))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.error_outline_rounded, size: 20, color: AppTheme.sos),
                const SizedBox(width: 8),
                Expanded(child: Text("${r.firstName} hasn't ticked ${r.ready!.requiredOpen.first} (required)", style: AppText.label.copyWith(color: AppTheme.text))),
              ]),
            ),
        ],
        TextButton(
          key: const Key('trip_checklist_edit'),
          onPressed: onEdit,
          style: TextButton.styleFrom(minimumSize: const Size(0, 44), padding: EdgeInsets.zero),
          child: Text(items.isEmpty ? 'Add a checklist' : 'Edit checklist (${items.length} items, $req required)'),
        ),
      ]),
    );
  }
}
