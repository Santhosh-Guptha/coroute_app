import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/intel_care_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../../domain/safety/advisory_alerts.dart';
import '../widgets/feature_switch.dart';
import 'package:provider/provider.dart';
import '../rider/widgets/road_ahead_settings_card.dart'; // round 7: curve warnings and road speed limits
import 'private_places_card.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart';
import '../road_cred/road_cred_widgets.dart' show rcSafetyLine;
import 'settings_screen.dart';

// v3.62 wave 6: the Set_RideSafety layout shares this State (same switches and calls).
part 'road_safety_v362.dart';

/// Round 4 Settings > "Road safety" (docs/intelligence/ROAD_AND_SAFETY_INTELLIGENCE.md):
///  * "Help make roads safer" (opt-in, off by default, stored on the server with the time);
///  * Download / Delete my contributions, with an honest note on what can be deleted;
///  * private places (round 6) and the round 7 road data card (estimated limits explained, storage, wrong limits).
/// Round 9 (docs/quality/ROUND9_SETTINGS_NOTES.md): hazard, rough road, twisty, long ride / night nudges,
/// bend and speed-limit warnings are always on (rate-limited by the warning scheduler), so their switches
/// and the break interval picker are gone; one line lists them. Rough road, twisty and nudges can be
/// muted for one ride from their card in the ride screen.
class RoadSafetyScreen extends StatefulWidget {
  const RoadSafetyScreen({super.key});

  static const String title = 'Road safety';
  static const String rowSubtitle = 'Help make roads safer, private places';
  static const String warningsAlwaysOn =
      'Always on, and each speaks only now and then: hazards, rough and twisty roads, bends, speed limits, long ride and night nudges. '
      'To quiet one for a ride, tap "Mute this ride" on its card.';
  /// v3.60.0 review: shown above the rider switches when the admin switch `advisoryAlertToggles` is on.
  static const String advisoryNote =
      'Turn off heads-ups you do not need. SOS, crash detection, check-ins, hazards, speed limits and the 2 h break reminder always stay on.';

  /// v3.60.0 review: the advisory switches (key, title, subtitle), in screen order.
  static const List<(String, String, String)> advisoryRows = [
    (AdvisoryAlerts.keyRoughRoad, 'Rough road ahead', 'Before potholes and rough stretches other riders felt.'),
    (AdvisoryAlerts.keyTwisty, 'Twisty road ahead', 'Before ghats and twisty sections on your route.'),
    (AdvisoryAlerts.keyBends, 'Sharp bend ahead', 'A short voice line and sign before sharp bends.'),
    (AdvisoryAlerts.keyLongRideNudges, 'Long ride and night nudges', 'After 4 hours of riding, and when riding late at night.'),
    (AdvisoryAlerts.keyLowerMusic, 'Lower music when speeding', "Turns other apps' music down while you are over the limit."),
  ];

  static const String consentTitle = 'Help make roads safer';
  static const String consentSubtitle = 'Share anonymous road signals from your rides. Off by default.';
  // v3.60.0 review (owner: fewer words): the privacy promise in one line, details behind "Learn more".
  static const String consentShort = 'Never your route, name, phone number or medical details. Everyone gets the warnings either way.';
  static const String consentMore =
      'The first and last 300 m of every ride are left out. A spot is shown only once 5 different riders passed. Raw signals are deleted after 90 days.';
  static const String deleteNote =
      'This removes everything from the last 90 days. Older data lives only in anonymous totals that cannot be traced to you.';

  @override
  State<RoadSafetyScreen> createState() => _RoadSafetyScreenState();
}

