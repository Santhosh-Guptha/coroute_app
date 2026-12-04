import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/medical_info.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/meta_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/finding/find_anything_index.dart';
import '../account/account_screen.dart';
import '../account/appearance_sheet.dart';
import '../account/privacy_terms_sheet.dart';
import '../analytics/ride_analytics_screen.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import '../explore/explore_screen.dart';
import '../home/ride_start_view.dart';
import '../home_trips_v362/explore_v362_screen.dart' show exploreTabFor;
import '../report/trip_report_screen.dart';
import '../rider/rider_home_screen.dart' show HomeTab, RiderHomeScreen;
import '../rider/trip_history_screen.dart';
import '../rides/ride_kind_picker_screen.dart';
import '../safety/safety_card_sheet.dart';
import '../score/leaderboard_screen.dart';
import '../settings/diagnostics_screen.dart';
import '../settings/feature_catalog.dart';
import '../settings/features_guide_screen.dart';
import '../settings/map_around_me_sheet.dart';
import '../settings/notification_settings_screen.dart';
import '../notifications/notification_center_screen.dart';
import '../onboarding_settings_v362/profile_privacy_v362_screen.dart' show ProfilePrivacyV362Screen;
import '../alerts/alerts_screen.dart';
import '../settings/road_safety_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/voice_settings_screen.dart';
import '../social/crew_detail_screen.dart';
import '../social/people_screen.dart';
import '../subscription/membership_dashboard_screen.dart';
import '../trip_planner/trip_planner_screen.dart';
import '../trips/my_trips_screen.dart';
import '../trips/trip_page_screen.dart';
import '../widgets/emergency_sos_sheet.dart';
import '../engagement/rate_and_feedback.dart';
import '../../core/ui/pressable.dart' show showAppToast;

/// Builds the full local search catalog and resolves item icons & destinations.
class FindAnythingCatalog {
  FindAnythingCatalog._();

  static const Map<String, IconData> _entryIcons = {
    'action:sos': Icons.sos_rounded,
    'action:safety_card': Icons.badge_rounded,
    'action:start_ride': Icons.two_wheeler_rounded,
    'action:join_ride': Icons.group_add_rounded,
    'action:plan_trip': Icons.event_available_rounded,
    'action:my_trips': Icons.event_note_rounded,
    'action:checklist': Icons.checklist_rounded,
    'action:explore': Icons.explore_rounded,
    'action:analytics': Icons.insights_rounded,
    'action:leaderboard': Icons.emoji_events_rounded,
    'action:features_guide': Icons.auto_awesome_outlined,
    'action:feedback': Icons.help_outline_rounded,
    'action:diagnostics': Icons.build_circle_outlined,
    'setting:crash_detection': Icons.car_crash_outlined,
    'setting:safety_health': Icons.health_and_safety_outlined,
    'setting:emergency_contact': Icons.contact_emergency_rounded,
    'setting:road_safety': Icons.shield_outlined,
    'setting:voice': Icons.record_voice_over_rounded,
    'setting:data_saver': Icons.data_saver_on_rounded,
    'setting:offline_map': Icons.download_for_offline_rounded,
    'setting:notifications': Icons.notifications_active_rounded,
    'action:notification_center': Icons.notifications_none_rounded,
    'action:ride_alerts': Icons.warning_amber_rounded,
    'setting:language': Icons.translate_rounded,
    'setting:appearance': Icons.palette_outlined,
    'setting:app_lock': Icons.fingerprint_rounded,
    'setting:privacy_terms': Icons.privacy_tip_outlined,
    'setting:public_leaderboard': Icons.leaderboard_rounded,
    'setting:who_sees_what': Icons.visibility_rounded, // v3.62
    'setting:garage': Icons.two_wheeler_rounded,
    'setting:fuel': Icons.local_gas_station_outlined,
    'setting:permissions': Icons.verified_user_outlined,
    'setting:your_plan': Icons.card_membership_rounded,
  };

