// v3.62 wave 5 boards After_Journey and After_Customise: the journey page's own v3.62 parts, under the journey
// summary of the ride report while `redesignV362` is on (the summary itself, the crew, stops, replay and expenses
// screens are unchanged).
//
//  * "Patches and Road points" (switch `roadCred`): this ride's points from the ledger and "See your points"
//    (After_Rewards). Nothing is earned for speed or for rating.
//  * "Make it yours": show, hide and order the page's sections, kept on this phone; the card style uses the looks the
//    rider unlocked (RoadCredService.equip). The safety recap always stays on the page.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/places/reviews_after_v362.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../road_cred/road_cred_widgets.dart';
import 'after_rewards_v362.dart';
import 'rev_kit_v362.dart';

/// The v3.62 sections of the journey page, in the rider's order, then "Make it yours".
class JourneyExtrasV362 extends StatefulWidget {
  const JourneyExtrasV362({super.key, required this.rideId, required this.rideName, required this.details});
  final String rideId;
  final String rideName;

  /// The report's existing detail cards ("Ride details"), unchanged.
  final Widget details;

  @override
  State<JourneyExtrasV362> createState() => _JourneyExtrasV362State();
}

class _JourneyExtrasV362State extends State<JourneyExtrasV362> {
  JourneyPrefsV362 _prefs = JourneyPrefsV362.defaults;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPrefs());
  }

  Future<void> _loadPrefs() async {
    try {
      final p = JourneyPrefsV362.decode((await SharedPreferences.getInstance()).getString(JourneyPrefsV362.prefsKey));
      if (mounted) setState(() => _prefs = p);
    } catch (_) {}
  }

  Future<void> _customise() async {
    final next = await showJourneyCustomiseV362(context, _prefs);
    if (next == null || !mounted) return;
    setState(() => _prefs = next);
    try {
      await (await SharedPreferences.getInstance()).setString(JourneyPrefsV362.prefsKey, next.encode());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cred = context.revCred;
    return Column(
      key: const Key('journey_extras_v362'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in _prefs.shown)
          switch (s) {
            JourneySectionV362.rewards =>
              cred && widget.rideId.isNotEmpty ? RideRpStripV362(rideId: widget.rideId, rideName: widget.rideName) : const SizedBox.shrink(),
            JourneySectionV362.details => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [const JourneyHeaderV362('Ride details'), widget.details],
            ),
          },
        const SizedBox(height: Space.s12),
        TextButton.icon(
          key: const Key('journey_customise'),
          onPressed: _customise,
          icon: const Icon(Icons.tune_rounded),
          label: Text(revT('v362.after.custom.title')),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ],
    );
  }
}

class JourneyHeaderV362 extends StatelessWidget {
  const JourneyHeaderV362(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.s16, bottom: Space.s8),
    child: Semantics(
      header: true,
      child: Text(text, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
    ),
  );
}

/// "Patches and Road points": this ride's total from the ledger, and "See your points".
class RideRpStripV362 extends StatefulWidget {
  const RideRpStripV362({super.key, required this.rideId, this.rideName = ''});
  final String rideId;
  final String rideName;

  @override
  State<RideRpStripV362> createState() => _RideRpStripV362State();
}

class _RideRpStripV362State extends State<RideRpStripV362> {
  int? _total;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final rc = context.read<RoadCredService?>();
    if (rc == null || !rc.enabled) return;
    final page = await rc.history();
    final g = rideGroupOf(page.groups, widget.rideId);
    if (mounted && g != null) setState(() => _total = g.total);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      JourneyHeaderV362(JourneySectionV362.rewards.label),
      DsCard(
        key: const Key('journey_rp_strip'),
        padding: const EdgeInsets.fromLTRB(Space.s16, Space.s8, Space.s8, Space.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: Space.s12,
              runSpacing: Space.s4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_total != null) RpChip(points: _total!),
                Text(
                  _total == null ? revT('v362.after.rewards.none') : revT('v362.after.rewards.sub'),
                  style: AppText.body.copyWith(color: AppTheme.text2),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const Key('journey_see_points'),
                onPressed: () => AfterRewardsScreenV362.open(context, rideId: widget.rideId, rideName: widget.rideName),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(revT('v362.after.rewards.see')),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: Space.s4),
        child: Text(rcSafetyLine, style: AppText.caption.copyWith(color: AppTheme.text2)),
      ),
    ],
  );
}

