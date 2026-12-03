import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/road_cred_models.dart';
import 'rew_customise_sheet.dart';
import 'road_cred_widgets.dart';

/// Pins or unpins a patch with the optimistic service write; "Three are pinned" when full, Undo after a change.
Future<void> rcTogglePin(BuildContext context, RiderBadge b) async {
  final rc = context.read<RoadCredService>();
  final wasPinned = rc.summary?.pinnedIds.contains(b.id) ?? false;
  final r = await rc.togglePin(b.id);
  if (!context.mounted) return;
  if (r.full) {
    showAppToast(context, rcT('v362.rc.pins.full'));
    return;
  }
  if (r.refused) return;
  final now = rc.summary?.pinnedIds.contains(b.id) ?? false;
  if (now == wasPinned) {
    showAppToast(context, rcT('v362.rc.notSaved'), error: true);
    return;
  }
  showAppToast(
    context,
    now ? rcT('v362.rc.pins.pinned', {'name': b.displayName}) : rcT('v362.rc.pins.unpinned', {'name': b.displayName}),
    actionLabel: rcT('v362.rev.undo'),
    onAction: () => rc.togglePin(b.id),
  );
}

enum _WallFilter { all, earned, progress, locked }

/// v3.62 the patch wall (board Rew_Patches, and the "Patches earned" view of Profile_Badges): every patch by state,
/// unearned Epic and Legendary ones as "???", and a pin mode ("Pick patches for my profile", up to 3).
class RewPatchesScreen extends StatefulWidget {
  const RewPatchesScreen({super.key, this.pickMode = false});
  final bool pickMode;

  static Future<void> open(BuildContext context, {bool pickMode = false}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewPatchesScreen(pickMode: pickMode)));

  @override
  State<RewPatchesScreen> createState() => _RewPatchesScreenState();
}

class _RewPatchesScreenState extends State<RewPatchesScreen> {
  _WallFilter _f = _WallFilter.all;
  late bool _pick = widget.pickMode;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await context.read<RoadCredService>().refresh();
    if (mounted) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RoadCredService>().summary;
    final badges = s?.badges ?? const <RiderBadge>[];
    final earned = badges.where((b) => b.earned).length;
    final progress = badges.where((b) => b.state == BadgeState.progress).length;
    final locked = badges.length - earned - progress;
    final shown = [
      for (final b in badges)
        if (_f == _WallFilter.all ||
            (_f == _WallFilter.earned && b.earned) ||
            (_f == _WallFilter.progress && b.state == BadgeState.progress) ||
            (_f == _WallFilter.locked && b.state == BadgeState.locked))
          b,
    ];
    String label(_WallFilter f) => switch (f) {
          _WallFilter.all => 'All ${badges.length}',
          _WallFilter.earned => 'Earned',
          _WallFilter.progress => 'In progress',
          _WallFilter.locked => 'Locked',
        };
    return RcPage(
      title: rcT('v362.rc.patches.screen'),
      onRefresh: _load,
      bottom: s == null
          ? null
          : DsButton(
              key: const Key('rew_patches_pick'),
              label: _pick ? rcT('v362.rc.patches.donePicking') : rcT('v362.rc.patches.pick'),
              icon: _pick ? Icons.check_rounded : Icons.push_pin_outlined,
              height: 52,
              onPressed: () => setState(() => _pick = !_pick),
            ),
      children: [
        if (s == null && !_done)
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else ...[
          RcVoice(title: rcT('v362.rc.patches.title'), sub: '$earned sewn on · $progress in the works · $locked still on the road'),
          const SizedBox(height: Space.s12),
          RcFilter<_WallFilter>(values: _WallFilter.values, selected: _f, label: label, onChanged: (f) => setState(() => _f = f), semanticsLabel: 'Filter patches'),
          const SizedBox(height: Space.s12),
          if (_pick)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s12),
              child: DsCard(
                tinted: true,
                key: const Key('rew_patches_pin_count'),
                child: Text('Pinned patches · ${s.pinnedIds.length} of ${BadgePins.maxPins}. Tap an earned patch to pin or unpin it.', style: AppText.label),
              ),
            ),
          if (shown.isEmpty)
            RcEmpty(icon: Icons.military_tech_outlined, title: rcT('v362.rc.patches.empty.title'), message: rcT('v362.rc.patches.empty.sub'))
          else
            PatchGrid(
              badges: shown,
              selected: _pick ? s.pinnedIds.toSet() : const {},
              onTap: (b) => _pick && b.earned ? rcTogglePin(context, b) : RewPatchDetailSheet.show(context, b),
            ),
          const SizedBox(height: Space.s12),
          Text(rcT('v362.rc.patches.sub'), style: AppText.caption),
        ],
      ],
    );
  }
}

