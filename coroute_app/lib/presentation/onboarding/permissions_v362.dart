part of 'permissions_screen.dart';

// v3.62 wave 6 permissions (boards Perm_Welcome, Perm_<step>, Perm_Denied, Perm_Done, Perm_ListLater), shown only with
// `redesignV362` on. Layout only: every Allow runs the same [_PermissionsScreenState._request] (so `sms` still goes
// through the emergency texts disclosure), "Allow all needed" runs the same [_grantAllRequired], and the gate still
// pops through [_completeGate] (the 2 s auto-check and the resume re-check are untouched). The steps follow the order
// PermissionsService gives, not the board's numbering. Each reason is the service's text, word for word.

/// Short stage label over a step ("Gear up", "Halfway", ...). Decoration only.
String permStageLabel(int step, int total) {
  if (total <= 1 || step >= total) return osT('v362.perm.stage.last');
  if (step == total - 1) return osT('v362.perm.stage.oneMore');
  final f = step / total;
  if (f < 0.4) return osT('v362.perm.stage.gearUp');
  if (f < 0.6) return osT('v362.perm.stage.halfway');
  return osT('v362.perm.stage.pastHalf');
}

/// Keys whose Allow opens an Android settings page instead of a dialog.
const Set<String> _settingsPageKeys = {'locationAlways', 'fullScreen', 'locationService', 'bgRestricted'};

String _permTitle(PermissionItem p) {
  final k = 'v362.perm.title.${p.key}';
  final t = osT(k);
  return t == k ? p.title : t;
}

String? _permNo(PermissionItem p) {
  final k = 'v362.perm.no.${p.key}';
  final t = osT(k);
  return t == k ? null : t;
}

// v3.62 permissions QA fix: a blocked item (Android will not ask again) says "Open settings".
String _actionLabel(PermissionItem p) => p.blocked
    ? PermissionsScreen.openSettingsLabel
    : switch (p.key) {
      'locationService' => PermissionsScreen.turnOnLabel,
      'bgRestricted' => PermissionsScreen.fixLabel,
      _ => PermissionsScreen.allowLabel,
    };

/// Perm_Welcome: what is coming, needed first marked, Start / Later.
class PermWelcomeV362 extends StatelessWidget {
  const PermWelcomeV362({super.key, required this.items, required this.onStart, required this.onLater});
  final List<PermissionItem> items;
  final VoidCallback onStart;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    return Column(key: const Key('perm_v362_welcome'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OsHero(
        title: osT('v362.perm.welcome.title'),
        sub: osT('v362.perm.welcome.sub', {'n': items.length}),
        icon: Icons.verified_user_rounded,
      ),
      OsSection(children: [
        for (final p in items)
          OsRow(
            icon: PermissionRow.iconFor(p.key),
            title: p.title,
            iconColor: p.granted ? AppTheme.success : (p.required ? AppTheme.warnText : AppTheme.accentText),
            trailing: p.granted
                ? Icon(Icons.check_circle_rounded, color: AppTheme.success, semanticLabel: 'Allowed')
                : OsChip(p.required ? PermissionsScreen.neededChip : PermissionsScreen.recommendedChip, tone: p.required ? OsChipTone.needed : OsChipTone.recommended),
          ),
      ]),
      const SizedBox(height: Space.s12),
      Text(osT('v362.perm.welcome.neededNote'), style: AppText.caption),
      const SizedBox(height: Space.s16),
      DsButton(key: const Key('perm_v362_start'), label: osT('v362.perm.welcome.start'), icon: Icons.arrow_forward_rounded, onPressed: onStart),
      const SizedBox(height: Space.s8),
      DsButton(key: const Key('perm_v362_later'), label: osT('v362.perm.welcome.later'), tone: DsButtonTone.outline, onPressed: onLater),
      const SizedBox(height: Space.s8),
      Text(osT('v362.perm.welcome.laterNote'), textAlign: TextAlign.center, style: AppText.caption),
    ]);
  }
}

/// What Android answered for the step just asked (Perm_Denied). [granted] shows the green line; else the amber card
/// with "Open settings" and "Next step".
class PermOutcomeV362 extends StatelessWidget {
  const PermOutcomeV362({super.key, required this.item, required this.onOpenSettings, required this.onNext});
  final PermissionItem item;
  final VoidCallback onOpenSettings;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    if (item.granted) {
      return DsCard(
        key: const Key('perm_v362_allowed'),
        tinted: true,
        child: Row(children: [
          Icon(Icons.check_circle_rounded, color: AppTheme.success),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(osT('v362.perm.allowed', {'name': item.title}), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              Text(osT('v362.perm.allowedNext'), style: AppText.caption),
            ]),
          ),
        ]),
      );
    }
    return DsCard(
      key: const Key('perm_v362_denied'),
      warning: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(osT('v362.perm.denied', {'name': item.title}), style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: AppTheme.warnText)),
        const SizedBox(height: 4),
        Text(osT('v362.perm.deniedSub'), style: AppText.caption),
        const SizedBox(height: Space.s12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(key: const Key('perm_v362_open_settings'), onPressed: onOpenSettings, style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(osT('v362.perm.openSettings'))),
          FilledButton(key: const Key('perm_v362_next'), onPressed: onNext, style: FilledButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(osT('v362.perm.nextStep'))),
        ]),
      ]),
    );
  }
}