class _RoadSafetyScreenState extends State<RoadSafetyScreen> {
  IntelCareService? get _intel => SafetyService.hasInstance ? SafetyService.instance.intel : null;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final i = _intel;
    if (i != null) {
      i.addListener(_changed);
      i.load().then((_) => i.refreshConsent()).ignore();
    }
  }

  @override
  void dispose() {
    _intel?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _say(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

  Future<void> _consent(bool on) async {
    final i = _intel;
    if (i == null || _busy) return;
    setState(() => _busy = true);
    final ok = await i.setConsent(on);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) _say('Could not save. Check your connection and try again.');
  }

  Future<void> _export() async {
    try {
      final r = await _intel?.exportContributions();
      final rows = r is Map && r['rows'] is List ? (r['rows'] as List).length : 0;
      await Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(r)));
      _say('$rows contributions from the last 90 days copied to the clipboard.');
    } catch (_) {
      _say('Could not download. Try again later.');
    }
  }

  Future<void> _delete() async {
    final ok = await showAppDialog<bool>(
      context, // round 7: app motion (spring scale + fade, reduce-motion aware)
      builder: (c) => AlertDialog(
        title: const Text('Delete my contributions?'),
        content: const Text(RoadSafetyScreen.deleteNote),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(key: const ValueKey('road_safety_delete_confirm'), onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final msg = await _intel?.deleteContributions();
      _say(msg ?? 'Deleted.');
    } catch (_) {
      _say('Could not delete. Try again later.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _intel;
    final s = i?.settings;
    Widget sw(String key, String title, String sub, bool v, ValueChanged<bool> on) => SwitchListTile(
          key: ValueKey(key),
          contentPadding: EdgeInsets.zero,
          title: Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
          subtitle: Text(sub, style: AppText.caption),
          value: v,
          onChanged: on,
        );
    // v3.62 wave 6 (board Set_RideSafety): the new look while redesignV362 is on; the v3.61 body below is unchanged.
    if (osV362On(context)) return _buildV362(context, i, s, sw);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: dsScreenPadding,
              children: [
                DsScreenHeader(title: RoadSafetyScreen.title, onBack: () => Navigator.maybePop(context)),
                if (i == null || s == null)
                  const Padding(padding: EdgeInsets.all(24), child: Text('Road safety settings are not available right now.'))
                else ...[
                  const SizedBox(height: Space.s12),
                  DsSectionHeader(RoadSafetyScreen.consentTitle),
                  const SizedBox(height: Space.s8),
                  DsCard(
                    padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      sw('road_safety_consent', RoadSafetyScreen.consentTitle, RoadSafetyScreen.consentSubtitle, s.consentOn, _busy ? (_) {} : _consent),
                      const DsMoreText(RoadSafetyScreen.consentShort, more: RoadSafetyScreen.consentMore),
                      const SizedBox(height: Space.s8),
                      Wrap(spacing: 8, children: [
                        TextButton(key: const ValueKey('road_safety_export'), onPressed: _export, child: const Text('Download my contributions')),
                        TextButton(key: const ValueKey('road_safety_delete'), onPressed: _delete, child: const Text('Delete my contributions')),
                      ]),
                    ]),
                  ),
                  const SizedBox(height: Space.s24),
                  // 3.56 (round 6): places the rider's rides are hidden near (kept on the phone only).
                  const DsSectionHeader(PrivatePlacesCard.title),
                  const SizedBox(height: Space.s8),
                  const PrivatePlacesCard(),
                  const SizedBox(height: Space.s24),
                  // v3.64 C18: the check-in timer offered on solo rides with no destination.
                  const DsSectionHeader('Solo check-in timer'),
                  const SizedBox(height: Space.s8),
                  const DsCard(
                    padding: EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s12),
                    child: _SoloTimerChoice(),
                  ),
                  const SizedBox(height: Space.s24),
                  const DsSectionHeader('Warnings while riding'),
                  const SizedBox(height: Space.s8),
                  DsCard(
                    padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      // v3.60.0 review: rider switches for the advisory warnings once the admin switch is on.
                      if (context.featureOn(AdvisoryAlerts.flagId))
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
                  // Round 7: curve warnings, road speed limits, estimated limits, road data storage.
                  const SizedBox(height: Space.s24),
                  const DsSectionHeader(RoadAheadSettingsCard.title),
                  const SizedBox(height: Space.s8),
                  const DsCard(
                    padding: EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s8),
                    child: RoadAheadSettingsCard(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

}

/// v3.64 C18: how often a solo ride with no destination asks "Are you OK?" (offered at the ride, never forced).
class _SoloTimerChoice extends StatelessWidget {
  const _SoloTimerChoice();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService?>();
    if (s == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        'For solo rides with no destination. Miss a check-in and your emergency contact gets your last location by text. '
        'Riding along counts as a check-in.',
        style: AppText.caption.copyWith(color: AppTheme.text2),
      ),
      const SizedBox(height: Space.s8),
      Wrap(spacing: 8, children: [
        for (final m in const [30, 60, 90])
          ChoiceChip(
            key: ValueKey('solo_timer_$m'),
            label: Text('Every $m min'),
            selected: s.soloTimerCheckInMin == m,
            onSelected: (_) => s.setSoloTimerCheckInMin(m),
          ),
      ]),
    ]);
  }
}

/// v3.60.0 review: on/off for the advisory road warnings ([AdvisoryAlerts]). Shown only while the admin
/// switch `advisoryAlertToggles` is on; safety alerts have no switch here.
class RoadAdvisorySwitches extends StatelessWidget {
  const RoadAdvisorySwitches({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService?>();
    if (s == null) return const SizedBox.shrink();
    final rows = RoadSafetyScreen.advisoryRows;
    return Column(key: const ValueKey('road_safety_advisory'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(RoadSafetyScreen.advisoryNote, style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: Space.s4),
      for (var n = 0; n < rows.length; n++)
        DsSwitchRow(
          key: ValueKey('advisory_${rows[n].$1}'),
          label: rows[n].$2,
          subtitle: rows[n].$3,
          value: s.advisoryChoice(rows[n].$1),
          divider: n < rows.length - 1,
          onChanged: (v) => s.setAdvisory(rows[n].$1, v),
        ),
    ]);
  }
}
