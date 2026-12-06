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
import '../onboarding_settings_v362/os_widgets_v362.dart';
import '../onboarding_settings_v362/profile_privacy_v362_screen.dart';
import '../onboarding_settings_v362/settings_v362_screens.dart';
import '../social/user_avatar.dart'; // v3.62 polish
import '../../data/services/home_v3_prefs.dart'; // v3.62 Home v3 layout
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../home_v3/home_v3_parts.dart' show V3Hero;
import '../layouts_v3/settings_profile/layout_picker_page.dart';
import '../layouts_v3/settings_profile/layouts_v3.dart';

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

  /// v3.62 Settings v2: a short status chip before the chevron ("Always on"). Shown only in the v2 layout.
  final String? badge;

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
    this.badge,
    this.badgeTone = OsChipTone.ok,
    this.opensDialog = false,
  });

  /// v3.62 layouts: the colour of [badge] ("New" is amber).
  final OsChipTone badgeTone;

  /// v3.62 QA: the row opens a dialog (no chevron, which promises a page).
  final bool opensDialog;

  _SettingEntry copyWith({String? title, String? valueLine, bool? changedByYou}) => _SettingEntry(
        id: id,
        rowKey: rowKey,
        icon: icon,
        title: title ?? this.title,
        valueLine: valueLine ?? this.valueLine,
        changedByYou: changedByYou ?? this.changedByYou,
        keywords: keywords,
        onTap: onTap,
        switchValue: switchValue,
        onSwitchChanged: onSwitchChanged,
        trailingWidget: trailingWidget,
        searchOnly: searchOnly,
        badge: badge,
        badgeTone: badgeTone,
        opensDialog: opensDialog,
      );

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

/// v3.62 Settings v2 (board Set_Home_v2): one card of the calmer Settings home. [items] are entry ids, or
/// `group:<id>` for a row that opens a [SettingsV2Group] one level down.
class SettingsV2Card {
  final String id;
  final String title;
  final IconData icon;
  final List<String> items;
  const SettingsV2Card(this.id, this.title, this.icon, this.items);
}

/// v3.62 Settings v2: a group page one level down (Ride defaults, Maps & offline, Help & about, Reset to defaults).
class SettingsV2Group {
  final String id;
  final String title;
  final IconData icon;
  final List<String> entryIds;

  /// The "Reset to defaults" page: the section resets instead of entries (Safety is never reset).
  final bool resets;
  const SettingsV2Group(this.id, this.title, this.icon, this.entryIds, {this.resets = false});

  String get rowKey => 'settings_group_$id';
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
  /// v3.62 Settings v2 (board Set_Home_v2): with it on, an empty search shows the calmer home ([v2Cards]: no hero,
  /// the rider row, six cards) and the less-used rows one level down ([v2Groups]); off, the old layouts.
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

  // v3.62 Settings v2 (board Set_Home_v2, owner 4 Dec 2026: "so many settings, the layout was not looking good"): a
  // calmer home with six cards, Safety always first; the less-used rows move one level down. Nothing is removed and
  // search still covers every entry (a debug assert checks every entry has a place here).
  static const String v2RideDefaults = 'ride_defaults';
  static const String v2MapsOffline = 'maps_offline';
  static const String v2HelpAbout = 'help_about';
  static const String v2Reset = 'reset';

  static const List<SettingsV2Group> v2Groups = [
    SettingsV2Group(v2RideDefaults, 'Ride defaults', Icons.tune_rounded, ['garage', 'cockpit_left', 'quick_replies']),
    SettingsV2Group(v2MapsOffline, 'Maps & offline', Icons.map_rounded, ['offline_map', 'data_saver', 'nav_app']),
    SettingsV2Group(v2HelpAbout, 'Help & about', Icons.help_outline_rounded, ['features_guide', 'send_feedback', 'diagnostics']),
    SettingsV2Group(v2Reset, 'Reset to defaults', Icons.restart_alt_rounded, [], resets: true),
  ];

  static const List<SettingsV2Card> v2Cards = [
    SettingsV2Card('safety', 'Safety', Icons.shield_rounded, ['always_on', 'emergency_contact', 'safety_health', 'permissions', 'road_safety']),
    SettingsV2Card('riding', 'Riding', Icons.two_wheeler_rounded, ['group:$v2RideDefaults', 'fuel', 'voice', 'group:$v2MapsOffline']),
    SettingsV2Card('notifications', 'Notifications', Icons.notifications_active_rounded, ['notifications']),
    SettingsV2Card('privacy_account', 'Privacy & account', Icons.privacy_tip_rounded, ['who_sees_what', 'public_leaderboard', 'rewards', 'privacy_terms', 'your_plan', 'sign_out']),
    SettingsV2Card('devices', 'Devices', Icons.headset_mic_rounded, ['ptt']),
    SettingsV2Card('app', 'App', Icons.widgets_rounded, ['appearance', 'layout', 'language', 'app_lock', 'app_lock_delay', 'group:$v2HelpAbout', 'group:$v2Reset']),
  ];