/// One step page (Perm_Location ... Perm_Nearby): Needed / Recommended, the riding-voice title, the service's reason in
/// full, what Android shows next, what happens on "no", then Allow and Not now.
class PermStepV362 extends StatelessWidget {
  const PermStepV362({
    super.key,
    required this.item,
    required this.step,
    required this.total,
    required this.onAllow,
    required this.onNotNow,
    this.busy = false,
    this.outcome,
  });
  final PermissionItem item;
  final int step;
  final int total;
  final VoidCallback onAllow;
  final VoidCallback onNotNow;
  final bool busy;

  /// Set after Android answered (Perm_Denied); replaces the buttons.
  final Widget? outcome;

  @override
  Widget build(BuildContext context) {
    final p = item;
    final no = _permNo(p);
    return Column(key: ValueKey('perm_v362_step_${p.key}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OsStepHeader(step: step, total: total, label: permStageLabel(step, total)),
      const SizedBox(height: Space.s16),
      Row(children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(color: p.required ? AppTheme.warnTint : AppTheme.tint, borderRadius: BorderRadius.circular(18)),
          child: Icon(PermissionRow.iconFor(p.key), size: 30, color: p.required ? AppTheme.warnText : AppTheme.accentText),
        ),
        const SizedBox(width: 12),
        OsChip(p.required ? PermissionsScreen.neededChip : PermissionsScreen.recommendedChip, tone: p.required ? OsChipTone.needed : OsChipTone.recommended),
      ]),
      const SizedBox(height: Space.s12),
      Semantics(header: true, child: Text(_permTitle(p), style: AppText.headline.copyWith(fontSize: 24, height: 1.2))),
      const SizedBox(height: 4),
      Text(p.title, style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
      const SizedBox(height: Space.s12),
      // The Play prominent disclosure: the service's reason, in full, before Android asks.
      DsCard(child: Text(p.reason, key: ValueKey('perm_v362_reason_${p.key}'), style: AppText.body)),
      const SizedBox(height: Space.s12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(osT(_settingsPageKeys.contains(p.key) ? 'v362.perm.settingsPage' : 'v362.perm.androidAsks'), style: AppText.caption)),
      ]),
      if (no != null) ...[
        const SizedBox(height: Space.s8),
        Text(no, style: AppText.caption.copyWith(color: AppTheme.text2)),
      ],
      const SizedBox(height: Space.s16),
      if (outcome != null)
        outcome!
      else ...[
        DsButton(key: ValueKey('permission_action_${p.key}'), label: busy ? PermissionsScreen.askingLabel : _actionLabel(p), onPressed: busy ? null : onAllow),
        const SizedBox(height: Space.s8),
        DsButton(key: const Key('perm_v362_not_now'), label: osT('v362.perm.notNow'), tone: DsButtonTone.outline, onPressed: busy ? null : onNotNow),
      ],
    ]);
  }
}

