part of 'road_safety_screen.dart';

// v3.62 wave 6 Set_RideSafety (switch `redesignV362`): look only. The same switches with the same keys, values and
// callbacks as the v3.61 screen ([_consent], [_export], [_delete], [_SoloTimerChoice], [RoadAdvisorySwitches] only
// while `advisoryAlertToggles` is on, [PrivatePlacesCard], [RoadAheadSettingsCard]); only the consent switch toggles
// (no whole-row taps, no bulk off, no reset). The always-on list is the one Settings shows, word for word.
extension _RoadSafetyV362 on _RoadSafetyScreenState {
  Widget _buildV362(BuildContext context, IntelCareService? i, IntelSettings? s, Widget Function(String, String, String, bool, ValueChanged<bool>) sw) {
    final advisory = context.featureOn(AdvisoryAlerts.flagId);
    Widget section(String title, Widget child, {EdgeInsets padding = const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s12), bool card = true}) => Padding(
          padding: const EdgeInsets.only(top: Space.s24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: DsSectionHeader(title)),
            const SizedBox(height: Space.s8),
            if (card) DsCard(padding: padding, child: child) else child,
          ]),
        );
    return Scaffold(
      key: const Key('road_safety_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: ListView(
            padding: dsScreenPadding,
            children: [
              DsScreenHeader(title: RoadSafetyScreen.title, onBack: () => Navigator.maybePop(context)),
              const SizedBox(height: Space.s12),
              OsHero(kicker: osT('v362.set.rideSafety.kicker'), title: osT('v362.set.rideSafety.title'), sub: RoadSafetyScreen.rowSubtitle, icon: Icons.add_road_rounded),
              // What never switches off, first: the same list as Settings' "Safety is always on".
              section(
                SettingsScreen.alwaysOnTitle,
                Column(key: const ValueKey('road_safety_v362_always_on'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(SettingsScreen.quickControlsNote, style: AppText.caption),
                  const SizedBox(height: Space.s8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final (icon, label) in SettingsScreen.alwaysOnWith(advisoryToggles: advisory))
                      InfoPill(icon: icon, text: label, color: AppTheme.accentText, background: AppTheme.tint),
                  ]),
                ]),
              ),
              if (i == null || s == null)
                const Padding(padding: EdgeInsets.all(24), child: Text('Road safety settings are not available right now.'))
              else ...[
                section(
                  RoadSafetyScreen.consentTitle,
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    sw('road_safety_consent', RoadSafetyScreen.consentTitle, RoadSafetyScreen.consentSubtitle, s.consentOn, _busy ? (_) {} : _consent),
                    const DsMoreText(RoadSafetyScreen.consentShort, more: RoadSafetyScreen.consentMore),
                    const SizedBox(height: Space.s8),
                    Wrap(spacing: 8, children: [
                      TextButton(key: const ValueKey('road_safety_export'), onPressed: _export, child: const Text('Download my contributions')),
                      TextButton(key: const ValueKey('road_safety_delete'), onPressed: _delete, child: const Text('Delete my contributions')),
                    ]),
                  ]),
                  padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s8),
                ),
                section('Solo check-in timer', const _SoloTimerChoice()),
                section(
                  'Warnings while riding',
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (advisory)
                      const RoadAdvisorySwitches()
                    else
                      Text(RoadSafetyScreen.warningsAlwaysOn, key: const ValueKey('road_safety_always_on'), style: AppText.caption.copyWith(color: AppTheme.text2)),
                    if (kDebugMode)
                      ListTile(
                        key: const ValueKey('road_safety_debug_interval'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('QA: short break interval'),
                        subtitle: Text(s.debugBreakMin == 0 ? 'Off' : '${s.debugBreakMin} min (debug builds only)'),
                        trailing: DropdownButton<int>(
                          value: s.debugBreakMin,
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('Off')),
                            DropdownMenuItem(value: 2, child: Text('2 min')),
                            DropdownMenuItem(value: 5, child: Text('5 min')),
                          ],
                          onChanged: (v) => i.update((x) => x.debugBreakMin = v ?? 0),
                        ),
                      ),
                  ]),
                ),
                section(PrivatePlacesCard.title, const PrivatePlacesCard(), card: false),
                section(RoadAheadSettingsCard.title, const RoadAheadSettingsCard(), padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s8)),
                const SizedBox(height: Space.s16),
                // The safety promise of the Road cred boards (no points here; this is a fact about the score).
                if (osCredOn(context)) Text(rcSafetyLine, textAlign: TextAlign.center, style: AppText.caption),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