  static SettingsV2Group? v2Group(String id) {
    for (final g in v2Groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  /// Every entry id of a card, with the group rows opened up (the search order of v2).
  static List<String> v2EntryIds(SettingsV2Card card) => [
        for (final item in card.items)
          if (item.startsWith('group:')) ...?v2Group(item.substring(6))?.entryIds else item,
      ];

  /// The group page an entry lives on, or null when it is on the home.
  static SettingsV2Group? v2GroupOf(String entryId) {
    for (final g in v2Groups) {
      if (g.entryIds.contains(entryId)) return g;
    }
    return null;
  }

  static const String v2AppearanceLanguageTitle = 'Appearance & language';
  static const String v2VoiceTitle = 'Voice & intercom';
  static const String v2ViewProfile = 'View profile';
  static const String v2ResetNote = 'Safety settings are never reset.';
  static const String v2ResetSub = 'Safety settings are never reset';
  static const String v2AlwaysOnBadge = 'Always on';

  /// v3.62 layouts: the chip on the new Layout row.
  static const String v2NewBadge = 'New';

  /// The Notifications row on a phone without push (no Play services): kept, with this line.
  static const String notificationsUnavailable = 'Notifications unavailable on this phone';

  @override
  State<SettingsSearchBody> createState() => _SettingsSearchBodyState();
}

/// The one list of Settings entries, shared by the Settings home and the v2 group pages, so a group page watches the
/// same services and its switches update at once.
mixin _SettingsIndex<T extends StatefulWidget> on State<T> {
  SettingsSearchBody get host;
  bool get v362Index;

  void _push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  List<_SettingSection> _index(BuildContext context) {
    final s = context.watch<SettingsService?>();
    final auth = context.watch<AuthService?>();
    final theme = context.watch<ThemeController?>();
    final friends = context.watch<FriendsService?>();
    final profile = friends?.profile;
    final push = context.watch<PushService?>();
    final appLock = context.watch<AppLockService?>();
    final notifPrefs = context.watch<NotificationPrefsService?>();
    final meta = context.watch<MetaService?>()?.meta;
    return _buildSections(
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
    // v3.62 Bold / Calm layouts (owner, 5 Dec 2026): the Layout row and its reset, only with the new layouts on.
    final layoutsOn = v362Index && layoutsV3On(context);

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
            onTap: host.onShowAlwaysOn,
            badge: SettingsSearchBody.v2AlwaysOnBadge,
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
              // v3.62 Settings v2: the Riding card names it for what riders look for (the intercom lives here).
              title: v362Index ? SettingsSearchBody.v2VoiceTitle : 'Voice & alerts',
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
              onTap: () => v362Index ? SetOfflineMapsV362Screen.open(context) : MapAroundMeSheet.show(context),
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

      // 5. Notifications (kept without push, for example a phone without Play services: the row says so)
      if (push != null)
        _SettingSection(
          id: 'notifications',
          title: 'Notifications',
          allowReset: false,
          entries: [
            _SettingEntry(
              id: 'notifications',
              rowKey: 'settings_notifications',
              icon: Icons.notifications_active_rounded,
              title: NotificationSettingsScreen.headerTitle, // v3.62 alerts vs notifications (search index entry only)
              valueLine: !push.available ? SettingsSearchBody.notificationsUnavailable : (notifPrefs?.prefs.summary ?? 'Safety alerts always on'),
              keywords: const ['notifications', 'push', 'quiet', 'quiet hours', 'mute', 'sound'],
              onTap: () => NotificationSettingsScreen.open(context),
            ),
          ],
        ),

      // 6. Account & privacy
      _SettingSection(
        id: 'account_privacy',
        title: 'Account & privacy',
        allowReset: true,
        // Language and look only: a reset never turns App lock off or makes the rider visible on the leaderboard.
        onReset: () async {
          await s?.setLanguage(AppLanguage.system);
          await theme?.setPreference(ThemePreference.system);
          // v3.62 layouts (owner, 5 Dec 2026): "Reset to defaults" puts the layout back to Bold too.
          if (layoutsOn) await AppLayoutStore.shared.resetToDefault();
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
              onTap: v362Index ? () => SetAppLockV362Screen.open(context) : null,
              switchValue: v362Index ? null : appLock.enabled,
              onSwitchChanged: v362Index
                  ? null
                  : (on) async {
                      final err = await appLock.setEnabled(on);
                      if (err != null) host.onSay(err);
                    },
            ),
          if (appLock != null && appLock.enabled && !v362Index)
            _SettingEntry(
              id: 'app_lock_delay',
              rowKey: 'settings_app_lock_delay',
              icon: Icons.timer_outlined,
              title: 'Lock timing',
              valueLine: SettingsScreen.appLockDelayLabel(appLock.delayMinutes),
              keywords: const ['delay', 'lock', 'timeout'],
              onTap: () => host.onPickLockDelay(appLock),
            ),
          if (theme != null)
            _SettingEntry(
              id: 'appearance',
              rowKey: 'settings_appearance',
              icon: Icons.palette_outlined,
              title: 'Appearance',
              valueLine: AppearanceSheet.summary(theme),
              changedByYou: theme.preference != ThemePreference.system,
              keywords: const ['dark mode', 'light mode', 'theme', 'night', 'text size', 'font size', 'bigger text', 'smaller text'], // v3.62 QA: Text size lives on this page
              onTap: () => v362Index ? SetLanguageV362Screen.open(context) : AppearanceSheet.show(context),
            ),
          // v3.62 Bold / Calm layouts (owner, 5 Dec 2026; canvas Layout_Picker): Settings → App → Layout opens the Layout
          // page (Bold default, Calm). Replaces the interim sheet row of the Home v3 build (one Layout row only).
          if (layoutsOn)
            _SettingEntry(
              id: 'layout',
              rowKey: 'settings_layout',
              icon: Icons.view_quilt_outlined,
              title: LayoutPickerPage.title,
              valueLine: AppLayoutStore.shared.layout.label,
              changedByYou: AppLayoutStore.shared.layout != AppLayout.bold,
              keywords: const ['layout', 'bold', 'calm', 'style', 'look', 'home', 'profile', 'ride style'],
              badge: SettingsSearchBody.v2NewBadge,
              badgeTone: OsChipTone.needed,
              onTap: () async {
                await AppLayoutStore.shared.useRider(auth?.currentUserId);
                if (!mounted) return;
                await LayoutPickerPage.open(context);
                if (mounted) setState(() {});
              },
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
              // v3.62 Settings v2: the row opens Set_LanguageUnits (the 112 dp dropdown cut the name at large text).
              onTap: v362Index ? () => SetLanguageV362Screen.open(context) : null,
              trailingWidget: v362Index ? null : SizedBox(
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
              keywords: const ['road cred', 'road points', 'patches', 'badges', 'level', 'who sees what'],
              onTap: () => SetRewardsScreen.open(context),
            ),
          // v3.62 QA: one leaderboard switch. With the redesign on it lives in "Who sees what" and this row opens it
          // (same label); off, the switch stays here.
          if (friends != null && publicLeaderboard != null)
            context.featureOn(FeatureFlagsService.redesignV362Flag)
                ? _SettingEntry(
                    id: 'public_leaderboard',
                    rowKey: 'settings_public_leaderboard',
                    icon: Icons.emoji_events_rounded,
                    title: ProfilePrivacyV362Screen.leaderboardLabel,
                    valueLine: '${publicLeaderboard ? 'On' : 'Off'} · in ${ProfilePrivacyV362Screen.title}',
                    changedByYou: !publicLeaderboard,
                    keywords: const ['score', 'rank', 'privacy', 'leaderboard', 'who sees what'],
                    onTap: () => ProfilePrivacyV362Screen.open(context),
                  )
                : _SettingEntry(
                    id: 'public_leaderboard',
                    rowKey: 'settings_public_leaderboard',
                    icon: Icons.emoji_events_rounded,
                    title: ProfilePrivacyV362Screen.leaderboardLabel,
                    valueLine: publicLeaderboard ? 'Visible on leaderboards' : 'Hidden',
                    changedByYou: !publicLeaderboard,
                    keywords: const ['score', 'rank', 'privacy', 'leaderboard'],
                    switchValue: publicLeaderboard,
                    onSwitchChanged: (v) async {
                      final err = await friends.setPublicLeaderboard(v);
                      if (err != null) host.onSay(err);
                    },
                  ),
          // v3.62 "Who sees what" (owner, 4 Dec 2026): the one profile privacy screen (redesign only).
          if (friends != null && context.featureOn(FeatureFlagsService.redesignV362Flag))
            _SettingEntry(
              id: 'who_sees_what',
              rowKey: 'settings_who_sees_what',
              icon: Icons.visibility_rounded,
              title: ProfilePrivacyV362Screen.title,
              valueLine: ProfilePrivacyV362Screen.subtitle,
              keywords: const ['privacy', 'profile', 'bio', 'city', 'ride stats', 'friends', 'garage', 'patches', 'who sees what', 'leaderboard', 'ride totals'],
              onTap: () => ProfilePrivacyV362Screen.open(context),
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
}

class _SettingsSearchBodyState extends State<SettingsSearchBody> with _SettingsIndex<SettingsSearchBody> {
  final TextEditingController _search = TextEditingController();
  final Map<String, GlobalKey> _rowKeys = {};
  String _query = '';
  String? _activeHighlightKey;

  @override
  SettingsSearchBody get host => widget;

  @override
  bool get v362Index => widget.v362;

  /// v3.62 Settings v2: the entries of the last build, by id (to find where a highlighted row lives).
  Map<String, _SettingEntry> _lastById = const {};

  /// v3.62 layouts: Bold / Calm per card (jump strip targets).
  final Map<String, GlobalKey> _cardKeys = {};

  void _onLayout() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    AppLayoutStore.shared.addListener(_onLayout);
    _activeHighlightKey = widget.initialHighlightKey;
    if (_activeHighlightKey != null) {
      // v3.62 Settings v2: the app language row is part of "Appearance & language" on the home.
      if (widget.v362 && _activeHighlightKey == 'language') _activeHighlightKey = 'settings_appearance';
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(_activeHighlightKey!));
    }
  }

  /// Scrolls to a highlighted row; in v2, opens its group page first when it lives one level down.
  void _reveal(String rowKey) {
    if (!mounted) return;
    if (widget.v362) {
      for (final e in _lastById.values) {
        if (e.rowKey != rowKey) continue;
        final g = SettingsSearchBody.v2GroupOf(e.id);
        if (g != null) {
          _openGroup(g, highlightKey: rowKey);
          return;
        }
      }
    }
    _scrollTo(rowKey);
  }

  void _openGroup(SettingsV2Group g, {String? highlightKey}) =>
      _push(_SettingsGroupPage(host: widget, group: g, highlightKey: highlightKey));

  @override
  void dispose() {
    AppLayoutStore.shared.removeListener(_onLayout);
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

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService?>();
    final profile = context.watch<FriendsService?>()?.profile;

    final synonyms = FindSynonymTable.expandTerms(_query.trim().toLowerCase());
    final index = _index(context);
    _lastById = {for (final sec in index) for (final e in sec.entries) e.id: e};
    assert(!widget.v362 || _v2Complete(_lastById.keys), 'a Settings entry has no place in SettingsSearchBody.v2Cards');
    // v3.62 Settings v2: an empty search shows the calmer home; a search lists matches under the v2 card names.
    final v2Home = widget.v362 && _query.trim().isEmpty;
    final sections = widget.v362 ? _v2SearchSections(_lastById) : index;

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
    // v3.62 QA: the pages one level down are found by their names ("reset", "defaults" found nothing).
    if (widget.v362 && _query.trim().isNotEmpty) {
      final q = _query.trim().toLowerCase();
      final pages = [
        for (final c in SettingsSearchBody.v2Cards)
          for (final r in _v2Rows(c, _lastById))
            if (r.id.startsWith('group_') && r.title.toLowerCase().contains(q)) r,
      ];
      if (pages.isNotEmpty) filtered.insert(0, _SettingSection(id: 'pages', title: 'Pages', entries: pages));
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    // v3.62 Bold / Calm layouts (owner, 5 Dec 2026): null = today's Settings v2 (switches off).
    final layout = widget.v362 && layoutsV3On(context) ? AppLayoutStore.shared.layout : null;
    final bold = layout == AppLayout.bold;
    final onHero = bold ? V3Hero.onHero : null;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 680,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                // v3.62 Bold: the top of the hero stays pinned (back, title, search: search is still first) while the
                // rest of the hero scrolls away under it.
                decoration: bold ? BoxDecoration(gradient: LayoutHeroV3.headGradient()) : null,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (bold)
                      HeroTopBarV3(key: const Key('settings_bold_top'), title: SettingsScreen.title, onBack: () => Navigator.maybePop(context))
                    else
                    DsScreenHeader(
                      title: SettingsScreen.title,
                      onBack: () => Navigator.maybePop(context),
                      // v3.62 QA: one way to search on the v3.62 Settings (the field below); the Find button stays on
                      // the older layout only.
                      trailing: context.featureOn('findAnything') && !widget.v362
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
                        color: bold ? V3Hero.glass() : AppTheme.card,
                        borderRadius: Radii.mdAll,
                        border: Border.all(color: bold ? V3Hero.glassBorder() : AppTheme.border),
                      ),
                      child: TextField(
                        key: const ValueKey('settings_search_input'),
                        controller: _search,
                        onChanged: (v) => setState(() => _query = v),
                        style: AppText.body.copyWith(color: onHero),
                        cursorColor: onHero,
                        decoration: InputDecoration(
                          hintText: 'Search settings (e.g. blood, offline, helmet)',
                          hintStyle: AppText.body.copyWith(color: bold ? V3Hero.onHeroSoft() : AppTheme.textFaint),
                          prefixIcon: Icon(Icons.search_rounded, color: onHero ?? AppTheme.accentText),
                          suffixIconColor: onHero,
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
                    if (v2Home && bold) ...[
                      SliverToBoxAdapter(child: _boldHero(auth, profile?.name, context.featureOn(FriendsService.photosFlag) ? profile?.avatarUrl : null, _lastById)),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                        sliver: SliverToBoxAdapter(child: _v2Home(_lastById, layout: layout, skipSafety: true)),
                      ),
                    ] else if (v2Home) ...[
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                        sliver: SliverToBoxAdapter(child: _v2Top(auth, profile?.name, context.featureOn(FriendsService.photosFlag) ? profile?.avatarUrl : null)),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                        sliver: SliverToBoxAdapter(child: _v2Home(_lastById, layout: layout)),
                      ),
                    ],
                    // v3.62 Set_Search: under an empty search, the line that SOS and crash detection have no switch.
                    if (!v2Home && filtered.isEmpty && widget.v362)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        sliver: SliverToBoxAdapter(
                          child: Text(osT('v362.set.search.noSwitch'), key: const Key('settings_v362_no_switch'), textAlign: TextAlign.center, style: AppText.caption),
                        ),
                      ),
                    if (v2Home)
                      const SliverToBoxAdapter(child: SizedBox.shrink())
                    else if (filtered.isEmpty)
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
                                          v2: widget.v362,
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

  /// v3.62 Settings v2 top (board Set_Home_v2): no hero any more, only who is signed in: the same avatar as Home and
  /// Profile (photo or initials), the name and "View profile"; the row opens My profile.
  Widget _v2Top(AuthService? auth, String? profileName, [String? avatarUrl, bool onHero = false]) {
    final name = (profileName ?? '').trim().isNotEmpty ? profileName!.trim() : (auth?.currentUserName ?? '').trim();
    return Column(key: const Key('settings_v362_top'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (name.isNotEmpty)
        DsCard(
          key: const Key('settings_v362_rider'),
          // v3.62 Bold: the rider row is glass on the hero.
          color: onHero ? V3Hero.glass() : null,
          borderColor: onHero ? V3Hero.glassBorder() : null,
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          semanticsLabel: 'My profile, $name. ${SettingsSearchBody.v2ViewProfile}',
          onTap: () => RiderHomeScreen.hasShell(context) ? RiderHomeScreen.selectTab(context, HomeTab.profile) : _push(const AccountScreen()),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              UserAvatar(label: name, avatarUrl: avatarUrl, size: 40, filled: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(color: onHero ? V3Hero.onHero : null)),
                  Text(
                    SettingsSearchBody.v2ViewProfile,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: onHero ? V3Hero.onHero : AppTheme.accentText, fontWeight: FontWeight.w700),
                  ),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: onHero ? V3Hero.onHero : AppTheme.muted),
            ]),
          ),
        ),
    ]);
  }

  /// Every entry id has a place in the v2 cards (so search, the home and Find anything reach it).
  static bool _v2Complete(Iterable<String> ids) {
    final placed = {for (final c in SettingsSearchBody.v2Cards) ...SettingsSearchBody.v2EntryIds(c)};
    return ids.every(placed.contains);
  }

  /// The search sections of v2: the card names, with the group rows opened up.
  static List<_SettingSection> _v2SearchSections(Map<String, _SettingEntry> byId) => [
        for (final c in SettingsSearchBody.v2Cards)
          _SettingSection(id: c.id, title: c.title, entries: [
            for (final id in SettingsSearchBody.v2EntryIds(c))
              if (byId[id] != null) byId[id]!,
          ]),
      ];

  /// The rows of one v2 card on the home: its entries (never the search-only ones), "Appearance & language" as one
  /// row, and one row per group page (with the names of what is inside).
  List<_SettingEntry> _v2Rows(SettingsV2Card card, Map<String, _SettingEntry> byId) {
    final rows = <_SettingEntry>[];
    for (final item in card.items) {
      if (item.startsWith('group:')) {
        final g = SettingsSearchBody.v2Group(item.substring(6));
        if (g == null) continue;
        final inside = [for (final id in g.entryIds) if (byId[id] != null && !byId[id]!.searchOnly) byId[id]!];
        if (!g.resets && inside.isEmpty) continue;
        rows.add(_SettingEntry(
          id: 'group_${g.id}',
          rowKey: g.rowKey,
          icon: g.icon,
          title: g.title,
          valueLine: g.resets ? SettingsSearchBody.v2ResetSub : inside.map((e) => e.title).join(', '),
          changedByYou: inside.any((e) => e.changedByYou),
          onTap: () => _openGroup(g),
        ));
        continue;
      }
      final e = byId[item];
      if (e == null || e.searchOnly) continue;
      if (item == 'language' && byId['appearance'] != null) continue; // shown in "Appearance & language"
      if (item == 'appearance' && byId['language'] != null) {
        final lang = byId['language']!;
        rows.add(e.copyWith(
          title: SettingsSearchBody.v2AppearanceLanguageTitle,
          valueLine: '${e.valueLine} · ${lang.valueLine}',
          changedByYou: e.changedByYou || lang.changedByYou,
        ));
        continue;
      }
      rows.add(e);
    }
    return rows;
  }

  static const List<String> _numberWords = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine'];

  /// v3.62 Settings · Bold (canvas Settings_Bold): the hero under the pinned top (the rider row, "Tune the machine")
  /// with the Safety card on its edge.
  Widget _boldHero(AuthService? auth, String? profileName, String? avatarUrl, Map<String, _SettingEntry> byId) {
    const overlap = 48.0;
    final safety = SettingsSearchBody.v2Cards.first;
    final safetyRows = _v2Rows(safety, byId);
    final n = SettingsSearchBody.v2Cards.where((c) => _v2Rows(c, byId).isNotEmpty).length;
    final count = n < _numberWords.length ? _numberWords[n] : '$n';
    return Column(key: const Key('settings_bold_hero'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutHeroV3(
        tail: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        bottomInset: safetyRows.isEmpty ? 0 : overlap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _v2Top(auth, profileName, avatarUrl, true),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text('Tune the machine', style: AppText.headline.copyWith(fontSize: 32, height: 1.1, color: V3Hero.onHero)),
          ),
          const SizedBox(height: 4),
          Text('$count cards. Safety comes first.', style: AppText.label.copyWith(color: V3Hero.onHeroSoft())),
        ]),
      ),
      if (safetyRows.isNotEmpty)
        Transform.translate(
          offset: const Offset(0, -overlap),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _layoutCard(safety, safetyRows, AppLayout.bold)),
        ),
    ]);
  }

  GlobalKey _cardKeyFor(String id) => _cardKeys.putIfAbsent(id, () => GlobalKey());

  /// One card of the Bold / Calm home (same rows, keys and actions as today's card).
  Widget _layoutCard(SettingsV2Card card, List<_SettingEntry> rows, AppLayout layout) {
    final bold = layout == AppLayout.bold;
    final always = card.id == 'safety' ? rows.where((r) => r.id == 'always_on').firstOrNull : null;
    final rest = [for (final r in rows) if (r != always) r];
    Widget alwaysOn(_SettingEntry e) => KeyedSubtree(
          key: _keyFor(e.rowKey),
          child: HighlightPulse(
            active: _activeHighlightKey == e.rowKey,
            borderRadius: Radii.lgAll,
            child: AlwaysOnCardV3(
              bold: bold,
              title: e.title,
              value: e.valueLine,
              badge: e.badge ?? SettingsSearchBody.v2AlwaysOnBadge,
              onTap: e.onTap,
              tapKey: ValueKey(e.rowKey),
            ),
          ),
        );
    final list = Column(children: [
      for (var i = 0; i < rest.length; i++) ...[
        if (i > 0) Divider(height: 1, color: AppTheme.border),
        _SettingsSearchTile(
          key: _keyFor(rest[i].rowKey),
          entry: rest[i],
          highlighted: _activeHighlightKey == rest[i].rowKey,
          v2: true,
          plainIcon: !bold,
        ),
      ],
    ]);
    final Widget body;
    if (bold) {
      body = DsCard(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        radius: 22,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (card.id == 'safety')
            LayoutBandV3(card.title, color: AppTheme.success)
          else
            BoldCardHeaderV3(icon: card.icon, title: card.title),
          if (always != null) ...[alwaysOn(always), const SizedBox(height: 4)],
          list,
        ]),
      );
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBandV3(card.title),
        if (always != null) ...[alwaysOn(always), const SizedBox(height: Space.s8)],
        if (rest.isNotEmpty) DsCard(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2), child: list),
      ]);
    }
    return KeyedSubtree(key: _cardKeyFor(card.id), child: KeyedSubtree(key: Key('settings_v2_card_${card.id}'), child: body));
  }

  void _jumpTo(String cardId) {
    final c = _cardKeys[cardId]?.currentContext;
    if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250), alignment: 0.05);
  }

  /// The calmer home: at most six cards, Safety first, each with an icon header and no Reset link.
  /// v3.62 layouts: [layout] Bold (icon tiles, jump strip; Safety drawn on the hero when [skipSafety]) or Calm (bands,
  /// the teal Always-on card); null = today's v2 home.
  Widget _v2Home(Map<String, _SettingEntry> byId, {AppLayout? layout, bool skipSafety = false}) {
    if (layout != null) {
      final cards = [
        for (final c in SettingsSearchBody.v2Cards)
          if (_v2Rows(c, byId) case final rows when rows.isNotEmpty) (c, rows),
      ];
      final note = Text(osT('v362.set.search.noSwitch'), key: const Key('settings_v2_safety_note'), style: AppText.caption);
      final bold = layout == AppLayout.bold;
      final others = [for (final c in cards) if (c.$1.id != 'safety') c.$1];
      return Column(key: Key('settings_v2_home_${layout.name}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (card, rows) in cards) ...[
          if (card.id == 'safety' && skipSafety)
            note
          else ...[
            Padding(padding: EdgeInsets.only(top: bold ? Space.s12 : Space.s16), child: _layoutCard(card, rows, layout)),
            if (card.id == 'safety') ...[const SizedBox(height: Space.s8), note],
          ],
          if (card.id == 'safety' && bold) ...[
            const SizedBox(height: Space.s12),
            JumpStripV3(items: [for (final c in others) (c.id, c.title, c.icon)], onJump: _jumpTo),
          ],
        ],
      ]);
    }
    return Column(key: const Key('settings_v2_home'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final card in SettingsSearchBody.v2Cards)
        if (_v2Rows(card, byId) case final rows when rows.isNotEmpty)
          Padding(
            key: Key('settings_v2_card_${card.id}'),
            padding: const EdgeInsets.only(top: Space.s16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _V2CardHeader(icon: card.icon, title: card.title),
              const SizedBox(height: Space.s8),
              DsCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Column(children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: AppTheme.border),
                    _SettingsSearchTile(
                      key: _keyFor(rows[i].rowKey),
                      entry: rows[i],
                      highlighted: _activeHighlightKey == rows[i].rowKey,
                      v2: true,
                    ),
                  ],
                ]),
              ),
              if (card.id == 'safety') ...[
                const SizedBox(height: Space.s8),
                Text(osT('v362.set.search.noSwitch'), key: const Key('settings_v2_safety_note'), style: AppText.caption),
              ],
            ]),
          ),
    ]);
  }
}