/// Perm_Done: still missing first (with Fix it), then what is ready, and Continue.
class PermDoneV362 extends StatelessWidget {
  const PermDoneV362({super.key, required this.items, required this.onFix, required this.onContinue});
  final List<PermissionItem> items;
  final ValueChanged<PermissionItem> onFix;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final missing = items.where((p) => !p.granted).toList();
    final ready = items.where((p) => p.granted).toList();
    final neededOff = missing.any((p) => p.required);
    final sub = neededOff
        ? osT('v362.perm.done.neededSub')
        : (missing.isEmpty ? osT('v362.perm.done.allSub') : osT('v362.perm.done.extras', {'n': missing.length}));
    return Column(key: const Key('perm_v362_done'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OsHero(
        title: osT('v362.perm.done.title'),
        sub: sub,
        icon: neededOff ? Icons.warning_amber_rounded : Icons.verified_rounded,
        child: Text(PermissionsScreen.progressLine(ready.length, items.length), style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
      ),
      if (missing.isNotEmpty)
        OsSection(title: osT('v362.perm.done.missing'), children: [
          for (final p in missing)
            OsRow(
              key: ValueKey('perm_v362_missing_${p.key}'),
              icon: PermissionRow.iconFor(p.key),
              title: p.title,
              sub: p.required ? PermissionsScreen.neededChip : PermissionsScreen.recommendedChip,
              iconColor: p.required ? AppTheme.warnText : AppTheme.accentText,
              onTap: () => onFix(p),
              trailing: TextButton(onPressed: () => onFix(p), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(osT('v362.perm.done.fix'))),
            ),
        ]),
      if (ready.isNotEmpty)
        OsSection(title: osT('v362.perm.done.ready'), children: [
          for (final p in ready)
            OsRow(icon: PermissionRow.iconFor(p.key), title: p.title, iconColor: AppTheme.success, trailing: Icon(Icons.check_rounded, color: AppTheme.success, semanticLabel: 'Allowed')),
        ]),
      const SizedBox(height: Space.s16),
      DsButton(
        key: const Key('perm_v362_continue'),
        label: neededOff ? PermissionsScreen.continueBlockedLabel : osT('v362.perm.done.continue'),
        onPressed: neededOff ? null : onContinue,
      ),
      const SizedBox(height: Space.s8),
      Text(osT('v362.perm.done.note'), textAlign: TextAlign.center, style: AppText.caption),
    ]);
  }
}

/// The v3.62 hero over the list (Perm_ListLater): how many are needed, the progress bar, "Allow all needed".
class PermListHeroV362 extends StatelessWidget {
  const PermListHeroV362({super.key, required this.ready, required this.total, required this.missingRequired, required this.checking});
  final int ready;
  final int total;
  final int missingRequired;
  final bool checking;

  @override
  Widget build(BuildContext context) {
    final ok = missingRequired == 0;
    return OsHero(
      key: const Key('perm_v362_list'),
      kicker: PermissionsScreen.progressLine(ready, total),
      title: osT('v362.perm.list.title'),
      sub: ok ? PermissionsScreen.allSetLine : PermissionsScreen.neededLine(missingRequired),
      icon: ok ? Icons.verified_rounded : Icons.shield_outlined,
      child: total == 0
          ? null
          : Semantics(
              key: const ValueKey('permissions_progress'),
              label: PermissionsScreen.progressLine(ready, total),
              excludeSemantics: true,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.sm),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: checking ? null : ready / total,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                  color: ok ? AppTheme.success : AppTheme.warning,
                ),
              ),
            ),
    );
  }
}

extension _PermissionsV362 on _PermissionsScreenState {
  /// Step order: the service's order.
  List<PermissionItem> get _v362Steps => _items;

  int _v362NextFrom(int from) {
    final steps = _v362Steps;
    for (var i = from; i < steps.length; i++) {
      if (!steps[i].granted) return i;
    }
    return -1;
  }

  void _v362Go(int index) {
    // ignore: invalid_use_of_protected_member
    setState(() {
      _v362OutcomeKey = null;
      if (index < 0) {
        _v362Stage = 2;
      } else {
        _v362Stage = 1;
        _v362Index = index;
      }
    });
  }

  /// v3.62 permissions QA fix: after any refresh (the resume re-check, the 2 s auto-check), a step whose "not allowed
  /// yet" card shows but is now on (turned on in Settings) moves to the next step, instead of a green card with no
  /// button.
  void _v362AfterRefresh() {
    final key = _v362OutcomeKey;
    if (key == null || _v362Stage != 1 || _isRequesting || _isGrantingAll) return;
    final now = _items.where((x) => x.key == key).firstOrNull;
    if (now == null || now.granted) _v362Go(_v362NextFrom(_v362Index + 1));
  }

  Future<void> _v362Allow(PermissionItem p) async {
    await _request(p);
    if (!mounted) return;
    final now = _items.where((x) => x.key == p.key).firstOrNull;
    if (now == null || now.granted) {
      // Allowed (or gone from the list): the next step that is still off.
      _v362Go(_v362NextFrom(_v362Index + 1));
    } else {
      // ignore: invalid_use_of_protected_member
      setState(() => _v362OutcomeKey = p.key);
    }
  }

