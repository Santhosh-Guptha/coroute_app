import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/ui/ui.dart';
import '../../data/services/app_lock_service.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/garage_service.dart';
import '../../data/services/meta_service.dart';
import '../../data/services/nav_handoff_service.dart';
import '../../data/services/notification_prefs_service.dart';
import '../../data/services/push_service.dart';
import '../../data/services/settings_service.dart';
import '../../domain/finding/find_anything_index.dart';
import '../../domain/navigation/nav_handoff.dart';
import '../account/account_screen.dart';
import '../account/appearance_sheet.dart';
import '../account/edit_profile_screen.dart';
import '../account/privacy_terms_sheet.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../engagement/rate_and_feedback.dart';
import '../finding/find_anything_screen.dart';
import '../finding/highlight_pulse.dart';
import '../garage/garage_screen.dart';
import '../onboarding/permissions_screen.dart';
import '../ride/fuel_sheet.dart';
import '../ride/messages_sheet.dart' show showQuickActionOrderSheet;
import '../rider/rider_home_screen.dart' show HomeTab, RiderHomeScreen;
import '../road_cred/set_rewards_screen.dart';
import '../subscription/membership_dashboard_screen.dart';
import '../widgets/feature_switch.dart';
import 'diagnostics_screen.dart';
import 'features_guide_screen.dart';
import 'map_around_me_sheet.dart';
import 'notification_settings_screen.dart';
import 'road_safety_screen.dart';
import 'settings_screen.dart';
import 'voice_settings_screen.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show HtLevelChip;
import '../onboarding_settings_v362/os_widgets_v362.dart';
import '../onboarding_settings_v362/settings_v362_screens.dart';
import '../social/user_avatar.dart'; // v3.62 polish

class _SettingEntry {
  final String id;
  final String rowKey;
  final IconData icon;
  final String title;
  final String valueLine;
  final bool changedByYou;
  final List<String> keywords;
  final VoidCallback? onTap;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;
  final Widget? trailingWidget;

  /// v3.62 QA fix: shown only while the rider searches, and only for a direct match (never through the synonym
  /// table). For things that live elsewhere, like "Sign out" on My profile.
  final bool searchOnly;

  const _SettingEntry({
    required this.id,
    required this.rowKey,
    required this.icon,
    required this.title,
    required this.valueLine,
    this.changedByYou = false,
    this.keywords = const [],
    this.onTap,
    this.switchValue,
    this.onSwitchChanged,
    this.trailingWidget,
    this.searchOnly = false,
  });

  bool matches(String query, Set<String> synonyms) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return !searchOnly;
    final t = title.toLowerCase();
    final v = valueLine.toLowerCase();
    if (t.contains(q) || v.contains(q)) return true;
    for (final k in keywords) {
      if (k.toLowerCase().contains(q)) return true;
    }
    if (searchOnly) return false;
    for (final s in synonyms) {
      if (t.contains(s) || keywords.any((k) => k.toLowerCase().contains(s))) return true;
    }
    return false;
  }
}

class _SettingSection {
  final String id;
  final String title;
  final bool allowReset;
  final Future<void> Function()? onReset;
  final List<_SettingEntry> entries;

  const _SettingSection({
    required this.id,
    required this.title,
    this.allowReset = false,
    this.onReset,
    required this.entries,
  });
}

/// Grouped, sticky-header, searchable Settings UI gated behind `settingsSearch`.
class SettingsSearchBody extends StatefulWidget {
  final String? initialHighlightKey;
  final VoidCallback onShowAlwaysOn;
  final void Function(AppLockService lock) onPickLockDelay;
  final void Function(String message) onSay;

  const SettingsSearchBody({
    super.key,
    this.initialHighlightKey,
    required this.onShowAlwaysOn,
    required this.onPickLockDelay,
    required this.onSay,
    this.v362 = false,
  });

  /// v3.62 wave 6 (boards Set_Home, Set_Search, switch `redesignV362`): the hero, the rider strip, the "always on"
  /// line under an empty search, and the App lock, Appearance and Offline maps rows open the v3.62 screens. The
  /// entries, their keys, keywords and switches are the same.
  final bool v362;

  /// Canonical section order specified for U2 Settings.
  static const List<String> sectionOrder = [
    'Safety',
    'Riding',
    'Talk & voice',
    'Maps & offline',
    'Notifications',
    'Account & privacy',
    'Plan',
    'Help',
  ];