/// v3.62 Settings v2: a card title with its icon (a TalkBack heading).
class _V2CardHeader extends StatelessWidget {
  const _V2CardHeader({required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      label: title,
      excludeSemantics: true,
      child: Row(children: [
        Icon(icon, size: 18, color: AppTheme.accentText),
        const SizedBox(width: Space.s8),
        Flexible(child: DsSectionHeader(title)),
      ]),
    );
  }
}

/// v3.62 Settings v2: a group page one level down (board Set_Home_v2_More). It builds the same entries as the home
/// (same services, keys and actions) and shows only its own; "Reset to defaults" lists the section resets instead.
class _SettingsGroupPage extends StatefulWidget {
  const _SettingsGroupPage({required this.host, required this.group, this.highlightKey});
  final SettingsSearchBody host;
  final SettingsV2Group group;
  final String? highlightKey;

  @override
  State<_SettingsGroupPage> createState() => _SettingsGroupPageState();
}

class _SettingsGroupPageState extends State<_SettingsGroupPage> with _SettingsIndex<_SettingsGroupPage> {
  @override
  SettingsSearchBody get host => widget.host;

  @override
  bool get v362Index => true;

  /// What each section reset puts back (Safety is never reset).
  static const Map<String, String> _resetWhat = {
    'riding': 'Fuel, left-hand cockpit, navigation app',
    'voice': 'Voice commands, headset PTT',
    'offline': 'Offline maps, data saver',
    'account_privacy': 'Language, look (app lock and leaderboard stay as they are)',
  };