/// v3.62 the patch vault (board Rew_Unlocks): every patch by tier, mystery patches as hints, and the looks unlocked
/// by levels and patches (share cards, stamp inks, cockpit themes, profile frames), worn with one tap.
class RewUnlocksScreen extends StatefulWidget {
  const RewUnlocksScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewUnlocksScreen()));

  @override
  State<RewUnlocksScreen> createState() => _RewUnlocksScreenState();
}

class _RewUnlocksScreenState extends State<RewUnlocksScreen> {
  BadgeTier? _tier;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await context.read<RoadCredService>().refresh();
    if (mounted) setState(() => _done = true);
  }

  Future<void> _wear(RoadUnlock u) async {
    final rc = context.read<RoadCredService>();
    final ok = await rc.equip(u.kind, u.id);
    if (!mounted) return;
    showAppToast(context, ok ? rcT('v362.rc.looks.worn', {'name': u.name}) : rcT('v362.rc.notSaved'), error: !ok);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RoadCredService>().summary;
    final badges = s?.badges ?? const <RiderBadge>[];
    final found = badges.where((b) => b.earned).length;
    final shown = [for (final b in badges) if (_tier == null || b.tier == _tier) b];
    final closest = badges.where((b) => !b.earned && b.state == BadgeState.progress).fold<RiderBadge?>(null, (a, b) => a == null || b.progressFraction > a.progressFraction ? b : a);
    return RcPage(
      title: rcT('v362.rc.vault.screen'),
      onRefresh: _load,
      children: [
        if (s == null && !_done)
          const RcLoading()
        else if (s == null)
          RcError(onRetry: _load)
        else ...[
          RcVoice(title: rcT('v362.rc.vault.title'), sub: rcT('v362.rc.vault.sub')),
          const SizedBox(height: Space.s8),
          Text('$found of ${badges.length} found · ${badges.length - found} waiting', key: const Key('rew_vault_count'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: Space.s12),
          RcFilter<BadgeTier?>(
            values: const [null, ...BadgeTier.values],
            selected: _tier,
            label: (t) => t?.label ?? 'All',
            onChanged: (t) => setState(() => _tier = t),
            semanticsLabel: 'Patch tier',
          ),
          const SizedBox(height: Space.s12),
          if (shown.isEmpty)
            RcEmpty(icon: Icons.military_tech_outlined, title: rcT('v362.rc.patches.empty.title'))
          else
            PatchGrid(badges: shown, onTap: (b) => RewPatchDetailSheet.show(context, b)),
          const SizedBox(height: Space.s12),
          DsCard(
            warning: true,
            child: Text('Legendary patches: stitched in gold thread, with a shine. ${rcT('v362.rc.reveal.sub')}', style: AppText.label),
          ),
          if (closest != null) ...[
            const SizedBox(height: Space.s8),
            Text('Closest surprise: ${closest.hint}${closest.progressLine.isEmpty ? '' : ' · ${closest.progressLine}'}', style: AppText.label),
          ],
          const SizedBox(height: Space.s24),
          RcVoice(title: rcT('v362.rc.looks.title'), sub: rcT('v362.rc.looks.sub')),
          const SizedBox(height: Space.s8),
          if (s.unlocks.isEmpty)
            Text(rcT('v362.rc.looks.empty'), style: AppText.label)
          else
            for (final kind in UnlockKind.values)
              if (s.unlocks.any((u) => u.kind == kind)) ...[
                const SizedBox(height: Space.s8),
                DsSectionHeader(kind.label),
                const SizedBox(height: Space.s4),
                DsCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (final u in s.unlocks.where((u) => u.kind == kind))
                      _LookRow(look: u, worn: s.equipped.wornId(kind) == u.id, onWear: () => _wear(u)),
                  ]),
                ),
              ],
          const SizedBox(height: Space.s16),
        ],
      ],
    );
  }
}

