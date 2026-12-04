import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/riding_privacy.dart';
import '../onboarding_settings_v362/profile_privacy_v362_screen.dart';
import 'road_cred_widgets.dart';

/// Plain line under each audience (board Rew_Customise).
String audienceSub(RidingAudience a) => switch (a) {
      RidingAudience.everyone => 'Any CoRoute rider',
      RidingAudience.club => 'Default · your clubs',
      RidingAudience.friends => 'Riders you added',
      RidingAudience.me => 'Nobody else',
    };

/// The item names on the boards.
String ridingItemLabel(RidingItem i) => switch (i) {
      RidingItem.level => 'Level',
      RidingItem.roadPoints => 'Road points',
      RidingItem.badges => 'Patches and badges',
      RidingItem.awards => 'Awards and achievements',
      RidingItem.rideStats => 'Ride stats',
    };

/// Saves a privacy setting with the service's optimistic write (rolled back when refused) and an Undo.
Future<void> rcSavePrivacy(BuildContext context, RidingPrivacy next) async {
  final rc = context.read<RoadCredService>();
  final before = rc.summary?.privacy ?? RidingPrivacy.defaults;
  if (before == next) return;
  final ok = await rc.setPrivacy(next);
  if (!context.mounted) return;
  if (!ok) {
    showAppToast(context, rcT('v362.rc.notSaved'), error: true);
    return;
  }
  showAppToast(context, rcT('v362.privacy.saved'), actionLabel: rcT('v362.rev.undo'), onAction: () => rc.setPrivacy(before));
}

/// v3.62 "Who sees my riding" (board Rew_Customise): one audience per item, a preview of what a club member sees,
/// Reset all and Save. Only with `roadCred` and `ridingPrivacy` on.
class RewCustomiseSheet extends StatefulWidget {
  const RewCustomiseSheet({super.key});

  // v3.62 "Who sees what" (owner, 4 Dec 2026): every "Who sees my riding" button now opens the one privacy screen
  // (level and Road points are public there; patches are a friends switch). The sheet below is kept for older builds'
  // tests only and is no longer opened.
  static Future<void> show(BuildContext context) => ProfilePrivacyV362Screen.open(context);

  @override
  State<RewCustomiseSheet> createState() => _RewCustomiseSheetState();
}

