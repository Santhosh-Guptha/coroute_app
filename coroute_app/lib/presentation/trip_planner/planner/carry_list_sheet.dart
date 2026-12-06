import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart' hide StopKind;
import '../../../data/services/api_client.dart';
import '../../../data/services/trip_planner_service.dart';
import '../../../domain/trip_planner/trip_planner_models.dart';
import '../../../domain/trip_planner/trip_planner_rules.dart';
import '../../../domain/trips/trip_checklist.dart';
import 'planner_widgets.dart';

// v3.62 trip planner, rider side (canvas B "Rider ticks the carry list"): the host's list by category with Required /
// Suggested, my ticks (saved at once; they wait offline and are sent later). Required means "please bring": it never
// blocks the start. Reused by club rides and operator trips: CarryListSheet.show(context, owner: ..., view: ...).

class CarryListSheet extends StatefulWidget {
  const CarryListSheet({super.key, required this.owner, required this.view, this.service, this.onChanged});
  final PlannerOwner owner;
  final PlannerView view;

  /// Tests pass a service; the app uses TripPlannerService.of(ApiClient).
  final TripPlannerService? service;
  final ValueChanged<Map<String, bool>>? onChanged;

  /// Opens the carry list as a tall sheet. Returns my ticks when closed.
  static Future<Map<String, bool>?> show(BuildContext context, {required PlannerOwner owner, required PlannerView view, TripPlannerService? service}) =>
      showAppSheet<Map<String, bool>>(
        context,
        isScrollControlled: true,
        builder: (_) => CarryListSheet(owner: owner, view: view, service: service),
      );

  @override
  State<CarryListSheet> createState() => _CarryListSheetState();
}

class _CarryListSheetState extends State<CarryListSheet> {
  late Map<String, bool> _checks = {...widget.view.myChecks};
  String? _note;

  TripPlannerService? get _svc {
    if (widget.service != null) return widget.service;
    try {
      return TripPlannerService.of(context.read<ApiClient>());
    } catch (_) {
      return null;
    }
  }

  Future<void> _tick(ChecklistItem i, bool on) async {
    final before = {..._checks};
    setState(() {
      _checks = {..._checks, i.id: on};
      _checks.removeWhere((_, v) => !v);
      _note = null;
    });
    widget.onChanged?.call(_checks);
    final svc = _svc;
    if (svc == null) return;
    final r = await svc.setChecks(widget.owner, {for (final c in widget.view.carry) c.id: _checks[c.id] == true});
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _checks = before;
        _note = r.error;
      });
    } else if (r.queued) {
      setState(() => _note = 'Saved on this phone. It is sent when you have signal.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final carry = widget.view.carry;
    final ready = PlannerRules.readiness(carry, _checks);
    final title = widget.view.title;
    return PlannerLayout(builder: (context, bold) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title.isNotEmpty) Text(title.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.overline.copyWith(color: AppTheme.accentText)),
            Semantics(header: true, child: Text('My carry list', style: AppText.headline.copyWith(fontSize: bold ? 24 : 20))),
            const SizedBox(height: 4),
            Text(ready.label, key: const Key('carry_ready_line'), style: AppText.body.copyWith(color: AppTheme.text2)),
            if (ready.requiredOpen.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: PlannerNote(icon: Icons.backpack_outlined, title: 'Still to pack', text: ready.requiredOpen.take(6).join(', '), warning: true),
              ),
            if (_note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_note!, style: AppText.caption.copyWith(color: AppTheme.text2))),
          ]),
        ),
        Flexible(
          child: carry.isEmpty
              ? Padding(padding: const EdgeInsets.all(20), child: Text('The host has not made a carry list yet.', style: AppText.body.copyWith(color: AppTheme.text2)))
              : ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 20), children: [
                  for (final (cat, items) in PlannerRules.byCategory(carry)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                      child: Semantics(header: true, child: Text(cat.label, style: AppText.label.copyWith(color: AppTheme.text2))),
                    ),
                    for (final i in items) _row(i),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                    child: Text('Required means "please bring". It never stops the ride from starting.', style: AppText.caption.copyWith(color: AppTheme.text2)),
                  ),
                ]),
        ),
      ]);
    });
  }

  Widget _row(ChecklistItem i) {
    final on = _checks[i.id] == true;
    return CheckboxListTile(
      key: Key('carry_${i.id}'),
      value: on,
      onChanged: (v) => _tick(i, v == true),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(i.text, style: AppText.body),
      subtitle: Text(
        [i.required ? 'Required' : 'Suggested', if (i.auto == 'contact') 'CoRoute can check this in Safety', if (i.auto == 'medical') 'Your Medical ID stays on your phone'].join(' · '),
        style: AppText.caption.copyWith(color: i.required ? AppTheme.accentText : AppTheme.text2),
      ),
    );
  }
}