class _LookRow extends StatelessWidget {
  const _LookRow({required this.look, required this.worn, required this.onWear});
  final RoadUnlock look;
  final bool worn;
  final VoidCallback onWear;
  @override
  Widget build(BuildContext context) {
    final Widget trailing = worn
        ? DsChip('Wearing', key: Key('look_worn_${look.kind.wire}_${look.id}'))
        : look.unlocked
            ? TextButton(
                key: Key('look_wear_${look.kind.wire}_${look.id}'),
                onPressed: onWear,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Semantics(label: 'Wear ${look.name}', excludeSemantics: true, child: const Text('Wear')),
              )
            : Semantics(label: '${look.name} is locked', child: Icon(Icons.lock_outline_rounded, color: AppTheme.text2));
    return RcRow(title: look.name, sub: look.needLine, trailing: trailing);
  }
}

/// v3.62 patch detail sheet (board Rew_PatchDetail): the patch, its hint and progress, and Pin to profile (up to 3;
/// a mystery patch is never pinned before it is earned).
class RewPatchDetailSheet extends StatelessWidget {
  const RewPatchDetailSheet({super.key, required this.badgeId});
  final String badgeId;

  static Future<void> show(BuildContext context, RiderBadge b) => showAppSheet<void>(
        context,
        isScrollControlled: true,
        builder: (_) => RewPatchDetailSheet(badgeId: b.id),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<RoadCredService>().summary;
    final b = s?.badges.where((x) => x.id == badgeId).firstOrNull;
    if (b == null) return const SizedBox(height: 120, child: RcLoading());
    final title = b.isMystery ? 'Mystery patch · ${b.tier.label}' : b.titleWithTier;
    return SingleChildScrollView(
      key: const Key('rew_patch_detail'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: PatchTile(badge: b, size: 96, showHint: false)),
          const SizedBox(height: Space.s12),
          Semantics(header: true, child: Text(title, textAlign: TextAlign.center, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
          const SizedBox(height: 4),
          Text(b.detailLine, key: const Key('rew_patch_detail_line'), textAlign: TextAlign.center, style: AppText.body),
          if (b.state == BadgeState.progress && b.total > 0) ...[
            const SizedBox(height: Space.s16),
            DsSectionHeader('How to earn it', trailing: Text(b.progressLine, style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
            const SizedBox(height: Space.s8),
            Semantics(label: 'Progress ${b.progressLine}', child: DsProgressBar(value: b.progressFraction, height: 10)),
          ],
          if (b.earned && b.earnedAt > 0) ...[
            const SizedBox(height: Space.s12),
            Text('Sewn on ${_date(b.earnedAt)}', textAlign: TextAlign.center, style: AppText.label),
          ],
          const SizedBox(height: Space.s16),
          if (b.earned)
            DsButton(
              key: const Key('rew_patch_pin'),
              label: b.pinned ? rcT('v362.rc.detail.unpin') : rcT('v362.rc.detail.pin'),
              icon: b.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              height: 52,
              onPressed: () => rcTogglePin(context, b),
            )
          else
            Text(rcT('v362.rc.detail.pinLater'), textAlign: TextAlign.center, style: AppText.caption),
          const SizedBox(height: Space.s8),
          DsButton(key: const Key('rew_patch_close'), label: 'Close', tone: DsButtonTone.outline, height: 48, onPressed: () => Navigator.maybePop(context)),
        ],
      ),
    );
  }
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${m[d.month - 1]} ${d.year}';
}

/// v3.62 a surprise from the road (board Rew_Reveal): wrapped, flip, revealed. With reduce motion (or battery
/// saver) the patch shows at once. Marks the reveal as seen.
class RewRevealScreen extends StatefulWidget {
  const RewRevealScreen({super.key, required this.badge});
  final RiderBadge badge;

  static Future<void> open(BuildContext context, RiderBadge b) =>
      Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => RewRevealScreen(badge: b)));