class _RewCustomiseSheetState extends State<RewCustomiseSheet> {
  late RidingPrivacy _draft = context.read<RoadCredService>().summary?.privacy ?? RidingPrivacy.defaults;
  RidingItem? _open;

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService>();
    final s = rc.summary;
    const clubViewer = RidingViewer(sharesClub: true);
    bool clubSees(RidingItem i) => RidingPrivacy.canSee(_draft.of(i), clubViewer);
    return SingleChildScrollView(
      key: const Key('rew_customise'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RcVoice(title: rcT('v362.privacy.title'), sub: rcT('v362.privacy.pick')),
          const SizedBox(height: Space.s12),
          if (!rc.privacyEnabled)
            Text(rcT('v362.privacy.off'), style: AppText.label)
          else ...[
            DsCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(children: [
                for (final i in RidingItem.values) ...[
                  if (i != RidingItem.level) Divider(height: 1, color: AppTheme.border),
                  RcRow(
                    key: Key('rew_privacy_${i.wire}'),
                    title: ridingItemLabel(i),
                    sub: i == RidingItem.rideStats ? 'km, rides, led or swept' : null,
                    semanticsLabel: 'Who sees my ${ridingItemLabel(i).toLowerCase()}: ${_draft.of(i).label}',
                    trailing: Text(_draft.of(i).label, style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                    onTap: () => setState(() => _open = _open == i ? null : i),
                  ),
                  if (_open == i)
                    Semantics(
                      container: true,
                      label: 'Who sees my ${ridingItemLabel(i).toLowerCase()}',
                      child: RadioGroup<RidingAudience>(
                        groupValue: _draft.of(i),
                        onChanged: (a) => setState(() => _draft = _draft.copyWith(i, a ?? RidingAudience.fallback)),
                        child: Column(children: [
                          for (final a in RidingAudience.values)
                            RadioListTile<RidingAudience>(
                              key: Key('rew_privacy_${i.wire}_${a.wire}'),
                              value: a,
                              title: Text(a.label),
                              subtitle: Text(audienceSub(a)),
                              contentPadding: EdgeInsets.zero,
                            ),
                        ]),
                      ),
                    ),
                ],
              ]),
            ),
            const SizedBox(height: Space.s12),
            Semantics(
              container: true,
              label: 'Preview as a club member',
              child: DsCard(
                key: const Key('rew_privacy_preview'),
                tinted: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rcT('v362.privacy.preview'), style: AppText.overline),
                  const SizedBox(height: 6),
                  if (clubSees(RidingItem.level) && s != null) Text(s.level.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)) else const HiddenByRider(what: 'Level'),
                  const SizedBox(height: 4),
                  if (clubSees(RidingItem.roadPoints) && s != null) Text('${s.roadPoints} RP', style: AppText.label) else const HiddenByRider(what: 'Road points'),
                  const SizedBox(height: 4),
                  if (clubSees(RidingItem.badges) && s != null) Text('${s.earnedBadges.length} patches', style: AppText.label) else const HiddenByRider(what: 'Patches'),
                  const SizedBox(height: 4),
                  if (clubSees(RidingItem.rideStats) && s != null) Text('${s.counters.km} km · ${s.counters.rides} rides', style: AppText.label) else const HiddenByRider(what: 'Ride stats'),
                ]),
              ),
            ),
            const SizedBox(height: Space.s8),
            Text(rcT('v362.privacy.note'), style: AppText.caption),
            const SizedBox(height: Space.s16),
            Row(children: [
              Expanded(
                child: DsButton(
                  key: const Key('rew_privacy_reset'),
                  label: rcT('v362.privacy.reset'),
                  tone: DsButtonTone.outline,
                  height: 52,
                  onPressed: () => setState(() => _draft = RidingPrivacy.defaults),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: DsButton(
                  key: const Key('rew_privacy_save'),
                  label: rcT('v362.privacy.save'),
                  height: 52,
                  onPressed: () async {
                    final next = _draft;
                    Navigator.maybePop(context);
                    await rcSavePrivacy(context, next);
                  },
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// v3.62 "Who sees my riding" rows for Settings › Privacy (board Set_Privacy): each item with its audience; a tap
/// picks a new one and saves at once (optimistic, Undo). Shown only with `roadCred` and `ridingPrivacy` on.
class RidingPrivacyRows extends StatefulWidget {
  const RidingPrivacyRows({super.key});

  @override
  State<RidingPrivacyRows> createState() => _RidingPrivacyRowsState();
}

class _RidingPrivacyRowsState extends State<RidingPrivacyRows> {
  bool _asked = false;

  Future<void> _pick(BuildContext context, RidingItem i, RidingPrivacy p) async {
    final a = await showAppSheet<RidingAudience>(
      context,
      title: 'Who sees my ${ridingItemLabel(i).toLowerCase()}',
      builder: (ctx) => RadioGroup<RidingAudience>(
        groupValue: p.of(i),
        onChanged: (a) => Navigator.pop(ctx, a),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final a in RidingAudience.values)
            RadioListTile<RidingAudience>(key: Key('set_privacy_${i.wire}_${a.wire}'), value: a, title: Text(a.label), subtitle: Text(audienceSub(a))),
        ]),
      ),
    );
    if (a == null || !context.mounted) return;
    await rcSavePrivacy(context, p.copyWith(i, a));
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RoadCredService?>();
    if (rc == null || !rc.privacyEnabled) return const SizedBox.shrink();
    if (!_asked && rc.summary == null) {
      _asked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => rc.refresh());
    }
    final p = rc.summary?.privacy ?? RidingPrivacy.defaults;
    return Column(
      key: const Key('set_privacy_riding'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Space.s24),
        // v3.62 both sides flexible: at large text the default note wraps under its own column.
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: DsSectionHeader(rcT('v362.privacy.title'))),
          const SizedBox(width: Space.s8),
          Flexible(child: Text('Default: Club members', textAlign: TextAlign.end, style: AppText.caption)),
        ]),
        const SizedBox(height: Space.s8),
        DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            for (final i in RidingItem.values)
              RcRow(
                key: Key('set_privacy_${i.wire}'),
                title: ridingItemLabel(i),
                semanticsLabel: 'Who sees my ${ridingItemLabel(i).toLowerCase()}: ${p.of(i).label}',
                trailing: Text(p.of(i).label, style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                onTap: () => _pick(context, i, p),
              ),
          ]),
        ),
        const SizedBox(height: Space.s8),
        Text(rcT('v362.privacy.lockNote'), style: AppText.caption),
      ],
    );
  }
}