  /// v3.62 layouts (owner, 5 Dec 2026): with the new layouts on, the Account & privacy reset puts the layout back to
  /// Bold too, and says so.
  String? _resetWhatOf(String id) => id == 'account_privacy' && layoutsV3On(context)
      ? 'Language, look and layout (back to Bold; app lock and leaderboard stay as they are)'
      : _resetWhat[id];

  /// Asks before a section reset, naming what changes. True = reset.
  Future<bool> _confirmReset(String title, String what) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('settings_reset_confirm'),
        title: Text('Reset ${title.toLowerCase()}?'),
        content: Text('This puts back the defaults for: $what. Safety settings are never reset.'),
        actions: [
          TextButton(key: const Key('settings_reset_cancel'), onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(key: const Key('settings_reset_ok'), onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Reset')),
        ],
      ),
    );
    return ok ?? false;
  }

  List<_SettingEntry> _resetRows(List<_SettingSection> index) => [
        for (final sec in index)
          if (sec.allowReset && sec.onReset != null && sec.id != 'safety')
            _SettingEntry(
              id: 'reset_${sec.id}',
              rowKey: 'settings_reset_${sec.id}',
              icon: Icons.restart_alt_rounded,
              title: 'Reset ${sec.title.toLowerCase()}',
              valueLine: _resetWhatOf(sec.id) ?? sec.title,
              opensDialog: true,
              onTap: () async {
                if (!await _confirmReset(sec.title, _resetWhatOf(sec.id) ?? sec.title)) return;
                await sec.onReset!();
                // v3.62 QA: the confirmation on this page (the Settings screen's own messenger sat under it).
                if (mounted) {
                  setState(() {});
                  showAppToast(context, '${sec.title} reset to defaults');
                }
              },
            ),
      ];

  @override
  Widget build(BuildContext context) {
    final index = _index(context);
    final byId = {for (final sec in index) for (final e in sec.entries) e.id: e};
    final g = widget.group;
    final rows = g.resets
        ? _resetRows(index)
        : [for (final id in g.entryIds) if (byId[id] != null && !byId[id]!.searchOnly) byId[id]!];
    return OsPage(
      pageKey: Key('settings_group_page_${g.id}'),
      title: g.title,
      children: [
        // v3.62 QA: the page title once (a section label with the same words repeated it).
        const SizedBox(height: Space.s8),
        DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Column(children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, color: AppTheme.border),
              _SettingsSearchTile(entry: rows[i], highlighted: widget.highlightKey == rows[i].rowKey, v2: true),
            ],
          ]),
        ),
        if (g.resets) ...[
          const SizedBox(height: Space.s8),
          Text(SettingsSearchBody.v2ResetNote, key: const Key('settings_v2_reset_note'), style: AppText.caption),
        ],
      ],
    );
  }
}