/// After_Customise. Returns the new prefs, or null when closed without "Done".
Future<JourneyPrefsV362?> showJourneyCustomiseV362(BuildContext context, JourneyPrefsV362 prefs) =>
    showAppSheet<JourneyPrefsV362>(context, isScrollControlled: true, builder: (_) => JourneyCustomiseSheetV362(initial: prefs));

class JourneyCustomiseSheetV362 extends StatefulWidget {
  const JourneyCustomiseSheetV362({super.key, required this.initial});
  final JourneyPrefsV362 initial;

  @override
  State<JourneyCustomiseSheetV362> createState() => _JourneyCustomiseSheetV362State();
}

class _JourneyCustomiseSheetV362State extends State<JourneyCustomiseSheetV362> {
  late JourneyPrefsV362 _p = widget.initial;

  @override
  Widget build(BuildContext context) {
    final cred = context.revCred;
    RoadCredService? rc;
    try {
      rc = cred ? context.watch<RoadCredService?>() : null;
    } catch (_) {
      rc = null;
    }
    final summary = rc?.summary;
    final cards = [
      for (final u in summary?.unlocks ?? const <RoadUnlock>[])
        if (u.kind == UnlockKind.shareCard && u.unlocked) u,
    ];
    final worn = summary?.equipped.wornId(UnlockKind.shareCard);
    return SingleChildScrollView(
      key: const Key('journey_customise_sheet'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RevHeading(revT('v362.after.custom.title'), sub: revT('v362.after.custom.sub')),
          const SizedBox(height: Space.s12),
          DsListRow(icon: Icons.map_outlined, label: 'Map and stats', value: 'Always shown', divider: true),
          for (final s in _p.order)
            Row(
              children: [
                Expanded(
                  child: SwitchListTile(
                    key: ValueKey('journey_section_${s.name}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.label),
                    value: !_p.hidden.contains(s),
                    onChanged: (_) => setState(() => _p = _p.toggle(s)),
                  ),
                ),
                IconButton(
                  tooltip: 'Move ${s.label} up',
                  onPressed: _p.order.first == s ? null : () => setState(() => _p = _p.move(s, -1)),
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
                IconButton(
                  tooltip: 'Move ${s.label} down',
                  onPressed: _p.order.last == s ? null : () => setState(() => _p = _p.move(s, 1)),
                  icon: const Icon(Icons.arrow_downward_rounded),
                ),
              ],
            ),
          Text(
            revT('v362.after.custom.safety'),
            key: const Key('journey_custom_safety'),
            style: AppText.caption.copyWith(color: AppTheme.text2),
          ),
          if (cards.length > 1 && rc != null) ...[
            const SizedBox(height: Space.s12),
            Text(
              'Card style',
              style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text),
            ),
            Wrap(
              spacing: Space.s8,
              runSpacing: Space.s4,
              children: [
                for (final u in cards)
                  ChoiceChip(
                    key: ValueKey('journey_card_${u.id}'),
                    label: Text(u.name),
                    selected: worn == u.id,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) => rc!.equip(UnlockKind.shareCard, u.id),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Space.s16),
          FitRow(
            gap: Space.s12,
            children: [
              DsButton(
                key: const Key('journey_custom_reset'),
                label: revT('v362.after.custom.reset'),
                tone: DsButtonTone.outline,
                onPressed: _p.isDefault ? null : () => setState(() => _p = JourneyPrefsV362.defaults),
              ),
              DsButton(key: const Key('journey_custom_done'), label: 'Done', onPressed: () => Navigator.of(context).pop(_p)),
            ],
          ),
        ],
      ),
    );
  }
}