  /// Returns an icon matching [entry].
  static IconData iconFor(FindEntry entry) {
    final mapped = _entryIcons[entry.id];
    if (mapped != null) return mapped;
    if (entry.source == FindSourceKind.feature && entry.target.itemId != null) {
      for (final f in featureCatalog) {
        if (f.id == entry.target.itemId) return f.icon;
      }
    }
    return switch (entry.source) {
      FindSourceKind.feature => Icons.auto_awesome_outlined,
      FindSourceKind.setting => Icons.tune_rounded,
      FindSourceKind.action => Icons.bolt_rounded,
      FindSourceKind.trip => Icons.route_rounded,
      FindSourceKind.crew => Icons.groups_2_outlined,
    };
  }

  /// Builds all searchable entries from static catalogs + offline/local provider state.
  static List<FindEntry> build({
    TripPlansService? tripPlans,
    TripStorageService? tripStorage,
    CrewsService? crews,
    FeatureFlagsService? flags,
  }) {
    bool isFlagOn(String id) => flags?.isOn(id) ?? FeatureFlagsService.on(id);
    final entries = <FindEntry>[
      // Core settings entries (indexed directly so breadcrumb says exact Settings section)
      const FindEntry(
        id: 'setting:crash_detection',
        title: 'Crash detection',
        subtitle: 'Always-on impact detection and 30-second alarm countdown.',
        breadcrumb: 'Settings > Safety',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_always_on'),
        keywords: ['crash', 'fall', 'accident', 'impact', 'sensor', 'always on'],
      ),
      const FindEntry(
        id: 'setting:emergency_contact',
        title: 'Emergency contact & Medical ID',
        subtitle: 'Set emergency phone contact, blood group, allergies and donor notes.',
        breadcrumb: 'Settings > Safety',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_emergency_contact'),
        keywords: ['blood', 'allergy', 'allergies', 'medical', 'donor', 'sos contact', 'ice', 'family'],
      ),
      const FindEntry(
        id: 'setting:safety_health',
        title: 'Phone safety checks',
        subtitle: 'Check GPS, battery optimization, sensors and offline SOS.',
        breadcrumb: 'Settings > Safety',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_safety_health'),
        keywords: ['battery', 'health', 'permissions', 'background', 'phone check', 'ready'],
      ),
      const FindEntry(
        id: 'setting:road_safety',
        title: 'Road safety & private places',
        subtitle: 'Road safety contributions, speed limit signs and private home/work zones.',
        breadcrumb: 'Settings > Safety',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_road_safety'),
        keywords: ['hazard', 'bend', 'speed', 'private', 'home', 'work', 'privacy'],
      ),
      const FindEntry(
        id: 'setting:permissions',
        title: 'App permissions',
        subtitle: 'Review location, Bluetooth, notifications and SMS safety access.',
        breadcrumb: 'Settings > Safety',
        source: FindSourceKind.setting,
        target: FindTargetRoute('permissions'),
        keywords: ['location', 'bluetooth', 'gps', 'nearby', 'microphone', 'sms'],
      ),
      const FindEntry(
        id: 'setting:garage',
        title: 'My garage & bikes',
        subtitle: 'Manage motorcycle profiles, odometer and service reminders.',
        breadcrumb: 'Settings > Riding',
        source: FindSourceKind.setting,
        target: FindTargetRoute('garage'),
        keywords: ['bike', 'motorcycle', 'odometer', 'service', 'oil', 'chain', 'tyre'],
      ),
      const FindEntry(
        id: 'setting:fuel',
        title: 'Fuel & tank range',
        subtitle: 'Configure tank capacity, reserve alerts and fuel economy.',
        breadcrumb: 'Settings > Riding',
        source: FindSourceKind.setting,
        target: FindTargetRoute('fuel'),
        keywords: ['petrol', 'gas', 'tank', 'mileage', 'reserve', 'refuel'],
      ),
      const FindEntry(
        id: 'setting:voice',
        title: 'Talk & voice settings',
        subtitle: 'Hands-free commands, spoken safety alerts, helmet audio and PTT.',
        breadcrumb: 'Settings > Talk & voice',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_voice'),
        keywords: ['intercom', 'walkie', 'mic', 'ptt', 'helmet', 'earbuds', 'bluetooth', 'sena', 'cardo'],
      ),
      const FindEntry(
        id: 'setting:offline_map',
        title: 'Offline maps',
        subtitle: 'Download map areas and route corridors for zero-signal rides.',
        breadcrumb: 'Settings > Maps & offline',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_offline_map'),
        keywords: ['no signal', 'dead zone', 'no data', 'map pack', 'tiles', 'corridor', 'download'],
      ),
      const FindEntry(
        id: 'setting:data_saver',
        title: 'Data saver',
        subtitle: 'Reduce mobile data for maps and intercom audio.',
        breadcrumb: 'Settings > Maps & offline',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_data_saver'),
        keywords: ['bandwidth', 'low data', 'mobile data', 'cellular'],
      ),
      const FindEntry(
        id: 'setting:notifications',
        // v3.62 alerts vs notifications: the settings of the Notifications centre (ride alerts always ring).
        title: 'Notification settings',
        subtitle: 'Choose what reaches you outside a ride, and quiet hours.',
        breadcrumb: 'Settings > Notifications',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_notifications'),
        keywords: ['notifications', 'push', 'quiet hours', 'mute', 'sound'],
      ),
      const FindEntry(
        id: 'setting:language',
        title: 'Language',
        subtitle: 'Choose app language (English, Hindi, Telugu) for UI and safety voice.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'language'),
        keywords: ['hindi', 'telugu', 'english', 'translate', 'locale'],
      ),
      const FindEntry(
        id: 'setting:appearance',
        title: 'Appearance & theme',
        subtitle: 'Switch Light, Dark or System theme.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_appearance'),
        keywords: ['dark mode', 'light mode', 'theme', 'night', 'palette'],
      ),
      const FindEntry(
        id: 'setting:app_lock',
        title: 'App lock',
        subtitle: 'Protect CoRoute with fingerprint or screen lock outside rides.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_app_lock'),
        keywords: ['fingerprint', 'pin', 'biometric', 'security', 'lock'],
      ),
      const FindEntry(
        id: 'setting:public_leaderboard',
        title: ProfilePrivacyV362Screen.leaderboardLabel,
        subtitle: 'Show or hide your username on public leaderboards.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_public_leaderboard'),
        keywords: ['score', 'rank', 'privacy', 'hide', 'leaderboard visibility', 'who sees what'],
      ),
      // v3.62 "Who sees what": the one profile privacy screen (Settings > Privacy & account).
      const FindEntry(
        id: 'setting:who_sees_what',
        title: 'Who sees what',
        subtitle: 'Everyone sees your ride summary. Choose what friends see: ride stats, rides, garage, patches.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('settings', highlightKey: 'settings_who_sees_what'),
        keywords: ['privacy', 'profile', 'bio', 'city', 'friends', 'ride totals', 'who sees what'],
      ),
      const FindEntry(
        id: 'setting:privacy_terms',
        title: 'Privacy & terms',
        subtitle: 'Read CoRoute privacy policy, data rules and terms.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.setting,
        target: FindTargetRoute('privacy_terms'),
        keywords: ['privacy', 'policy', 'terms', 'data'],
      ),
      const FindEntry(
        id: 'setting:your_plan',
        title: 'Your plan',
        subtitle: 'Check current membership and included features.',
        breadcrumb: 'Settings > Plan',
        source: FindSourceKind.setting,
        target: FindTargetRoute('your_plan'),
        keywords: ['membership', 'plan', 'subscription', 'pass'],
      ),
      // v3.62 QA fix: "sign out" / "log out" found nothing. It opens My profile, where Sign out asks to confirm.
      const FindEntry(
        id: 'setting:sign_out',
        title: 'Sign out',
        subtitle: 'Sign out on My profile.',
        breadcrumb: 'My profile > Sign out',
        source: FindSourceKind.setting,
        target: FindTargetRoute('my_profile'),
        keywords: ['sign out', 'signout', 'log out', 'logout', 'log off', 'sign off', 'switch account'],
      ),

      // Direct rider actions
      // v3.62 alerts vs notifications (owner, 4 Dec): the inbox outside the ride and the ride's live alerts. Only
      // with the redesign switch on (off: no Notifications centre, and the tab is still called "Alerts").
      if (isFlagOn(FeatureFlagsService.redesignV362Flag)) ...const [
        FindEntry(
          id: 'action:notification_center',
          title: 'Notifications',
          subtitle: 'Invites, messages, club news and trip updates.',
          breadcrumb: 'Home > Notifications',
          source: FindSourceKind.action,
          target: FindTargetRoute('notification_center'),
          keywords: ['inbox', 'bell', 'invites', 'unread', 'requests'],
        ),
        FindEntry(
          id: 'action:ride_alerts',
          title: 'Ride alerts',
          subtitle: 'Live SOS, crash checks and stopped or separated riders during a ride.',
          breadcrumb: 'Ride > Ride alerts',
          source: FindSourceKind.action,
          target: FindTargetRoute('ride_alerts'),
          keywords: ['alerts', 'alert', 'separated', 'stopped', 'timeline'],
        ),
        // v3.62 QA (QA5 #12): "Share card" opened a Features guide page; it now opens the share studio for the last
        // ride (same title, so the guide's "Share card" folds into this one instead of listing twice).
        FindEntry(
          id: 'action:share_card',
          title: 'Share card',
          subtitle: 'Make a picture of your last ride in the share studio.',
          breadcrumb: 'Trips > Ride report',
          source: FindSourceKind.action,
          target: FindTargetRoute('share_card'),
          keywords: ['share studio', 'studio', 'share', 'card', 'story', 'instagram', 'whatsapp', 'picture', 'template'],
        ),
      ],
      const FindEntry(
        id: 'action:sos',
        title: 'Emergency SOS',
        subtitle: 'Call 112, alert your emergency contact and share your live location.',
        breadcrumb: 'Actions > Safety',
        source: FindSourceKind.action,
        target: FindTargetRoute('sos'),
        keywords: ['emergency', '112', 'sos', 'help', 'rescue', 'accident'],
      ),
      const FindEntry(
        id: 'action:safety_card',
        title: 'Show my safety card',
        subtitle: 'Display blood group, allergies and emergency contact in large type.',
        breadcrumb: 'Actions > Safety',
        source: FindSourceKind.action,
        target: FindTargetRoute('safety_card'),
        keywords: ['medical id', 'blood group', 'allergy', 'responder'],
      ),
      const FindEntry(
        id: 'action:start_ride',
        title: 'Start a ride',
        subtitle: 'Launch a solo or group ride with live tracking and crash protection.',
        breadcrumb: 'Actions > Ride',
        source: FindSourceKind.action,
        target: FindTargetRoute('start_ride'),
        keywords: ['ride', 'solo', 'group', 'convoy', 'go'],
      ),
      const FindEntry(
        id: 'action:join_ride',
        title: 'Join ride with code',
        subtitle: 'Enter a 6-digit convoy code to join an active or planned ride.',
        breadcrumb: 'Actions > Ride',
        source: FindSourceKind.action,
        target: FindTargetRoute('join_ride'),
        keywords: ['code', 'convoy', 'join', 'invite'],
      ),
      const FindEntry(
        id: 'action:plan_trip',
        title: 'Plan a trip',
        subtitle: 'Pick dates, route, stops and invite riders in advance.',
        breadcrumb: 'Actions > Trips',
        source: FindSourceKind.action,
        target: FindTargetRoute('plan_trip'),
        keywords: ['plan', 'route', 'schedule', 'gpx', 'import'],
      ),
      const FindEntry(
        id: 'action:my_trips',
        title: 'My planned trips & drafts',
        subtitle: 'Open upcoming rides, saved drafts and pending invitations.',
        breadcrumb: 'Actions > Trips',
        source: FindSourceKind.action,
        target: FindTargetRoute('my_trips'),
        keywords: ['upcoming', 'drafts', 'invites', 'planned'],
      ),
      const FindEntry(
        id: 'action:checklist',
        title: 'Pre-ride safety checklist',
        subtitle: 'Review helmet, bike, contacts and Medical ID before rolling out.',
        breadcrumb: 'Actions > Safety',
        source: FindSourceKind.action,
        target: FindTargetRoute('checklist'),
        keywords: ['checklist', 'prep', 'gear', 'ready'],
      ),
      const FindEntry(
        id: 'action:explore',
        title: 'Explore routes & places',
        subtitle: 'Discover rider-reviewed routes, stops and heritage places.',
        breadcrumb: 'Actions > Explore',
        source: FindSourceKind.action,
        target: FindTargetRoute('explore'),
        keywords: ['places', 'destinations', 'heritage', 'cafes', 'routes'],
      ),
      const FindEntry(
        id: 'action:analytics',
        title: 'Your ride analytics',
        subtitle: 'Distance, riding time, costs and safety trends across saved rides.',
        breadcrumb: 'Actions > Trips',
        source: FindSourceKind.action,
        target: FindTargetRoute('ride_analytics'),
        keywords: ['stats', 'distance', 'km', 'summary'],
      ),
      const FindEntry(
        id: 'action:leaderboard',
        title: 'Leaderboard & Rider score',
        subtitle: 'Compare safe riding score and distance all-time rankings.',
        breadcrumb: 'Actions > Community',
        source: FindSourceKind.action,
        target: FindTargetRoute('leaderboard'),
        keywords: ['score', 'rank', 'top riders', 'points'],
      ),
      const FindEntry(
        id: 'action:features_guide',
        title: 'Features guide',
        subtitle: 'Everything CoRoute does, why it matters and battery impact.',
        breadcrumb: 'Settings > Help',
        source: FindSourceKind.action,
        target: FindTargetRoute('features_guide'),
        keywords: ['help', 'guide', 'features', 'what coroute does'],
      ),
      const FindEntry(
        id: 'action:feedback',
        title: 'Send feedback',
        subtitle: 'Report a problem, suggest an improvement or attach diagnostics.',
        breadcrumb: 'Settings > Help',
        source: FindSourceKind.action,
        target: FindTargetRoute('send_feedback'),
        keywords: ['support', 'bug', 'feedback', 'contact', 'help'],
      ),
      const FindEntry(
        id: 'action:diagnostics',
        title: 'System diagnostics',
        subtitle: 'Inspect device logs, GPS state and battery troubleshooting.',
        breadcrumb: 'Settings > Account & privacy',
        source: FindSourceKind.action,
        target: FindTargetRoute('diagnostics'),
        keywords: ['logs', 'debug', 'diagnostics', 'gps test'],
      ),
    ];

    // Add every featureCatalog item so Features guide & Settings targets resolve smoothly.
    // v3.62 QA: a feature with the same title as a setting or action above is not listed twice; its words are added
    // to that entry instead.
    final byTitle = <String, int>{for (var i = 0; i < entries.length; i++) entries[i].title.trim().toLowerCase(): i};
    for (final f in featureCatalog) {
      final same = byTitle[f.name.trim().toLowerCase()];
      if (same != null) {
        final e = entries[same];
        entries[same] = FindEntry(
          id: e.id,
          title: e.title,
          subtitle: e.subtitle,
          breadcrumb: e.breadcrumb,
          source: e.source,
          target: e.target,
          keywords: [...e.keywords, f.when, f.id, if (f.changeHint != null) f.changeHint!],
          featureFlag: e.featureFlag,
        );
        continue;
      }
      entries.add(FindEntry(
        id: 'feature:${f.id}',
        title: f.name,
        subtitle: f.what,
        breadcrumb: 'Features > ${f.group.label}',
        source: FindSourceKind.feature,
        target: _targetForFeature(f),
        keywords: [f.group.label, f.when, f.id, f.privacy, if (f.changeHint != null) f.changeHint!],
      ));
    }

    // Add local/cached planned trips
    if (tripPlans != null) {
      for (final (section, list) in [('Trips > Upcoming', tripPlans.upcoming), ('Trips > Drafts', tripPlans.drafts)]) {
        for (final t in list) {
          if (t.tripId.isEmpty || t.name.trim().isEmpty) continue;
          entries.add(FindEntry(
            id: 'trip_plan:${t.tripId}',
            title: t.name,
            subtitle: t.destinationName.isNotEmpty ? 'To ${t.destinationName}' : 'Planned trip',
            breadcrumb: section,
            source: FindSourceKind.trip,
            target: FindTargetRoute('trip_page', itemId: t.tripId),
            keywords: [t.startName, t.destinationName, t.joinCode, 'trip', 'plan'],
          ));
        }
      }
    }

    // Add local finished rides from device storage
    if (tripStorage != null) {
      for (final t in tripStorage.trips.take(25)) {
        if (t.tripId.isEmpty || t.tripName.trim().isEmpty) continue;
        entries.add(FindEntry(
          id: 'trip_hist:${t.tripId}',
          title: t.tripName,
          subtitle: '${t.startLocationName} to ${t.destinationName} (${t.totalDistanceKm.toStringAsFixed(0)} km)',
          breadcrumb: 'Trips > History',
          source: FindSourceKind.trip,
          target: FindTargetRoute('trip_report', itemId: t.tripId),
          keywords: [t.startLocationName, t.destinationName, 'gpx', 'replay', 'report'],
        ));
      }
    }

    // Add local crews
    if (crews != null && isFlagOn(CrewsService.crewsFlag)) {
      for (final c in crews.crews) {
        if (c.crewId.isEmpty || c.name.trim().isEmpty) continue;
        entries.add(FindEntry(
          id: 'crew:${c.crewId}',
          title: c.name,
          subtitle: c.description.isNotEmpty ? c.description : '${c.memberCount} riders',
          breadcrumb: 'Community > Crews',
          source: FindSourceKind.crew,
          target: FindTargetRoute('crew_detail', itemId: c.crewId),
          keywords: ['crew', 'club', 'group', c.name],
        ));
      }
    }

    return entries;
  }

  static FindTargetRoute _targetForFeature(FeatureInfo f) {
    final screen = switch (f.settings) {
      SettingsTarget.settings => 'settings',
      SettingsTarget.permissions => 'permissions',
      SettingsTarget.fuel => 'fuel',
      SettingsTarget.garage => 'garage',
      SettingsTarget.phoneCheck => 'phone_check',
      SettingsTarget.profile => 'profile',
      SettingsTarget.none => 'features_guide',
    };
    return FindTargetRoute(screen, itemId: f.id);
  }

  /// Opens [entry] cleanly on the Navigator; pressing Back returns to the caller.
  static Future<void> openEntry(BuildContext context, FindEntry entry) async {
    final t = entry.target;
    switch (t.screenId) {
      case 'settings':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => SettingsScreen(initialHighlightKey: t.highlightKey)),
        );
      case 'features_guide':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => FeaturesGuideScreen(initialFeatureId: t.itemId)),
        );
      case 'permissions':
        await openFeatureSettings(context, SettingsTarget.permissions);
      case 'fuel':
        await openFeatureSettings(context, SettingsTarget.fuel);
      case 'garage':
        await openFeatureSettings(context, SettingsTarget.garage);
      case 'phone_check':
        await openFeatureSettings(context, SettingsTarget.phoneCheck);
      case 'profile':
        await openFeatureSettings(context, SettingsTarget.profile);
      case 'my_profile':
        if (RiderHomeScreen.hasShell(context)) {
          RiderHomeScreen.selectTab(context, HomeTab.profile);
        } else {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AccountScreen()));
        }
      case 'voice_settings':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoiceSettingsScreen()));
      case 'road_safety':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RoadSafetyScreen()));
      case 'notifications':
        await NotificationSettingsScreen.open(context);
      case 'notification_center':
        await NotificationCenterScreen.open(context);
      case 'ride_alerts':
        if (RiderHomeScreen.hasShell(context)) {
          RiderHomeScreen.selectTab(context, HomeTab.alerts);
        } else {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AlertsScreen()));
        }
      case 'diagnostics':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen()));
      case 'offline_maps':
        await MapAroundMeSheet.show(context);
      case 'appearance':
        await AppearanceSheet.show(context);
      case 'privacy_terms':
        final meta = context.read<MetaService?>()?.meta;
        await PrivacyTermsSheet.show(context, meta);
      case 'your_plan':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MembershipDashboardScreen()));
      case 'sos':
        final f = context.read<SafetyService?>()?.lastFix;
        await EmergencySosSheet.show(context, lat: f?.lat ?? 0, lng: f?.lng ?? 0);
      case 'safety_card':
        final auth = context.read<AuthService?>();
        await SafetyCardSheet.show(
          context,
          name: auth?.currentUserName ?? '',
          medical: auth == null ? null : MedicalInfo(bloodGroup: auth.bloodGroup, allergies: auth.allergies, notes: auth.medicalNotes),
          contactName: auth?.emergencyContactName ?? '',
          contactPhone: auth?.emergencyContact ?? '',
          mine: true,
        );
      case 'start_ride':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RideKindPickerScreen()));
      case 'join_ride':
        await showJoinRideSheet(context);
      case 'plan_trip':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TripPlannerScreen()));
      case 'my_trips':
        await MyTripsScreen.open(context);
      case 'trip_page':
        if (t.itemId != null) await TripPageScreen.open(context, t.itemId!);
      case 'trip_report':
        final storage = context.read<TripStorageService?>();
        final match = storage?.trips.where((x) => x.tripId == t.itemId).firstOrNull;
        if (match != null && context.mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => match.hasReport ? TripReportScreen(trip: match) : TripReplayDetailScreen(trip: match)),
          );
        }
      case 'share_card':
        // v3.62 QA (QA5 #12): the last ride with a report opens and its share studio opens on it; with none yet,
        // Ride history with a short note.
        final withReport = [...?context.read<TripStorageService?>()?.trips.where((x) => x.hasReport)]
          ..sort((a, b) => b.endTimeEpochMs.compareTo(a.endTimeEpochMs));
        if (withReport.isNotEmpty) {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripReportScreen(trip: withReport.first, openShareOnLoad: true)));
        } else {
          showAppToast(context, 'Finish a ride first: its share card is made from the ride report.');
          if (RiderHomeScreen.hasShell(context)) {
            RiderHomeScreen.selectTab(context, HomeTab.trips);
          } else {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TripHistoryScreen()));
          }
        }
      case 'crew_detail':
        if (t.itemId != null) await CrewDetailScreen.open(context, t.itemId!);
      case 'explore':
        // v3.62 QA: the Explore tab when the shell is on screen; otherwise the same Explore the tab shows.
        if (RiderHomeScreen.hasShell(context)) {
          RiderHomeScreen.selectTab(context, HomeTab.explore);
        } else {
          await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (ctx) => exploreTabFor(ctx, legacy: () => const ExploreScreen())));
        }
      case 'checklist':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PreRideChecklistScreen()));
      case 'ride_analytics':
        await RideAnalyticsScreen.open(context);
      case 'leaderboard':
        await LeaderboardScreen.open(context);
      case 'send_feedback':
        await RateAndFeedback.openFeedback(context);
      default:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PeopleScreen()));
    }
  }
}