class _SettingsSearchTile extends StatelessWidget {
  final _SettingEntry entry;
  final bool highlighted;

  /// v3.62 Settings v2: the icon on a soft tile, the status chip, a two-line value and one TalkBack node per row.
  final bool v2;

  const _SettingsSearchTile({
    super.key,
    required this.entry,
    required this.highlighted,
    this.v2 = false,
    this.plainIcon = false,
  });

  /// v3.62 Calm layout: the plain icon (no soft tile) with the v2 row.
  final bool plainIcon;

  @override
  Widget build(BuildContext context) {
    final switchVal = entry.switchValue;
    final onSwitch = entry.onSwitchChanged;
    final isSwitch = switchVal != null && onSwitch != null;

    final badge = entry.badge;
    final tile = HighlightPulse(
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
              if (v2 && !plainIcon)
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: AppTheme.accentText.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                  child: Icon(entry.icon, size: 20, color: AppTheme.accentText),
                )
              else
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
                      maxLines: v2 ? 2 : 1,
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
              else ...[
                if (v2 && badge != null) ...[
                  const SizedBox(width: Space.s8),
                  Flexible(child: OsChip(badge, tone: entry.badgeTone)),
                ],
                if (!entry.opensDialog) Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
              ],
            ],
          ),
        ),
      ),
    );
    return v2 ? MergeSemantics(child: tile) : tile;
  }
}