  @override
  State<SettingsSearchBody> createState() => _SettingsSearchBodyState();
}

class _SettingsSearchBodyState extends State<SettingsSearchBody> {
  final TextEditingController _search = TextEditingController();
  final Map<String, GlobalKey> _rowKeys = {};
  String _query = '';
  String? _activeHighlightKey;

  @override
  void initState() {
    super.initState();
    _activeHighlightKey = widget.initialHighlightKey;
    if (_activeHighlightKey != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(_activeHighlightKey!));
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(String rowKey) => _rowKeys.putIfAbsent(rowKey, () => GlobalKey());

  void _scrollTo(String rowKey) {
    final target = _rowKeys[rowKey]?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 250), alignment: 0.2);
    }
  }

  void _push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService?>();
    final auth = context.watch<AuthService?>();
    final theme = context.watch<ThemeController?>();
    final friends = context.watch<FriendsService?>();
    final profile = friends?.profile;
    final push = context.watch<PushService?>();
    final appLock = context.watch<AppLockService?>();
    final notifPrefs = context.watch<NotificationPrefsService?>();
    final meta = context.watch<MetaService?>()?.meta;

    final synonyms = FindSynonymTable.expandTerms(_query.trim().toLowerCase());
    final sections = _buildSections(
      s: s,
      auth: auth,
      theme: theme,
      friends: friends,
      publicLeaderboard: profile?.publicLeaderboard,
      push: push,
      appLock: appLock,
      notifPrefs: notifPrefs,
      meta: meta,
    );

    final filtered = <_SettingSection>[];
    for (final sec in sections) {
      final matches = [
        for (final e in sec.entries)
          if (e.matches(_query, synonyms)) e,
      ];
      if (matches.isNotEmpty) {
        filtered.add(_SettingSection(
          id: sec.id,
          title: sec.title,
          allowReset: sec.allowReset,
          onReset: sec.onReset,
          entries: matches,
        ));
      }
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1);

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 680,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DsScreenHeader(
                      title: SettingsScreen.title,
                      onBack: () => Navigator.maybePop(context),
                      trailing: context.featureOn('findAnything')
                          ? DsRoundButton(
                              key: const Key('settings_find_anything'),
                              icon: Icons.manage_search_rounded,
                              label: 'Find',
                              size: 48,
                              onTap: () => FindAnythingScreen.open(context),
                            )
                          : null,
                    ),
                    const SizedBox(height: Space.s12),
                    Container(
                      decoration: BoxDecoration(
                        color: AppTheme.card,
                        borderRadius: Radii.mdAll,
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: TextField(
                        key: const ValueKey('settings_search_input'),
                        controller: _search,
                        onChanged: (v) => setState(() => _query = v),
                        style: AppText.body,
                        decoration: InputDecoration(
                          hintText: 'Search settings (e.g. blood, offline, helmet)',
                          hintStyle: AppText.body.copyWith(color: AppTheme.textFaint),
                          prefixIcon: Icon(Icons.search_rounded, color: AppTheme.accentText),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () {
                                    _search.clear();
                                    setState(() => _query = '');
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CustomScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (widget.v362 && _query.trim().isEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        sliver: SliverToBoxAdapter(child: _v362Top(auth, profile?.name, context.featureOn(FriendsService.photosFlag) ? profile?.avatarUrl : null)),
                      ),
                    // v3.62 Set_Search: under an empty search, the line that SOS and crash detection have no switch.
                    if (filtered.isEmpty && widget.v362)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        sliver: SliverToBoxAdapter(
                          child: Text(osT('v362.set.search.noSwitch'), key: const Key('settings_v362_no_switch'), textAlign: TextAlign.center, style: AppText.caption),
                        ),
                      ),
                    if (filtered.isEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
                        sliver: SliverToBoxAdapter(
                          child: EmptyState(
                            icon: Icons.search_off_rounded,
                            title: 'Nothing for "${_query.trim()}"',
                            message: 'No setting matches this search.',
                            primaryLabel: 'Clear search',
                            onPrimary: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                            secondaryLabel: 'Features guide',
                            onSecondary: () => _push(const FeaturesGuideScreen()),
                          ),
                        ),
                      )
                    else
                      for (final sec in filtered)
                        SliverMainAxisGroup(
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(horizontal: 20),
                              sliver: SliverPersistentHeader(
                                pinned: true,
                                delegate: StickySectionDelegate(
                                  title: sec.title,
                                  textScale: textScale,
                                  actionLabel: sec.allowReset && _query.trim().isEmpty ? 'Reset this section' : null,
                                  actionKey: ValueKey('settings_reset_${sec.id}'),
                                  onAction: sec.allowReset && sec.onReset != null && _query.trim().isEmpty
                                      ? () async {
                                          await sec.onReset!();
                                          widget.onSay('${sec.title} reset to defaults');
                                        }
                                      : null,
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                              sliver: SliverToBoxAdapter(
                                child: DsCard(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                                  child: Column(
                                    children: [
                                      for (var i = 0; i < sec.entries.length; i++) ...[
                                        if (i > 0) Divider(height: 1, color: AppTheme.border),
                                        _SettingsSearchTile(
                                          key: _keyFor(sec.entries[i].rowKey),
                                          entry: sec.entries[i],
                                          highlighted: _activeHighlightKey == sec.entries[i].rowKey,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_SettingSection> _buildSections({
    required SettingsService? s,
    required AuthService? auth,
    required ThemeController? theme,
    required FriendsService? friends,
    required bool? publicLeaderboard,
    required PushService? push,
    required AppLockService? appLock,
    required NotificationPrefsService? notifPrefs,
    required dynamic meta,
  }) {
    final emergencyPhone = (auth?.emergencyContact ?? '').trim();
    final emergencyName = (auth?.emergencyContactName ?? '').trim();
    final contactSet = emergencyPhone.length >= 7;
    final medicalSet = auth != null && (auth.bloodGroup.isNotEmpty || auth.medicalNotes.isNotEmpty || auth.allergies.isNotEmpty);
    final emergencySub = '${contactSet ? (emergencyName.isNotEmpty ? emergencyName : emergencyPhone) : 'Not set'} · ${medicalSet ? 'Medical ID set' : 'No Medical ID'}';

    final navChoice = NavHandoffService.choice;
    final activeBike = GarageService.shared.activeBikeNotifier.value;

    final voiceCustomized = s != null && (!s.voiceCommandsEnabled || s.wakePhraseEnabled || !s.hearRoadReports || !s.hearVoiceNotes || s.voiceLanguageCode != 'en-IN');
    final offlineCustomized = s != null && (!s.mapAroundMe || s.mapAroundMeMobile);

    return [
      // 1. Safety (never reset)
      _SettingSection(
        id: 'safety',
        title: 'Safety',
        allowReset: false,
        entries: [
          _SettingEntry(
            id: 'always_on',
            rowKey: 'settings_always_on',
            icon: Icons.verified_user_rounded,
            title: 'Always-on safety',
            valueLine: 'Crash detection & SOS active',
            keywords: const ['crash', 'sos', 'emergency', 'fall', 'accident', 'break'],
            onTap: widget.onShowAlwaysOn,
          ),
          _SettingEntry(
            id: 'safety_health',
            rowKey: 'settings_safety_health',
            icon: Icons.health_and_safety_outlined,
            title: 'Safety health',
            valueLine: SettingsScreen.safetyHealthSubtitle,
            keywords: const ['battery', 'gps', 'sensors', 'health', 'check'],
            onTap: () => PreRidePhoneCheckScreen.open(context),
          ),
          if (auth != null)
            _SettingEntry(
              id: 'emergency_contact',
              rowKey: 'settings_emergency_contact',
              icon: contactSet ? Icons.contact_emergency_rounded : Icons.person_add_alt_1_rounded,
              title: 'Emergency & Medical ID',
              valueLine: emergencySub,
              keywords: const ['blood', 'allergy', 'medical', 'donor', 'ice', 'family', 'guardian'],
              onTap: () => _push(const EditProfileScreen()),
            ),
          _SettingEntry(
            id: 'road_safety',
            rowKey: 'settings_road_safety',
            icon: Icons.shield_outlined,
            title: 'Road safety',
            valueLine: RoadSafetyScreen.rowSubtitle,
            keywords: const ['private', 'home', 'work', 'bend', 'hazard', 'speed'],
            onTap: () => _push(const RoadSafetyScreen()),
          ),
          _SettingEntry(
            id: 'permissions',
            rowKey: 'settings_permissions',
            icon: Icons.admin_panel_settings_outlined,
            title: 'App permissions',
            valueLine: 'Location, Bluetooth & background',
            keywords: const ['location', 'bluetooth', 'sms', 'mic'],
            onTap: () => _push(const PermissionsScreen()),
          ),
        ],
      ),

      // 2. Riding
      _SettingSection(
        id: 'riding',
        title: 'Riding',
        allowReset: true,
        onReset: s == null
            ? null
            : () async {
                await s.setFuelRangeKm(0);
                await s.setShareFuelEstimate(false);
                await s.setCockpitControlsLeft(false);
                await NavHandoffService.setChoice(NavApp.auto);
                if (mounted) setState(() {});
              },
        entries: [
          if (s != null)
            _SettingEntry(
              id: 'fuel',
              rowKey: 'settings_fuel',
              icon: Icons.local_gas_station_rounded,
              title: 'Fuel range',
              valueLine: s.fuelProfile.valid
                  ? '${s.fuelProfile.rangeKm.floor()} km full tank'
                  : (s.fuelRangeKm > 0 ? '${s.fuelRangeKm} km range' : 'Off'),
              changedByYou: s.fuelProfile.valid || s.fuelRangeKm > 0 || s.shareFuelEstimate,
              keywords: const ['petrol', 'gas', 'tank', 'mileage', 'reserve'],
              onTap: () => showFuelSheet(context, configure: true),
            ),
          _SettingEntry(
            id: 'garage',
            rowKey: 'settings_garage',
            icon: Icons.two_wheeler_rounded,
            title: 'My garage',
            valueLine: activeBike != null ? activeBike.name : 'No bike added',
            keywords: const ['bike', 'motorcycle', 'service', 'odometer'],
            onTap: () => _push(const GarageScreen()),
          ),
          _SettingEntry(
            id: 'nav_app',
            rowKey: 'settings_nav_app',
            icon: Icons.navigation_rounded,
            title: 'Navigation app',
            valueLine: navChoice.label,
            changedByYou: navChoice != NavApp.auto,
            keywords: const ['maps', 'google', 'mappls', 'handoff'],
            onTap: () async {
              final next = NavApp.values[(navChoice.index + 1) % NavApp.values.length];
              await NavHandoffService.setChoice(next);
              if (mounted) setState(() {});
            },
          ),
          if (s != null)
            _SettingEntry(
              id: 'cockpit_left',
              rowKey: 'settings_cockpit_left',
              icon: Icons.pan_tool_alt_outlined,
              title: 'Left-hand cockpit',
              valueLine: s.cockpitControlsLeft ? 'Mirrored layout' : 'Default right thumb',
              changedByYou: s.cockpitControlsLeft,
              keywords: const ['thumb', 'mirror', 'mount', 'holder'],
              switchValue: s.cockpitControlsLeft,
              onSwitchChanged: (v) => s.setCockpitControlsLeft(v),
            ),
          _SettingEntry(
            id: 'quick_replies',
            rowKey: 'settings_chat_quick_replies',
            icon: Icons.forum_rounded,
            title: 'Quick actions order',
            valueLine: 'Customize chat & action chips',
            keywords: const ['chat', 'replies', 'buttons'],
            onTap: () => showQuickActionOrderSheet(context),
          ),
        ],
      ),

      // 3. Talk & voice
      _SettingSection(
        id: 'voice',
        title: 'Talk & voice',
        allowReset: true,
        onReset: s == null
            ? null
            : () async {
                await s.setVoiceCommandsEnabled(true);
                await s.setWakePhraseEnabled(false);
                await s.setHearRoadReports(true);
                await s.setHearVoiceNotes(true);
                await s.setVoiceLanguageCode('en-IN');
                await s.setHardwarePtt(false);
              },
        entries: [
          if (s != null) ...[
            _SettingEntry(
              id: 'voice',
              rowKey: 'settings_voice',
              icon: Icons.record_voice_over_rounded,
              title: 'Voice & alerts',
              valueLine: s.voiceCommandsEnabled ? 'Commands & road reports on' : 'Off',
              changedByYou: voiceCustomized,
              keywords: const ['intercom', 'walkie', 'helmet', 'earbuds', 'bluetooth', 'spoken'],
              onTap: () => VoiceSettingsScreen.open(context),
            ),
            _SettingEntry(
              id: 'ptt',
              rowKey: 'settings_ptt',
              icon: Icons.headset_mic_outlined,
              title: 'Headset PTT',
              valueLine: s.hardwarePtt ? 'Hardware volume/media button' : 'Screen button only',
              changedByYou: s.hardwarePtt,
              keywords: const ['sena', 'cardo', 'remote', 'mic', 'walkie'],
              switchValue: s.hardwarePtt,
              onSwitchChanged: s.setHardwarePtt,
            ),
          ],
        ],
      ),

      // 4. Maps & offline
      _SettingSection(
        id: 'offline',
        title: 'Maps & offline',
        allowReset: true,
        onReset: s == null
            ? null
            : () async {
                await s.setLowData(false);
                await s.setMapAroundMe(true);
                await s.setMapAroundMeMobile(false);
              },
        entries: [
          if (s != null) ...[
            _SettingEntry(
              id: 'offline_map',
              rowKey: 'settings_offline_map',
              icon: Icons.download_for_offline_rounded,
              title: 'Offline maps',
              valueLine: s.mapAroundMe ? (s.mapAroundMeMobile ? 'Auto-save (Wi-Fi + mobile)' : 'Auto-save on Wi-Fi') : 'Manual downloads only',
              changedByYou: offlineCustomized,
              keywords: const ['no signal', 'dead zone', 'map pack', 'tiles', 'corridor'],
              onTap: () => widget.v362 ? SetOfflineMapsV362Screen.open(context) : MapAroundMeSheet.show(context),
            ),
            _SettingEntry(
              id: 'data_saver',
              rowKey: 'settings_data_saver',
              icon: Icons.data_saver_on_rounded,
              title: 'Data saver',
              valueLine: s.lowData ? 'On (lower map & voice data)' : 'Off',
              changedByYou: s.lowData,
              keywords: const ['low data', 'bandwidth', 'cellular', 'offline', 'no data'],
              switchValue: s.lowData,
              onSwitchChanged: s.setLowData,
            ),
          ],
        ],
      ),

      // 5. Notifications
      if (push != null && push.available)
        _SettingSection(
          id: 'notifications',
          title: 'Notifications',
          allowReset: false,
          entries: [
            _SettingEntry(
              id: 'notifications',
              rowKey: 'settings_notifications',
              icon: Icons.notifications_active_rounded,
              title: 'Notifications & quiet hours',
              valueLine: notifPrefs?.prefs.summary ?? 'Safety alerts always on',
              keywords: const ['alerts', 'push', 'quiet', 'mute', 'sound'],
              onTap: () => NotificationSettingsScreen.open(context),
            ),
          ],
        ),

      // 6. Account & privacy
      _SettingSection(
        id: 'account_privacy',
        title: 'Account & privacy',
        allowReset: true,
        onReset: () async {
          await s?.setLanguage(AppLanguage.system);
          await theme?.setPreference(ThemePreference.system);
          if (appLock != null && appLock.enabled) {
            await appLock.setEnabled(false);
          }
          if (friends != null && publicLeaderboard != null && !publicLeaderboard) {
            await friends.setPublicLeaderboard(true);
          }
        },
        entries: [
          if (appLock != null)
            _SettingEntry(
              id: 'app_lock',
              rowKey: 'settings_app_lock',
              icon: Icons.fingerprint_rounded,
              title: 'App lock',
              valueLine: appLock.enabled ? SettingsScreen.appLockDelayLabel(appLock.delayMinutes) : 'Off',
              changedByYou: appLock.enabled,
              keywords: const ['pin', 'fingerprint', 'biometric', 'lock'],
              // v3.62 wave 6: the row opens Set_AppLock (the same switch and timing there).
              onTap: widget.v362 ? () => SetAppLockV362Screen.open(context) : null,
              switchValue: widget.v362 ? null : appLock.enabled,
              onSwitchChanged: widget.v362
                  ? null
                  : (on) async {
                      final err = await appLock.setEnabled(on);
                      if (err != null) widget.onSay(err);
                    },
            ),
          if (appLock != null && appLock.enabled && !widget.v362)
            _SettingEntry(
              id: 'app_lock_delay',
              rowKey: 'settings_app_lock_delay',
              icon: Icons.timer_outlined,
              title: 'Lock timing',
              valueLine: SettingsScreen.appLockDelayLabel(appLock.delayMinutes),
              keywords: const ['delay', 'lock', 'timeout'],
              onTap: () => widget.onPickLockDelay(appLock),
            ),
          if (theme != null)
            _SettingEntry(
              id: 'appearance',
              rowKey: 'settings_appearance',
              icon: Icons.palette_outlined,
              title: 'Appearance',
              valueLine: AppearanceSheet.summary(theme),
              changedByYou: theme.preference != ThemePreference.system,
              keywords: const ['dark mode', 'light mode', 'theme', 'night'],
              onTap: () => widget.v362 ? SetLanguageV362Screen.open(context) : AppearanceSheet.show(context),
            ),
          if (s != null)
            _SettingEntry(
              id: 'language',
              rowKey: 'language',
              icon: Icons.translate_rounded,
              title: 'App language',
              valueLine: s.language.label,
              changedByYou: s.language != AppLanguage.system,
              keywords: const ['hindi', 'telugu', 'english', 'translate', 'locale'],
              trailingWidget: SizedBox(
                width: 112,
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<AppLanguage>(
                    key: const ValueKey('language'),
                    value: s.language,
                    isExpanded: true,
                    isDense: true,
                    dropdownColor: AppTheme.card,
                    borderRadius: Radii.mdAll,
                    style: AppText.body.copyWith(color: AppTheme.muted),
                    alignment: AlignmentDirectional.centerEnd,
                    items: [
                      for (final l in AppLanguage.values)
                        DropdownMenuItem(
                          value: l,
                          child: Text(l.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (l) {
                      if (l != null) s.setLanguage(l);
                    },
                  ),
                ),
              ),
            ),
          // v3.62 Rewards and patches (board Set_Rewards): only while the admin switch `roadCred` is on.
          if (context.featureOn(FeatureFlagsService.roadCredFlag))
            _SettingEntry(
              id: 'rewards',
              rowKey: 'settings_rewards',
              icon: Icons.military_tech_rounded,
              title: SetRewardsScreen.rowTitle,
              valueLine: SetRewardsScreen.rowSubtitle,
              keywords: const ['road cred', 'road points', 'patches', 'badges', 'level', 'who sees my riding'],
              onTap: () => SetRewardsScreen.open(context),
            ),
          if (friends != null && publicLeaderboard != null)
            _SettingEntry(
              id: 'public_leaderboard',
              rowKey: 'settings_public_leaderboard',
              icon: Icons.emoji_events_rounded,
              title: 'Public leaderboard',
              valueLine: publicLeaderboard ? 'Visible on leaderboards' : 'Hidden',
              changedByYou: !publicLeaderboard,
              keywords: const ['score', 'rank', 'privacy'],
              switchValue: publicLeaderboard,
              onSwitchChanged: (v) async {
                final err = await friends.setPublicLeaderboard(v);
                if (err != null) widget.onSay(err);
              },
            ),
          _SettingEntry(
            id: 'privacy_terms',
            rowKey: 'settings_privacy_terms',
            icon: Icons.privacy_tip_outlined,
            title: 'Privacy & terms',
            valueLine: 'Data policy & terms',
            keywords: const ['privacy', 'policy', 'terms', 'data'],
            onTap: () => PrivacyTermsSheet.show(context, meta),
          ),
          _SettingEntry(
            id: 'diagnostics',
            rowKey: 'settings_diagnostics',
            icon: Icons.build_circle_outlined,
            title: 'Diagnostics',
            valueLine: 'Logs & device checks',
            keywords: const ['debug', 'logs', 'gps'],
            onTap: () => _push(const DiagnosticsScreen()),
          ),
          // v3.62 QA fix: "sign out" / "log out" found nothing here. Sign out lives on My profile (with its confirm
          // step); the search row opens My profile and never signs out by itself.
          _SettingEntry(
            id: 'sign_out',
            rowKey: 'settings_sign_out',
            icon: Icons.logout_rounded,
            title: AccountScreen.signOutTitle,
            valueLine: 'On My profile',
            keywords: const ['sign out', 'signout', 'log out', 'logout', 'log off', 'sign off', 'switch account'],
            searchOnly: true,
            onTap: () => RiderHomeScreen.hasShell(context) ? RiderHomeScreen.selectTab(context, HomeTab.profile) : _push(const AccountScreen()),
          ),
        ],
      ),

      // 7. Plan
      _SettingSection(
        id: 'plan',
        title: 'Plan',
        allowReset: false,
        entries: [
          _SettingEntry(
            id: 'your_plan',
            rowKey: 'settings_your_plan',
            icon: Icons.card_membership_rounded,
            title: 'Your plan',
            valueLine: 'Membership & feature access',
            keywords: const ['plan', 'subscription', 'pass'],
            onTap: () => _push(const MembershipDashboardScreen()),
          ),
        ],
      ),

      // 8. Help
      _SettingSection(
        id: 'help',
        title: 'Help',
        allowReset: false,
        entries: [
          _SettingEntry(
            id: 'features_guide',
            rowKey: 'settings_features_guide',
            icon: Icons.auto_awesome_outlined,
            title: 'Features guide',
            valueLine: 'Everything CoRoute does',
            keywords: const ['guide', 'help', 'features'],
            onTap: () => _push(const FeaturesGuideScreen()),
          ),
          _SettingEntry(
            id: 'send_feedback',
            rowKey: 'settings_send_feedback',
            icon: Icons.feedback_outlined,
            title: 'Send feedback',
            valueLine: 'Report a problem or idea',
            keywords: const ['support', 'feedback', 'bug', 'contact'],
            onTap: () => RateAndFeedback.openFeedback(context),
          ),
        ],
      ),
    ];
  }

  /// v3.62 Set_Home top: "Tune the machine" and who is signed in, with the level chip while `roadCred` is on.
  Widget _v362Top(AuthService? auth, String? profileName, [String? avatarUrl]) {
    final name = (profileName ?? '').trim().isNotEmpty ? profileName!.trim() : (auth?.currentUserName ?? '').trim();
    return Column(key: const Key('settings_v362_top'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OsHero(kicker: osT('v362.set.home.kicker'), title: osT('v362.set.home.title'), sub: osT('v362.set.home.sub'), icon: Icons.tune_rounded),
      if (name.isNotEmpty) ...[
        const SizedBox(height: Space.s12),
        // v3.62 polish: the same avatar as Home and Profile (photo or initials), and the card opens My profile.
        DsCard(
          key: const Key('settings_v362_rider'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          semanticsLabel: 'My profile, $name',
          onTap: () => RiderHomeScreen.hasShell(context) ? RiderHomeScreen.selectTab(context, HomeTab.profile) : _push(const AccountScreen()),
          child: Row(children: [
            UserAvatar(label: name, avatarUrl: avatarUrl, size: 40, filled: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
                const HtLevelChip(),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ]),
        ),
      ],
    ]);
  }
}

class _SettingsSearchTile extends StatelessWidget {
  final _SettingEntry entry;
  final bool highlighted;

  const _SettingsSearchTile({
    super.key,
    required this.entry,
    required this.highlighted,
  });

  @override
  Widget build(BuildContext context) {
    final switchVal = entry.switchValue;
    final onSwitch = entry.onSwitchChanged;
    final isSwitch = switchVal != null && onSwitch != null;

    return HighlightPulse(
      active: highlighted,
      borderRadius: Radii.smAll,
      child: InkWell(
        key: entry.trailingWidget == null ? ValueKey(entry.rowKey) : ValueKey('${entry.rowKey}_row'),
        onTap: isSwitch ? () => onSwitch(!switchVal) : entry.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            children: [
              Icon(entry.icon, size: 22, color: AppTheme.accentText),
              const SizedBox(width: Space.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (entry.changedByYou)
                          Container(
                            key: Key('settings_changed_${entry.id}'),
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.tint,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Changed by you',
                              maxLines: 1,
                              style: AppText.caption.copyWith(
                                color: AppTheme.accentText,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.valueLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                  ],
                ),
              ),
              if (entry.trailingWidget != null) ...[
                const SizedBox(width: Space.s8),
                entry.trailingWidget!,
              ] else if (isSwitch)
                Switch.adaptive(value: switchVal, onChanged: onSwitch)
              else
                Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}
