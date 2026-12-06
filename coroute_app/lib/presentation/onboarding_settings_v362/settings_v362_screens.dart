import '../../data/services/text_size_store.dart';
import '../../domain/ui/text_size.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/ui/ui.dart';
import '../../data/services/app_lock_service.dart';
import '../../data/services/map_around_me_service.dart';
import '../../data/services/settings_service.dart';
import '../../domain/security/app_lock_policy.dart';
import '../safety/safety_settings_sheet.dart' show SafetyTexts;
import '../settings/map_around_me_sheet.dart';
import '../settings/settings_screen.dart';
import 'os_widgets_v362.dart';

/// v3.62 wave 6 Settings sub-screens (boards Set_AppLock, Set_LanguageUnits, Set_OfflineMaps) and Start_Theme, shown
/// only with `redesignV362` on (the Settings rows open them; off, the rows keep their v3.61 sheets and switches).
/// Every control calls the same service method as the v3.61 row it replaces.

/// The three looks (System / Light / Dark) as choice tiles; the same [ThemeController.setPreference] as the
/// Appearance sheet.
class OsAppearancePicker extends StatelessWidget {
  const OsAppearancePicker({super.key});

  static String label(ThemePreference p) => switch (p) {
        ThemePreference.light => 'Light',
        ThemePreference.dark => 'Dark',
        _ => 'System',
      };

  static String sub(ThemePreference p) => switch (p) {
        ThemePreference.light => osT('v362.start.theme.light'),
        ThemePreference.dark => osT('v362.start.theme.dark'),
        _ => osT('v362.start.theme.system'),
      };

  static IconData icon(ThemePreference p) => switch (p) {
        ThemePreference.light => Icons.light_mode_rounded,
        ThemePreference.dark => Icons.dark_mode_rounded,
        _ => Icons.brightness_auto_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.watch<ThemeController?>();
    if (t == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final p in ThemeController.choices) ...[
        OsChoiceTile(
          key: ValueKey('os_theme_${p.name}'),
          icon: icon(p),
          title: label(p),
          sub: sub(p),
          selected: t.preference == p,
          onTap: () => t.setPreference(p),
        ),
        const SizedBox(height: Space.s8),
      ],
    ]);
  }
}

/// Start_Theme ("Paint your ride"): the look of the app, changeable any time in Settings. The board's accent colours
/// and cockpit themes are not built (the app has no accent setting and the cockpit is out of this wave).
class StartThemeScreen extends StatelessWidget {
  const StartThemeScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StartThemeScreen()));

  @override
  Widget build(BuildContext context) {
    return OsPage(
      pageKey: const Key('start_theme_v362'),
      title: osT('v362.start.theme.title'),
      bottom: DsButton(key: const Key('start_theme_done'), label: osT('v362.start.theme.done'), onPressed: () => Navigator.maybePop(context)),
      children: [
        OsHero(title: osT('v362.start.theme.title'), sub: osT('v362.start.theme.sub'), icon: Icons.palette_outlined),
        const SizedBox(height: Space.s16),
        Semantics(header: true, child: DsSectionHeader(osT('v362.start.theme.appearance'))),
        const SizedBox(height: Space.s8),
        const OsAppearancePicker(),
        Text(osT('v362.start.theme.sosNote'), style: AppText.caption),
      ],
    );
  }
}

/// Set_AppLock ("Garage door shut"): the same switch and delay as the Settings rows ([AppLockService.setEnabled] with
/// its error message, [AppLockService.setDelayMinutes] with [AppLockPolicy.delayChoices]), the subtitle word for word,
/// and what keeps working while locked. The lock screen itself (app_lock_gate) is not changed.
class SetAppLockV362Screen extends StatelessWidget {
  const SetAppLockV362Screen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetAppLockV362Screen()));

  @override
  Widget build(BuildContext context) {
    final lock = context.watch<AppLockService?>();
    return OsPage(
      pageKey: const Key('set_app_lock_v362'),
      title: SettingsScreen.appLockTitle,
      children: [
        OsHero(kicker: osT('v362.set.lock.kicker'), title: osT('v362.set.lock.title'), sub: osT('v362.set.lock.sub'), icon: Icons.fingerprint_rounded),
        if (lock != null) ...[
          OsSection(children: [
            DsSwitchRow(
              key: const ValueKey('settings_app_lock'),
              label: SettingsScreen.appLockTitle,
              subtitle: SettingsScreen.appLockSubtitle,
              value: lock.enabled,
              divider: false,
              onChanged: (on) async {
                final err = await lock.setEnabled(on);
                if (err != null && context.mounted) {
                  // v3.62 polish: the shared error toast (icon, floating) instead of a hand-built snackbar.
                  showAppToast(context, err, error: true);
                }
              },
            ),
          ]),
          if (lock.enabled) ...[
            const SizedBox(height: Space.s16),
            Semantics(header: true, child: DsSectionHeader(osT('v362.set.lock.after'))),
            const SizedBox(height: Space.s8),
            for (final m in AppLockPolicy.delayChoices) ...[
              OsChoiceTile(
                key: ValueKey('app_lock_delay_$m'),
                title: SettingsScreen.appLockDelayLabel(m),
                selected: lock.delayMinutes == m,
                onTap: () => lock.setDelayMinutes(m).ignore(),
              ),
              const SizedBox(height: Space.s8),
            ],
          ],
        ],
        const SizedBox(height: Space.s16),
        // What works while locked (from the subtitle above): SOS, Call 112 and Medical ID.
        DsCard(
          key: const Key('app_lock_works_locked'),
          tinted: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 8, children: const [
              InfoPill(icon: Icons.sos_rounded, text: 'SOS'),
              InfoPill(icon: Icons.call_rounded, text: 'Call 112'),
              InfoPill(icon: Icons.medical_information_rounded, text: 'Medical ID'),
            ]),
            const SizedBox(height: Space.s8),
            Text(osT('v362.set.lock.worksLocked'), style: AppText.label),
          ]),
        ),
      ],
    );
  }
}