  @override
  State<RewRevealScreen> createState() => _RewRevealScreenState();
}

class _RewRevealScreenState extends State<RewRevealScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppMotion.reducedOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
    final rc = context.read<RoadCredService>();
    // After the first frame: the optimistic write notifies listeners, which must not happen during a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => rc.markRevealed(widget.badge.id));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.badge;
    final audience = context.watch<RoadCredService>().summary?.privacy.badges.label ?? 'Club members';
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 560,
          child: ListView(
            padding: dsScreenPadding,
            children: [
              Row(children: [
                Expanded(child: RcVoice(title: rcT('v362.rc.reveal.title'), sub: '${b.tier.label} patch')),
                DsRoundButton(icon: Icons.close_rounded, label: 'Close', size: 48, onTap: () => Navigator.maybePop(context)),
              ]),
              const SizedBox(height: Space.s24),
              AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  final v = _c.value;
                  final step = v < 0.34 ? 1 : (v < 0.67 ? 2 : 3);
                  final angle = step == 2 ? (v - 0.34) / 0.33 * 3.14159 : 0.0;
                  return Column(children: [
                    Semantics(
                      label: 'Reveal steps',
                      value: step == 3 ? '3 · Revealed' : (step == 2 ? '2 · Flip' : '1 · Wrapped'),
                      // v3.62 Wrap: the three chips fit one line on most phones and wrap at large text.
                      child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                        for (final (i, t) in [(1, 'Wrapped'), (2, 'Flip'), (3, 'Revealed')])
                          DsChip('$i · $t', color: i <= step ? AppTheme.accentText : AppTheme.text2),
                      ]),
                    ),
                    const SizedBox(height: Space.s24),
                    Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()..rotateY(angle),
                      child: step == 3
                          ? PatchTile(key: const Key('rew_reveal_patch'), badge: b, size: 140, showHint: false)
                          : Container(
                              key: const Key('rew_reveal_wrapped'),
                              width: 140,
                              height: 140,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: AppTheme.warnTint, border: Border.all(color: AppTheme.warnBorder, width: 2)),
                              child: Icon(Icons.card_giftcard_rounded, size: 56, color: AppTheme.warnText),
                            ),
                    ),
                  ]);
                },
              ),
              const SizedBox(height: Space.s24),
              Text(b.displayName, textAlign: TextAlign.center, style: AppText.title.copyWith(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              // v3.62 QA fix: once revealed, what the patch was for, not its mystery teaser.
              Text(b.detailLine, key: const Key('rew_reveal_detail_line'), textAlign: TextAlign.center, style: AppText.body),
              const SizedBox(height: 8),
              Text(rcT('v362.rc.reveal.sub'), textAlign: TextAlign.center, style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Space.s24),
              DsButton(
                key: const Key('rew_reveal_stitch'),
                label: rcT('v362.rc.reveal.stitch'),
                icon: Icons.push_pin_outlined,
                height: 52,
                onPressed: () async {
                  if (!b.pinned) await rcTogglePin(context, b);
                  if (context.mounted) Navigator.maybePop(context);
                },
              ),
              const SizedBox(height: Space.s8),
              DsButton(
                key: const Key('rew_reveal_share'),
                label: rcT('v362.rc.reveal.share'),
                icon: Icons.ios_share_rounded,
                tone: DsButtonTone.outline,
                height: 48,
                onPressed: () => SharePlus.instance.share(ShareParams(text: 'New ${b.tier.label} patch on CoRoute: ${b.displayName}. Only ridden.')),
              ),
              const SizedBox(height: Space.s8),
              TextButton(
                key: const Key('rew_reveal_later'),
                onPressed: () => Navigator.maybePop(context),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(rcT('v362.rev.later')),
              ),
              Semantics(
                button: true,
                label: '$audience can see it. Change who sees it',
                excludeSemantics: true,
                onTap: () => RewCustomiseSheet.show(context),
                child: TextButton(
                  key: const Key('rew_reveal_who'),
                  onPressed: () => RewCustomiseSheet.show(context),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text('$audience can see it · Change who sees it', textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