  Widget _buildV362(BuildContext context) {
    final missingRequired = _items.where((p) => p.required && !p.granted).length;
    final readyCount = _items.where((p) => p.granted).length;
    final List<Widget> body;
    if (widget.gate || _items.isEmpty) {
      body = _v362List(context, missingRequired, readyCount);
    } else if (_v362Stage == 0) {
      body = [
        PermWelcomeV362(
          items: _items,
          onStart: () => _v362Go(_v362NextFrom(0)),
          onLater: () => Navigator.maybePop(context),
        ),
      ];
    } else if (_v362Stage == 1 && _v362Index < _v362Steps.length) {
      final p = _v362Steps[_v362Index];
      body = [
        PermStepV362(
          item: p,
          step: _v362Index + 1,
          total: _v362Steps.length,
          busy: _isRequesting || _isGrantingAll,
          onAllow: () => _v362Allow(p),
          onNotNow: () => _v362Go(_v362NextFrom(_v362Index + 1)),
          outcome: _v362OutcomeKey == p.key
              ? PermOutcomeV362(
                  item: p,
                  // v3.62 permissions QA fix: the item's own page (notifications: CoRoute's notification page).
                  onOpenSettings: () => _openSettings(p),
                  onNext: () => _v362Go(_v362NextFrom(_v362Index + 1)),
                )
              : null,
        ),
      ];
    } else {
      body = [
        PermDoneV362(
          items: _items,
          onFix: (p) => _v362Go(_v362Steps.indexWhere((x) => x.key == p.key)),
          onContinue: () => Navigator.maybePop(context),
        ),
      ];
    }
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: LoadingState(
            loading: _initialLoading && _items.isEmpty,
            hasData: _items.isNotEmpty || !_initialLoading,
            child: ListView(
              padding: dsScreenPadding,
              children: [
                DsScreenHeader(
                  title: 'Permissions',
                  // v3.62 QA5 (B1): the start flow's gate has a back arrow too (back = the ride does not start, same as Android Back).
                  onBack: () => Navigator.maybePop(context),
                ),
                const SizedBox(height: Space.s12),
                ...body,
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Perm_ListLater (the gate before a ride, or nothing to step through): the same rows, buttons and Continue as the
  /// v3.61 list, under the v3.62 hero.
  List<Widget> _v362List(BuildContext context, int missingRequired, int readyCount) {
    final requiredItems = PermissionsScreen.missingFirst(_items.where((p) => p.required).toList());
    final optionalItems = PermissionsScreen.missingFirst(_items.where((p) => !p.required).toList());
    final showOemShortcut =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && CanonicalOem.aggressiveBackgroundFamilies.contains(_canonicalOem);
    final impacted = _compatReport?.unavailableFeatures ?? const <FeatureCompatIssue>[];
    final requiredOk = missingRequired == 0;
    return [
      PermListHeroV362(ready: readyCount, total: _items.length, missingRequired: missingRequired, checking: _refreshing),
      if (missingRequired > 0) ...[
        const SizedBox(height: Space.s12),
        DsButton(
          label: _isGrantingAll ? PermissionsScreen.askingLabel : PermissionsScreen.allowAllLabel(missingRequired),
          icon: Icons.verified_user_rounded,
          onPressed: _isGrantingAll ? null : _grantAllRequired,
        ),
      ],
      if (impacted.isNotEmpty) ...[
        const SizedBox(height: Space.s16),
        DsCard(
          warning: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_deviceLabel.isEmpty ? 'Device compatibility summary' : 'On $_deviceLabel', style: AppText.label.copyWith(color: AppTheme.warnText)),
            const SizedBox(height: 6),
            for (final f in impacted.take(4))
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• ${f.featureName}: ${f.impact}', style: AppText.caption.copyWith(color: AppTheme.text2))),
          ]),
        ),
      ],
      if (requiredItems.isNotEmpty) ...[
        const SizedBox(height: Space.s16),
        DsSectionHeader(PermissionsScreen.neededSection),
        const SizedBox(height: Space.s8),
        for (final p in requiredItems)
          PermissionRow(item: p, onAllow: () => _request(p), asking: _askingKey == p.key, enabled: !_isRequesting && !_isGrantingAll),
      ],
      if (optionalItems.isNotEmpty) ...[
        const SizedBox(height: Space.s16),
        DsSectionHeader(PermissionsScreen.recommendedSection),
        const SizedBox(height: Space.s8),
        for (final p in optionalItems)
          PermissionRow(
            item: p,
            onAllow: () => _request(p),
            asking: _askingKey == p.key,
            enabled: !_isRequesting && !_isGrantingAll,
            secondaryLabel: (p.key == 'battery' && !p.granted && showOemShortcut) ? PermissionsScreen.phoneStepsLabel : null,
            onSecondary: (p.key == 'battery' && !p.granted && showOemShortcut)
                ? () async {
                    await OemBatteryGuide.show(context);
                    await _refresh();
                  }
                : null,
          ),
      ],
      const SizedBox(height: Space.s12),
      if (widget.gate)
        DsButton(
          label: requiredOk ? 'Continue' : PermissionsScreen.continueBlockedLabel,
          onPressed: (requiredOk && !_isContinuing) ? _completeGate : null,
        ),
    ];
  }
}