/// Set_LanguageUnits ("Appearance & language"): the look ([ThemeController]) and the app language
/// ([SettingsService.setLanguage]) and, v3.62 QA, the text size inside the app ([TextSizeStore]). Units are not built.
class SetLanguageV362Screen extends StatelessWidget {
  const SetLanguageV362Screen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetLanguageV362Screen()));

  static String _sub(AppLanguage l) => switch (l) {
        AppLanguage.system => osT('v362.start.theme.system'),
        AppLanguage.en => 'English',
        AppLanguage.hi => 'Hindi',
        AppLanguage.te => 'Telugu',
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService?>();
    return ValueListenableBuilder<String>(
      valueListenable: L10n.changes,
      builder: (context, _, _) => OsPage(
        pageKey: const Key('set_language_v362'),
        title: osT('v362.set.lang.title'),
        children: [
          Semantics(header: true, child: DsSectionHeader(osT('v362.set.lang.appearance'))),
          const SizedBox(height: Space.s8),
          const OsAppearancePicker(),
          // v3.62 QA (owner, 6 Dec 2026: "text looks tight; set it in the app itself"): text size inside CoRoute.
          const SizedBox(height: Space.s16),
          const TextSizePicker(),
          if (s != null) ...[
            const SizedBox(height: Space.s16),
            Semantics(header: true, child: DsSectionHeader(SafetyTexts.languageTitle)),
            const SizedBox(height: Space.s4),
            Text(osT('v362.set.lang.languageSub'), style: AppText.caption),
            const SizedBox(height: Space.s8),
            for (final l in AppLanguage.values) ...[
              OsChoiceTile(
                key: ValueKey('language_${l.code}'),
                title: l.label,
                sub: _sub(l) == l.label ? null : _sub(l),
                selected: s.language == l,
                onTap: () => s.setLanguage(l),
              ),
              const SizedBox(height: Space.s8),
            ],
          ],
        ],
      ),
    );
  }
}

/// Set_OfflineMaps ("No signal? No sweat."): the same two switches and "Download now" as [MapAroundMeSheet] (same keys,
/// same [SettingsService] calls, same [MapAroundMeService.check]), and the trip-map rule. Storage used and the list of
/// saved trip maps are not drawn: no screen reads them yet.
class SetOfflineMapsV362Screen extends StatelessWidget {
  const SetOfflineMapsV362Screen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetOfflineMapsV362Screen()));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService?>();
    final svc = context.read<MapAroundMeService?>();
    return OsPage(
      pageKey: const Key('set_offline_v362'),
      title: MapAroundMeSheet.title,
      children: [
        OsHero(kicker: osT('v362.set.offline.kicker'), title: osT('v362.set.offline.title'), sub: MapAroundMeSheet.rowSubtitle, icon: Icons.download_for_offline_rounded),
        if (s != null)
          OsSection(title: MapAroundMeSheet.title, children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Text('About 25 km around you, saved on Wi-Fi so the map works with no signal. Updated monthly.', style: AppText.caption),
            ),
            DsSwitchRow(key: const ValueKey('map_around_me'), label: 'Download map around me', value: s.mapAroundMe, onChanged: s.setMapAroundMe),
            DsSwitchRow(
              key: const ValueKey('map_around_me_mobile'),
              label: 'Also on mobile data',
              subtitle: 'About 40 to 80 MB',
              value: s.mapAroundMeMobile,
              divider: false,
              onChanged: s.mapAroundMe ? s.setMapAroundMeMobile : null,
            ),
          ]),
        if (svc != null && s != null && s.mapAroundMe) ...[
          const SizedBox(height: Space.s12),
          DsButton(
            key: const Key('map_around_me_now'),
            label: 'Download now',
            icon: Icons.download_rounded,
            tone: DsButtonTone.outline,
            height: 48,
            onPressed: () {
              svc.check(force: true).ignore();
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(content: Text('Saving the map around you in the background when the rules allow.')),
              );
            },
          ),
        ],
        OsSection(title: osT('v362.set.offline.trips'), children: [
          OsRow(icon: Icons.map_outlined, title: osT('v362.set.offline.trips'), sub: osT('v362.set.offline.tripsNote')),
        ]),
      ],
    );
  }
}

/// v3.62 QA: "Text size" on Appearance & language. Changes at once everywhere ([TextSizeStore] is read by the app builder).
class TextSizePicker extends StatelessWidget {
  const TextSizePicker({super.key});

  static const String title = 'Text size';
  static const String sub = 'How big words are in CoRoute. Changes right away.';

  @override
  Widget build(BuildContext context) {
    final store = TextSizeStore.shared;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: DsSectionHeader(title)),
        const SizedBox(height: Space.s4),
        Text(sub, style: AppText.caption),
        const SizedBox(height: Space.s8),
        for (final c in TextSizeChoice.values) ...[
          OsChoiceTile(
            key: ValueKey('text_size_${c.id}'),
            title: c.label,
            sub: c.sub,
            selected: store.choice == c,
            onTap: () => store.set(c),
          ),
          const SizedBox(height: Space.s8),
        ],
      ]),
    );
  }
}
