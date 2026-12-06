import '../../data/services/ride_essentials_coordinator.dart';
import '../../domain/notify/status_text.dart';
import '../../data/services/route_essentials_service.dart';
import 'package:coroute_app/presentation/ride/essentials_sheet.dart';
import '../widgets/feature_switch.dart';
import '../../domain/share/share_kit_models.dart';
import '../share/share_kit_sheet.dart';
import 'package:coroute_app/presentation/ride/fuel_sheet.dart';
import 'package:coroute_app/presentation/ride/fuel_level_sheets.dart';
import 'package:coroute_app/domain/fuel/fuel_level.dart';
import 'package:coroute_app/domain/places/fuel_match.dart' show BikeFuelType, BikeFuelTypeInfo;
import 'package:coroute_app/presentation/ride/guardian_sheet.dart';
import 'package:coroute_app/presentation/ride/roll_call_card.dart';
import 'package:coroute_app/data/services/solo_guardian_service.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import '../ride/navigate_to.dart';
import 'package:flutter/material.dart';
import '../../data/models/sos_alert_model.dart';
import '../../domain/tracking/rider_speed_display.dart';
import '../../domain/perf/perf_stats.dart'; // v3.64 B18
import '../../domain/ride/ride_end_guard.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:url_launcher/url_launcher.dart' show launchUrl; // round 11 HUD: call a rider from the group list
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../core/constants/navigation_constants.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/network_constants.dart';
import '../../core/constants/safety_constants.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/map_tiles.dart';
import '../../core/ui/ui.dart';
import '../../data/models/convoy_model.dart';
import '../../data/models/route_essential.dart';

import '../../data/models/network_models.dart';
import '../../data/models/network_wire.dart';
import '../../data/models/rider_model.dart';
import '../../data/models/safety_wire.dart';
import '../../data/models/route_model.dart';
import '../../data/models/stop_point_model.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../domain/commute/saved_places.dart';
import '../../domain/places/place_poi.dart';
import '../../domain/places/poi_category.dart';
import '../../domain/safety/sms_plan.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/geo_service.dart';
import '../../data/services/realtime_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/sos_battery_reserve.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/tile_cache_service.dart';
import '../../data/services/timeline_service.dart';
import '../../data/services/weather_service.dart';
import '../../domain/safety/ride_warning_mute.dart';
import '../../domain/notify/alert_policy.dart';
import '../../domain/notify/alert_priority.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/ride/ride_facts.dart';
import '../../domain/ride/lone_wolf_rides.dart'; // v3.62 fix C: "Solo" in the group strip
import '../../domain/road/cockpit_layout.dart';
import '../../domain/safety/effective_speed_limit.dart';
import '../../domain/diag/diag_log.dart';
import '../../domain/safety/sos_fast_path.dart';
import '../../domain/route/route_plan.dart';
import '../../domain/route/route_progress.dart';
import '../../domain/safety/speed_limit_advisor.dart';
import '../../domain/safety/sun_helper.dart';
import '../../domain/tracking/geo_math.dart';
import '../../domain/tracking/live_trail.dart'; // v3.64 ridden track from my own fixes
import '../../domain/tracking/track_point.dart';
import '../../domain/route/provisional_route.dart'; // v3.64 instant dashed guide while the route is computed
import '../alerts/alert_tiers.dart';
import '../alerts/alerts_screen.dart';
import '../map_picker/map_picker_screen.dart';
import '../ride/assist_banner.dart';
import '../ride/assist_sheet.dart';
import '../ride/discovery_card.dart';
import '../ride/emergency_guidance.dart';
import '../ride/group_settings_sheet.dart';
import '../ride/hazard_marker.dart';
import '../ride/public_ride_widgets.dart';
// v3.62 wave 7: the live ride re-skin (boards Ride_*), drawn only with `redesignV362` on.
import '../../domain/ride/ride_v362.dart';
import '../ride_v362/ride_alerts_v362.dart';
import '../ride_v362/ride_sheets_v362.dart';
import '../ride_v362/ride_v362_kit.dart';
import 'widgets/road_hazard_hud_pill.dart';
import 'widgets/siren_hud_pill.dart';
import 'widgets/ble_remote_hud_pill.dart';
import 'widgets/biometric_pulse_hud_pill.dart';
import 'widgets/smart_airbag_hud_pill.dart';

import '../../data/services/voice_service.dart';
import '../../data/services/phone_call_service.dart';
import '../../data/services/helmet_voice_service.dart';
import '../../data/services/voice_command_service.dart';
import '../../data/services/siren_acoustic_detector.dart';
import 'widgets/voice_cards.dart';
import '../../data/services/ble_remote_service.dart';
import '../../data/services/biometric_safety_bridge.dart';
import '../../data/services/smart_airbag_bridge_service.dart';
import '../ride/incident_banner.dart';
import '../ride/incident_sheet.dart';
import '../ride/incident_view.dart';
import '../ride/map_focus.dart';
import '../../data/services/map_places_service.dart';
import '../map_places/map_places_layer.dart';
import '../map_places/place_review_prompt_banner.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_dwell.dart';
import '../map_places/place_chips.dart';
import '../map_places/rider_stops_layer.dart';
import '../ride/meet_here_sheet.dart';
import '../ride/messages_sheet.dart';
import '../../domain/navigation/nav_handoff.dart';
import '../ride/report_down_sheet.dart';
import '../ride/ride_sheet.dart';
import '../ride/rider_card_sheet.dart';
import '../ride/riders_ladder.dart';
import '../ride/route_guide.dart';
import 'ride_advisories.dart'; // 3.55 heritage places on the way, off the group's route
import '../../domain/places/heritage_ahead.dart';
import '../../domain/route/off_route_group.dart';
import '../safety/sos_hold_screen.dart';
import 'widgets/road_ahead_chips.dart';
import 'package:flutter/gestures.dart' show GestureBinding, PointerDownEvent, PointerEvent;
import '../../core/theme/theme_controller.dart';
import '../../data/services/safety_native.dart';
import '../../domain/tracking/screen_awake_policy.dart';
import '../../domain/security/lock_screen_cockpit_policy.dart';
import '../../domain/route/next_turn.dart';
import '../../data/services/lock_screen_cockpit_service.dart';
import '../security/locked_cockpit_gate.dart';
import 'widgets/ride_aod_view.dart';
import '../timeline/member_colors.dart';
import '../trip/trip_feedback_sheet.dart';
import '../review/app_review_prompt.dart';
import '../engagement/ride_wrapup_sheet.dart'; // 3.55 after-ride wrap-up (trip + places)
import '../../data/services/engagement_service.dart';
import '../../data/local/ride_stats_store.dart';
import '../trip_planner/route_stops_panel.dart';
import '../widgets/connection_banner.dart';
import '../widgets/emergency_sos_sheet.dart';
import '../widgets/intercom_dock.dart';
import '../../data/services/intercom_service.dart';
import '../widgets/rider_status_sheet.dart';
import 'rider_home_screen.dart';
import 'widgets/cockpit_action_stack.dart';
import 'widgets/fuel_approval_card.dart';
import '../../domain/fuel/fuel_reroute_advisor.dart';
import 'widgets/cockpit_hud_toast.dart';
import 'widgets/coroute_orbit_control.dart';
import 'widgets/glove_quick_settings_modal.dart';
import 'widgets/minimal_cockpit_overlay.dart';
import 'widgets/minimal_cockpit_settings_cards.dart';
import 'widgets/ghost_rider_marker.dart';
import 'widgets/smooth_rider_marker_layer.dart';
import 'map/nav_camera_controller.dart';
import '../../data/services/location_precision_service.dart';
import 'widgets/cockpit_dual_state_banner.dart';
import '../offline_link/offline_link_widgets.dart'; // Round 10 offline link
import 'widgets/cockpit_permission_warning_banner.dart';
import 'widgets/rider_management_sheet.dart';
import '../widgets/sheet_coordinator.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../settings/settings_screen.dart';
import '../../data/services/group_safety_service.dart';
import '../ride/group_safety_cards.dart';
import '../ride/moving_card_chip.dart'; // 3.55 speak while moving, act when stopped
import '../map_places/after_ride_place_reviews.dart'; // 3.55 place review question after the ride
import '../../domain/ride/ride_tap_gate.dart';
import '../../domain/ride/bike_markers.dart'; // 3.55 bike markers, pillion on the bike
import 'widgets/bike_rider_marker.dart';
import 'widgets/seat_change_cards.dart';
import '../ride/pillion_seat_sheet.dart'; // 3.55 pillion seat
// Round 11 ride HUD (turn card, safety strip, control column, sheet parts).
import 'hud/hud_logic.dart';
import 'hud/hud_top.dart';
import 'hud/hud_controls.dart';
import 'hud/hud_safety_strip.dart';
import 'hud/hud_sheet_parts.dart';
import 'hud/hud_speed.dart';
import '../../domain/ride/ride_stats_accumulator.dart';
import '../../domain/road/road_ahead_engine.dart' show RoadAheadView;
import '../map_places/place_chips.dart' show showPlacesSheet;
import 'widgets/cockpit_talk_button.dart';
import 'widgets/cockpit_quick_toggles.dart'; // v3.64 turn-by-turn voice + Focus mode switches
import '../../data/services/focus_mode_service.dart';
import '../expenses/expenses_screen.dart'; // v3.63 trip planning lite
import '../trip_planner/stop_weather_list.dart';
import '../weather/route_weather_widgets.dart'; // v3.64 route weather (#53)
import '../../data/services/route_weather_service.dart';
import 'widgets/gathering_card.dart';
import 'widgets/arrival_board_card.dart'; // v3.57.7 who's on the way
import '../../domain/ride/arrival_board.dart';
import '../../domain/ride/ride_kind.dart';
import 'widgets/ride_not_started_card.dart'; // v3.64 plan / start
import '../../domain/safety/calm_alert_policy.dart';
import 'widgets/calm_alert_cards.dart';
import '../../data/services/feature_flags_service.dart';
import '../../domain/perf/power_save_tip.dart';
import 'cockpit/layer_memo.dart'; // v3.64 B3: reuse unchanged map layers between rebuilds // v3.64 B10 battery saver on during a ride
import '../../domain/places/ride_suggestion_picker.dart'; // v3.64 r31 liked place ahead (silent chip)
import 'widgets/join_requests_card.dart';
import '../widgets/person.dart'; // v3.64 profiles everywhere
import '../social/user_avatar.dart'; // v3.64 rider pictures in map pills
import '../../data/services/friends_service.dart';
import '../../data/services/ride_together_service.dart';
import '../../domain/ride/ride_together.dart';
import 'widgets/ride_together_cards.dart';

/// The active ride: the map first, a compact top bar (next stop or
/// destination, connection and GPS in words), one alert slot, the SOS
/// button (hold to send) and a draggable sheet. Collapsed, the sheet shows
/// four numbers while riding (remaining, ETA, riders moving, spread) or the
/// stop details while stopped, plus the talk row; dragged up it shows the
/// group ladder, trip progress, messages, settings, invite and End / Leave.
///
/// With [embedded] it is the Ride tab of the shell: no back button and it
/// never pops a route.
///
/// Only the part of the route still to ride is drawn (the line behind me
/// disappears as I ride), and remaining distance and ETA are measured along
/// it. When I leave the planned route a personal route is fetched quietly
/// ([RouteGuide]); one status line in the top bar says so. The lead can
/// long-press the map to set the group's meeting point. [focus] carries
/// "Show on map" requests from the Alerts tab.
class LiveCockpitMapScreen extends StatefulWidget {
  final String convoyId;
  final bool embedded;
  final MapFocus? focus;
  final bool isVisible;
  final RouteObserver<ModalRoute<void>>? routeObserver;

  /// v3.62 QA tests: answers "is the fuel level unknown or stale?" in place of SafetyService (no SafetyService in the
  /// cockpit widget tests).
  @visibleForTesting
  final Future<bool> Function()? debugFuelGaugeNeeded;

  /// v3.62 safety audit tests: the ride safety prompts ("SLOW DOWN"...) in place of SafetyService's.
  @visibleForTesting
  final List<SafetyPrompt>? debugSafetyPrompts;

  const LiveCockpitMapScreen({
    super.key,
    required this.convoyId,
    this.embedded = false,
    this.focus,
    this.isVisible = true,
    this.routeObserver,
    this.debugFuelGaugeNeeded,
    this.debugSafetyPrompts,
  });

  /// Heading to draw for me: the compass while slow (GPS course is unreliable below 10 km/h).
  static double myHeading(RiderModel me, double? compass) => (me.speedKmh < 10.0 && compass != null) ? compass : me.heading;

  /// v3.62 QA5 (item 10): Android Back during a ride. An open ride sheet is closed first; true when Back was used up
  /// here (the shell then does nothing else). Set by the shown cockpit.
  static bool handleBack() => _backHandler?.call() ?? false;

  /// v3.62 QA6 SAFETY: whether the top column (top bar + alert cards) is hidden by the tap-to-declutter. Never while a
  /// critical alert (an SOS / crash banner) is on top: the emergency banner must stay on screen.
  static bool hudHidden({required bool chromeHidden, required bool criticalTop}) => chromeHidden && !criticalTop;
  static bool Function()? _backHandler;

  @override
  State<LiveCockpitMapScreen> createState() => _LiveCockpitMapScreenState();
}

/// One entry for the alert slot.
class _Slot {
  final String key;
  final AlertTier tier;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool dismissible;

  /// Runs instead of hiding the slot on this screen (a prompt answered "Later").
  final VoidCallback? onDismiss;

  /// Where it ranks (3.15): SOS, assistance request, hazard, group safety, route info, social.
  final AlertPriority priority;

  /// Within a priority: larger first (then the order added).
  final int order;

  /// A banner of its own (incident, assistance, hazard, discovery) instead of a [RideAlert].
  final Widget? child;

  /// v3.62 owner QA: whose emergency this is (a rider id, or an assistance incident), null for other cards. "+N more"
  /// next to a critical card counts different subjects only, so one rider's SOS never reads as two.
  final String? subject;

  _Slot({
    required this.key,
    required this.tier,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.dismissible = false,
    this.onDismiss,
    AlertPriority? priority,
    int? order,
    this.child,
    this.subject,
  })  : priority = priority ?? (tier == AlertTier.normal ? AlertPriority.routeInfo : AlertPriority.groupSafety),
        order = order ?? (tier == AlertTier.critical ? 300 : (tier == AlertTier.important ? 200 : 100));
}

class _LiveCockpitMapScreenState extends State<LiveCockpitMapScreen>
    with WidgetsBindingObserver, RouteAware {
  final MapController _mapController = MapController();

  /// Navigation camera (course-up / north-up follow, speed zoom, smooth motion between fixes).
  late final NavCameraController _navCam = NavCameraController(mapController: _mapController)
    ..addListener(_onNavCamChanged);

  // Free map area for the camera (refreshed by build; the sheet height comes from [_sheetRestTop]).
  bool _navSide = false;
  double _navPanelW = 0.0;
  double _navTopReserve = 0.0;
  bool _precisePromptShown = false;
  final GlobalKey<RideSheetState> _sheetKey = GlobalKey<RideSheetState>();
  final ValueNotifier<double> _sheetTop = ValueNotifier<double>(196);

  /// The sheet's top edge once at rest ([RideSheet.onTopSettled]): the map
  /// camera keeps the rider clear of it. Not [_sheetTop], which changes on
  /// every frame of a drag: moving the camera (and redrawing the map) on each
  /// of those frames made dragging the sheet stutter.
  double _sheetRestTop = 196;

  /// How far the ride sheet is open, 0 (collapsed) to 1 (fully expanded).
  /// Only the floating controls listen, so dragging the sheet never rebuilds
  /// the whole screen.
  final ValueNotifier<double> _sheetExpansion = ValueNotifier<double>(0);

  /// v3.60.0 review (P1): where the full-width top cards end (screen y), so the Orbit button stays below them.
  final ValueNotifier<double> _topCardsBottom = ValueNotifier<double>(0);

  /// v3.62 QA (S2): where a critical alert card (my SOS, another rider's SOS / crash) ends (screen y), 0 when none
  /// shows. The control column and the Orbit button never cover it.
  final ValueNotifier<double> _criticalBottom = ValueNotifier<double>(0);

  /// v3.62 QA (sos_landscape.png): where the combined top bar ends (screen y). In landscape the control column (with the
  /// chat bubble on top) must end below it.
  final ValueNotifier<double> _topBarBottom = ValueNotifier<double>(0);

  /// v3.62 QA: the right-hand control column as drawn (screen rect, chat bubble included), null while it is hidden,
  /// faded or stepped aside. Floating cards on its side (the map pill "SOS: name · Tap to locate", the fuel question)
  /// keep its width free while they reach down to it.
  final ValueNotifier<Rect?> _columnRect = ValueNotifier<Rect?>(null);

  /// v3.62 QA: the fuel gauge question waiting to show in the cockpit (inline, never a modal over SOS); null when none.
  ({String? title, bool ev})? _fuelAsk;
  late final Listenable _sheetMotion = Listenable.merge(<Listenable>[_sheetTop, _sheetExpansion]);
  final AlertPolicy _policy = AlertPolicy();
  final Set<String> _dismissed = {};

  bool _autoFollow = true;
  bool _keepScreenOn = true;
  bool _isRouteObscured = false;
  bool _wakelockActive = false;

  // Always-on ride screen (Agent 4, [ScreenAwakePolicy]): the window dims after 30 s without a
  // touch; keep-on stops when parked over 5 min or below 15 % battery (the ride continues in
  // the foreground service). Battery saver also forces the dark ride theme / dark map.
  int _lastTouchMs = DateTime.now().millisecondsSinceEpoch;
  int _parkedSinceMs = 0;
  ScreenAwakeDecision? _awake;
  Timer? _awakeTimer;
  bool _dimmed = false;
  double? _brightness;

  // Cockpit on the lock screen + Ride AOD (docs/features_355/lock_screen_cockpit.md).
  LockScreenCockpitService? _lockCockpit;
  SettingsService? _settingsRef;
  PhoneCallService? _phoneCall;
  Route<dynamic>? _reportedRoute;
  bool _aodOn = false;
  int _lastSeenWakeMs = 0;

  /// v3.60 owner decision: the Ride AOD (black screen with speed and turns) is off; only the cockpit is shown.
  static const bool rideAodEnabled = false;
  int _lastAlertMs = 0;
  String? _lastAlertKey;

  /// v3.62 QA5 (B31-B36): the emergency card on top (my SOS, another rider's SOS / crash, assistance), null when none.
  /// A new one collapses the ride sheet; while one shows the sheet opens only as far as leaves the card and the SOS
  /// button clear ([_emergencySheetMax]).
  String? _lastEmergencyKey;
  bool _emergencyTop = false;
  bool _pointerRouted = false;
  bool _rideDarkWanted = false;

  /// Round 11 HUD: the rider asked for the night map from the control column.
  bool _nightManual = false;
  ThemeController? _theme;
  RouteObserver<ModalRoute<void>>? _subscribedObserver;
  ModalRoute<void>? _subscribedRoute;
  String? _selectedRiderId;

  /// v3.64 profiles everywhere: other riders' pictures for the map name pills (loaded once per ride, cached by
  /// FriendsService; initials-free: no picture = just the name, as before).
  final Map<String, String> _riderPhotos = {};
  String _riderPhotosFor = '';

  void _ensureRiderPhotos(String groupId) {
    if (groupId.isEmpty || _riderPhotosFor == groupId) return;
    _riderPhotosFor = groupId;
    FriendsService? svc;
    try {
      svc = context.read<FriendsService?>();
    } catch (_) {
      svc = null;
    }
    if (svc == null) return;
    svc.usernamesOfGroup(groupId).then((cards) {
      if (!mounted || _riderPhotosFor != groupId) return;
      final next = <String, String>{for (final e in cards.entries) if (e.value.avatarUrl != null) e.key: e.value.avatarUrl!};
      if (next.isEmpty) return;
      setState(() => _riderPhotos
        ..clear()
        ..addAll(next));
    }).catchError((_) {});
  }

  /// v3.60 "map only": one tap on the map hides every control and card (the map is never covered); one more tap
  /// brings them back. The SOS button never hides, and an important alert or a rider waiting to join brings the
  /// controls back at once.
  bool _chromeHidden = false;
  int _lastPendingCount = 0;

  /// v3.60 meet first: the group I already routed to its meeting point (once per ride).
  String? _gatherRoutedFor;
  String? _destRoutedFor; // v3.57.7 destination ride: each rider routed to the destination on their own
  void _setChromeHidden(bool hidden) {
    if (_chromeHidden == hidden || !mounted) return;
    if (hidden) _sheetKey.currentState?.collapse();
    setState(() => _chromeHidden = hidden);
  }

  /// 3.56 the way each bike faces: a standing rider's GPS course is noise, so below walking speed
  /// (or without a course) the 3D bike keeps its last heading.
  final HeadingHold _headingHold = HeadingHold();
  bool _sosNoticeScheduled = false;

  /// v3.62 wave 7: `redesignV362` as the last build read it (the sheet and the HUD column are built inside the
  /// LayoutBuilder, where a provider cannot be watched). Look only; nothing here changes what shows or when.
  bool _v362 = false;
  bool _leaveNoticeScheduled = false;

  String? _hudToastMessage;
  IconData? _hudToastIcon;
  Color? _hudToastColor;
  Timer? _hudToastTimer;
  Timer? _calmUiTimer;
  final Set<String> _calmVoiced = <String>{};
  String? _shownGuardedFor;

  void _showHudToast(String message, IconData icon, [Color? color]) {
    _hudToastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _hudToastMessage = message;
      _hudToastIcon = icon;
      _hudToastColor = color;
    });
    _hudToastTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) {
        setState(() {
          _hudToastMessage = null;
          _hudToastIcon = null;
          _hudToastColor = null;
        });
      }
    });
  }

  /// Opacity of the floating map controls (zoom, recenter, fuel / action stack, Orbit):
  /// fully shown while the ride sheet is collapsed or barely moved, gone once it is about a
  /// third open, so they never sit over the sheet's content.
  static double _floatingOpacity(double expansion) => (1.0 - (expansion - 0.12) / 0.18).clamp(0.0, 1.0).toDouble();

  /// [value] kept between [lo] and [hi]; [lo] wins when the screen is too short for both
  /// (a plain `clamp` throws then).
  static double _clampSafe(double value, double lo, double hi) {
    if (hi < lo) return lo;
    return value < lo ? lo : (value > hi ? hi : value);
  }

  /// A floating control at [opacity]; it stops taking taps once mostly faded.
  static Widget _fade(double opacity, Widget child) => IgnorePointer(
        ignoring: opacity < 0.5,
        child: Opacity(opacity: opacity, child: child),
      );

  // The planned route as map points, rebuilt only when the convoy's route changes.
  List<LatLng> _routePoints = const [];
  Object? _routeKey;
  // v3.64: destination / start / stops (and my rough position) the route choice was made for; true while
  // the dashed guide stands in for a route still on its way.
  Object? _routeChoiceKey;
  bool _routeProvisional = false;
  // v3.64 ridden track: my own fixes, drawn behind me (lib/domain/tracking/live_trail.dart).
  LiveTrail? _trail;
  String? _trailRide;
  StreamSubscription<TrackPoint>? _trailSub;
  RouteWeatherService? _routeWeather; // v3.64 route weather (#53)
  Timer? _trailTimer;
  List<List<LatLng>> _trailLines = const [];
  int _trailDrawnVersion = -1;
  Object? _breadcrumbKey;

  // Ride facts, recomputed only when the convoy changes.
  ConvoyModel? _snapConvoy;
  String? _snapUser;
  RideSnapshot? _snap;

  // Timeline alerts, recomputed when the timeline changes (or every 30 s for durations).
  Object? _alertsKey;
  int _alertsAt = 0;
  List<InAppAlert> _timelineAlerts = const [];

  // One-shot timers: a wait request expires; "last updated N min ago" moves on while offline.
  Timer? _waitTimer;
  int _waitTimerAt = 0;
  Timer? _staleTimer;

  // One-shot: hides "Another nearby rider is responding" and "X waved" when their time is up.
  Timer? _hideTimer;

  /// 3.55 taps while moving: re-checks [RideAdvisories.tapGate] when the rider should count as
  /// stopped (a parked phone may send no new fix).
  Timer? _tapGateTimer;
  int _hideTimerAt = 0;

  // Auto-dismiss HUD alert banner timer on the map.
  Timer? _autoDismissTimer;
  String? _autoDismissKey;
  int? _autoDismissDurationSec;
  int _activeAlertCount = 0;
  int _lastAutoMapPrepMs = 0;
  (double, double)? _lastPrepRiderPos;

  // Route following: fed with my own fixes by the convoy listener (never by a timer).
  late final RouteGuide _localGuide = RouteGuide(
    fetchRoute: _fetchRoute,
    reverseGeocode: (lat, lng) => _geoService().reverse(lat, lng),
  );
  RideEssentialsCoordinator? _rideEssentials;
  RouteGuide get _guide => _rideEssentials?.guide ?? _localGuide;
  ConvoyService? _convoys;
  AuthService? _auth;
  GeoService? _geo;
  SirenAcousticDetector? _sirenDetector;
  bool _ownsSirenDetector = false;
  BleRemoteService? _bleRemote;
  bool _ownsBleRemote = false;
  HelmetVoiceService? _helmetVoice;
  VoiceCommandService? _voiceCommands;
  IntercomService? _intercomService;

  // The active line as map points, rebuilt only when the line is replaced or my matched point moves.
  RouteProgress? _lineSource;
  RouteEssentialsService? _essentials;

  // Map places (fuel, hospitals, mechanics, food...): one cache on the phone, shared with the planner.
  MapPlacesService? _places;
  // 3.55 road context: the line I follow and the cached road limits / zones, lent to SafetyService.
  SafetyService? _roadCareSafety;
  RouteProgress? _roadCareLine() => _guide.active;
  ({List<RoadLimitPoint> roads, List<SpeedZonePoint> zones}) _roadCareData() =>
      _places?.roadContext ?? (roads: const <RoadLimitPoint>[], zones: const <SpeedZonePoint>[]);

  // 3.55: "Historic place on your way" and "You left the group's route" (see ride_advisories.dart).
  final RideAdvisories _advice = RideAdvisories();
  MapPlacesService? _placesFor(bool lowData) {
    final api = context.read<ApiClient?>();
    if (api == null) return null;
    final places = _places ??= MapPlacesService.shared(api);
    places.lowData = lowData;
    final safety = context.read<SafetyService?>();
    if (safety != null) {
      safety.fuelAheadSource ??= (lat, lng, usableKm, marginKm) => places.fuelAhead(lat, lng, usableKm: usableKm, marginKm: marginKm);
      // Round 25 fuel reroute offer: the distance to the end and the gateway's stations (cached
      // essentials work offline) next to the phone's own map places.
      safety.fuelRemainingRouteKmSource ??= () {
        final m = _guide.remainingM;
        return m == null || !m.isFinite ? null : m / 1000;
      };
      safety.fuelExtraCandidatesSource ??= _fuelExtraCandidates;
      // 3.55: the places a dwell is measured against (no extra fetch).
      context.read<PlaceReviewService?>()?.placesSource ??= () => places.all;
      final type = safety.fuelEconomy.fuelType;
      if (places.fuelType != type) WidgetsBinding.instance.addPostFrameCallback((_) => places.fuelType = type);
    }
    return places;
  }

  Future<void> _syncEssentials({String? category, bool force = false}) async {
    if (!mounted) return;
    final shared = _rideEssentials;
    if (shared != null) {
      await shared.refresh(category: category, force: force);
      return;
    }
    final api = context.read<ApiClient?>();
    if (api == null) return;
    _essentials ??= RouteEssentialsService(api)..addListener(_essentialsChanged);
    final s = _convoys;
    final active = _guide.active;
    final c = s?.allConvoys[widget.convoyId];
    final routeToUse = _guide.activeRoute ?? c?.route;
    final activeFuelType = context.read<SafetyService?>()?.fuelEconomy.fuelType ?? BikeFuelType.petrol;
    final defaultEnergyCategory = activeFuelType == BikeFuelType.ev ? 'EV' : 'FUEL';
    final selectedCat = category ?? (_essentials!.category == 'FUEL' || _essentials!.category == 'EV' ? defaultEnergyCategory : _essentials!.category);
    await _essentials!.update(routeToUse,
      fromM: active?.matched?.alongM ?? 0, online: s?.isOnline ?? false,
      lowData: s?.settings?.lowData ?? false, selectedCategory: selectedCat, force: force);

    // If no route or corridor essentials are empty, fetch fuel/charging stations near current coordinates
    final me = c?.riders[s?.myUserId];
    if (me != null && me.lat != 0 && me.lng != 0 && (_essentials!.upcoming.isEmpty || routeToUse == null)) {
      await _essentials!.fetchNearbyFuel(lat: me.lat, lng: me.lng, fuelType: activeFuelType.name, force: force);
    }
  }
  void _essentialsChanged() { if (mounted) setState(() {}); }
  /// Every cockpit pop-up opens through here ([SheetCoordinator]): one at a
  /// time (an open one is closed first, never stacked) and the same button
  /// closes its own pop-up again. A tap outside or Back closes it (the
  /// pop-ups are barrier-dismissible); [protected] ones are never replaced.
  /// v3.62 QA: the narrowest the cockpit lets the map pill ("SOS: QA · Tap to locate") get beside the control column.
  static const double _minPillW = 160;

  /// v3.62 QA: publishes the control column's rect after this frame (never during build), only when it changed.
  void _publishColumnRect(Rect? r) {
    final old = _columnRect.value;
    if (r == null ? old == null : (old != null && (old.left - r.left).abs() < 1 && (old.top - r.top).abs() < 1 && (old.width - r.width).abs() < 1 && (old.height - r.height).abs() < 1)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _columnRect.value = r;
    });
  }

  Future<T?> _popup<T>(Object key, Future<T?> Function() open, {bool protected = false}) =>
      SheetCoordinator.instance.present<T>(context, key: key, open: open, protected: protected);

  void _openEssentials() {
    final e = _essentials, s = _convoys;
    if (e == null || s == null) return;
    // 3.55 admin feature switch: stops on the way turned off for every rider.
    if (!context.featureOnNow('essentials')) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Stops on the way are turned off for now.')));
      return;
    }
    final c = s.allConvoys[widget.convoyId];
    final me = c?.riders[s.myUserId];
    final leader = me?.role == 'LEAD';
    _popup<void>('essentials', () => showEssentialsSheet(context, service: e, leader: leader, moving: (me?.speedKmh ?? 0) > 5,
      refresh: (category, force) => _syncEssentials(category: category, force: force),
      addStop: (place) {
        if ((s.activeConvoy?.riders[s.myUserId]?.speedKmh ?? 0) > 5 || !s.isOnline) return false;
        final picked = PickedPlace(name: place.name, lat: place.lat, lng: place.lng, category: place.category);
        final ok = leader ? s.addStop(picked) : s.suggestStop(picked);
        if (context.mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Stop request sent. Waiting for the group plan to update.' : 'Could not send. Reconnect and try again.')));
        }
        return ok;
      }));
  }

  int _lineVersion = -1;
  List<LatLng> _lineFull = const [];
  // v3.64 r31: "Riders liked: <place> ★4.5 · 3 km ahead" (silent, dismissible, once per place, every 20 min at most).
  // v3.64 B3: map layers that do not change with riders' positions are reused (same widget = no rebuild).
  final LayerMemo<Widget> _layerMemo = LayerMemo<Widget>();

  // v3.64 B10: Android battery saver (power-save mode) during a live ride: one quiet notice per ride.
  final PowerSaveTip _powerSaveTip = PowerSaveTip();
  bool _osPowerSave = false;
  Timer? _powerSaveTimer;
  Timer? _fuelGaugePromptTimer;

  Future<void> _checkPowerSave() async {
    if (!mounted) return;
    final c = _convoys?.activeConvoy;
    if (c == null || _isTerminalTripStatus(c.tripStatus)) return;
    bool on;
    try {
      on = await Battery().isInBatterySaveMode;
    } catch (_) {
      return; // not available on this phone
    }
    if (!mounted || on == _osPowerSave) return;
    setState(() => _osPowerSave = on);
  }

  final RideSuggestionPicker _likedPicker = RideSuggestionPicker();
  RideSuggestionPick? _liked;
  int _likedCheckedMs = 0, _likedShownMs = 0;

  RideSuggestionPick? _likedAhead(ConvoyModel convoy, RiderModel me, int nowMs) {
    final places = context.read<PlaceReviewService?>();
    final open = SosHoldScreen.isOpen || convoy.activeAlerts.any((a) => !a.resolved);
    if (places == null || open || convoy.tripStatus != 'STARTED' || !context.featureOn('placeReviews')) { _liked = null; return null; }
    if (_liked != null) {
      if (nowMs - _likedShownMs > const Duration(minutes: 10).inMilliseconds) _liked = null; // passed or ignored: it goes away
      return _liked;
    }
    if (nowMs - _likedCheckedMs < 15000 || _lineFull.length < 2 || me.lat == 0) return null;
    _likedCheckedMs = nowMs;
    final pick = _likedPicker.pick(
      suggestions: places.rideSuggestions,
      route: [for (final p in _lineFull) (p.latitude, p.longitude)],
      myLat: me.lat, myLng: me.lng, nowLocal: DateTime.now(), nowMs: nowMs,
      rideStartMs: convoy.startedAtEpochMs, lastStopEndMs: places.lastStopEndMs, alertOpen: open);
    if (pick != null) { _likedPicker.markShown(pick.suggestion.placeId, nowMs); _liked = pick; _likedShownMs = nowMs; }
    return pick;
  }

  void _addLikedStop(ConvoyService service, RideSuggestionPick pick) {
    final sug = pick.suggestion;
    final p = PickedPlace(name: sug.name, lat: sug.lat, lng: sug.lng, category: sug.isStay ? 'REST' : 'FOOD', plannedDwellMin: sug.isStay ? 0 : 30);
    final lead = service.canEditRoute;
    final ok = lead ? service.addStop(p) : service.suggestStop(p);
    setState(() => _liked = null);
    ScaffoldMessenger.maybeOf(context)?..clearSnackBars()..showSnackBar(SnackBar(content: Text(!ok
        ? 'Could not send. Reconnect and try again.'
        : (lead ? '${sug.name} added as a stop.' : 'Suggested ${sug.name} to the trip owner and the Lead.'))));
  }

  RouteMatch? _trimKey;
  List<LatLng> _lineTrimmed = const [];

  Future<void> _loadDismissed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final saved = prefs.getStringList('coroute_dismissed_alerts_${widget.convoyId}');
      if (saved != null && saved.isNotEmpty) {
        setState(() => _dismissed.addAll(saved));
      }
    } catch (_) {}
  }

  /// v3.62 QA5 (B34, B36: the SOS button sat on "Navigate to QA", "Call QA" / "View Emergency" were under the sheet):
  /// while an emergency card shows, the portrait sheet opens at most to just under the SOS button, which rides on the
  /// sheet's edge below the card ([RideSheet.strictMax]: on a small phone with large text it may not open at all; the
  /// banner's "View Emergency" has the details).
  double _emergencySheetMax(double sheetMax, double h, double sosSize) {
    final edge = _criticalBottom.value;
    if (!_emergencyTop || edge <= 0 || h <= 0) return sheetMax;
    final room = h - edge - Space.s8 - sosSize - Space.s12;
    return math.min(sheetMax, room / h).clamp(0.05, sheetMax).toDouble();
  }

  /// v3.62 QA5 (item 10): Back with the ride sheet open closes the sheet (it used to send the app to the background).
  bool _onBack() {
    final sheet = _sheetKey.currentState;
    if (!mounted || sheet == null || !sheet.isExpanded) return false;
    sheet.collapse();
    return true;
  }

  /// The emergency card's bottom edge moved: the sheet's largest size follows it.
  void _onCriticalEdge() {
    if (mounted && _emergencyTop) setState(() {});
  }

  void _dismissAlert(String key) {
    if (!mounted) return;
    if (_autoDismissKey == key) {
      _autoDismissTimer?.cancel();
      _autoDismissTimer = null;
      _autoDismissKey = null;
      _autoDismissDurationSec = null;
    }
    setState(() => _dismissed.add(key));
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('coroute_dismissed_alerts_${widget.convoyId}', _dismissed.toList()).ignore();
    }).ignore();
  }

  void _scheduleAutoDismiss(String key, int seconds, {required bool dismissible}) {
    if (seconds <= 0 || !dismissible || key == 'MY_SOS') {
      _autoDismissTimer?.cancel();
      _autoDismissTimer = null;
      _autoDismissKey = key;
      _autoDismissDurationSec = seconds;
      return;
    }
    if (_autoDismissKey == key && _autoDismissDurationSec == seconds && _autoDismissTimer != null) return;
    _autoDismissTimer?.cancel();
    _autoDismissKey = key;
    _autoDismissDurationSec = seconds;
    _autoDismissTimer = Timer(Duration(seconds: seconds), () {
      _autoDismissTimer = null;
      _autoDismissKey = null;
      _autoDismissDurationSec = null;
      _dismissAlert(key);
    });
  }

  void _cancelAutoDismiss() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _autoDismissKey = null;
    _autoDismissDurationSec = null;
  }

  RouteObserver<ModalRoute<void>> get _effectiveRouteObserver =>
      widget.routeObserver ?? appRouteObserver;

  void _subscribeRouteObserver() {
    final route = ModalRoute.of(context);
    final observer = _effectiveRouteObserver;
    if (route != _subscribedRoute || observer != _subscribedObserver) {
      _subscribedObserver?.unsubscribe(this);
      _subscribedRoute = route;
      _subscribedObserver = observer;
      if (route != null) {
        observer.subscribe(this, route);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _subscribeRouteObserver();
    _syncWakelock();
    BikeSpriteCache.precache(context); // 3.56 the 3D bike images, decoded before the first marker
  }

  @override
  void didPushNext() {
    _isRouteObscured = true;
    _syncWakelock();
  }

  @override
  void didPopNext() {
    _isRouteObscured = false;
    _syncWakelock();
  }

  @override
  void didPop() {
    _isRouteObscured = true;
    _syncWakelock();
  }

  @override
  void didPush() {
    _isRouteObscured = false;
    _syncWakelock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncWakelock();
    if (state == AppLifecycleState.resumed) _checkPreciseLocation();
  }

  @override
  void initState() {
    super.initState();
    final openTimer = Stopwatch()..start(); // v3.64 B18: cockpit created -> first frame
    WidgetsBinding.instance.addPostFrameCallback((_) => PerfStats.instance.add('cockpit_open', openTimer.elapsedMilliseconds));
    _loadDismissed();
    _criticalBottom.addListener(_onCriticalEdge); // v3.62 QA5
    LiveCockpitMapScreen._backHandler = _onBack; // v3.62 QA5 item 10
    RiderStopsLivePref.load().ignore(); // 3.56: the saved "Where riders stop" choice (off by default)
    WidgetsBinding.instance.addObserver(this);
    _powerSaveTimer = Timer.periodic(PowerSaveTip.checkEvery, (_) => _checkPowerSave());
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkPowerSave());

    widget.focus?.addListener(_onFocusRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _rideEssentials = context.read<RideEssentialsCoordinator?>();
      if (_rideEssentials != null) {
        _essentials = _rideEssentials!.essentials;
        _rideEssentials!.addListener(_essentialsChanged);
      } else {
        _localGuide.addListener(_onGuide);
      }
      _auth = context.read<AuthService>();
      _guide.onFuelStopDone = _onFuelStopDone;
      _roadCareSafety = context.read<SafetyService?>();
      _roadCareSafety?.roadCare
        ?..activeLine = _roadCareLine
        ..roadData = _roadCareData;
      final s = context.read<ConvoyService>();
      _convoys = s;
      s.addListener(_onConvoyUpdate);
      _trailSub = s.myFixes.listen(_onMyFix); // v3.64 ridden track drawn from my own fixes at once
      // v3.64 fuel (A1): the fuel level is unknown or stale -> one-tap gauge, after the cockpit is up.
      _fuelGaugePromptTimer?.cancel();
      // v3.62 QA (the modal "How much fuel is in the tank?" sheet covered the SOS button on cockpit resume): the question
      // is an inline card under the top cards (the SOS button is drawn above it), held back while any SOS / crash alert
      // is open (mine or another rider's) and shown once it ends. See [FuelGaugeCard.mayShow].
      _fuelGaugePromptTimer = Timer(const Duration(seconds: 2), () async {
        if (!mounted || (_lockCockpit?.locked ?? false)) return;
        final fuelSafety = context.read<SafetyService?>();
        final ev = fuelSafety?.fuelAhead?.type == BikeFuelType.ev;
        final bool needed;
        if (widget.debugFuelGaugeNeeded != null) {
          needed = await widget.debugFuelGaugeNeeded!();
        } else {
          if (fuelSafety == null) return;
          await fuelSafety.ensureFuelLoaded();
          needed = fuelSafety.needsFuelGauge;
        }
        if (!mounted || !needed) return;
        setState(() => _fuelAsk = (title: null, ev: ev));
      });
      // v3.64 route weather (#53): live WEATHER_UPDATE badges / changes; spoken at normal priority, never during an SOS.
      _routeWeather = context.read<RouteWeatherService?>();
      final voiceForWeather = context.read<VoiceService?>();
      _routeWeather?.attachRide(
        widget.convoyId,
        events: context.read<RealtimeService?>()?.events,
        speak: (text, key) => voiceForWeather?.speakConvoyAnnouncement(text, dedupeKey: key).ignore(),
        sosOpen: () => SosHoldScreen.isOpen || (_convoys?.allConvoys[widget.convoyId]?.activeAlerts.any((a) => !a.resolved) ?? false),
      );
      // 3.55 ride chat: long texts are not spoken and typing is hidden while moving (same gate).
      s.rideMoving = _chatMoving;
      _onConvoyUpdate();
      try {
        _theme = Provider.of<ThemeController?>(context, listen: false);
      } catch (_) {
        _theme = null;
      }
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onAnyPointer);
      _pointerRouted = true;
      _settingsRef = context.read<SettingsService?>();
      _settingsRef?.addListener(_onScreenSettings);
      _lockCockpit = context.read<LockScreenCockpitService?>();
      _lockCockpit?.addListener(_onLockCockpit);
      _phoneCall = context.read<PhoneCallService?>();
      _phoneCall?.addListener(_onPhoneCallChanged);
      _syncWakelock();
      _onFocusRequest();
      _syncEssentials(category: 'FUEL', force: true);
      _checkPreciseLocation();

      _intercomService = context.read<IntercomService?>();
      final existingDetector = context.read<SirenAcousticDetector?>();
      if (existingDetector != null) {
        _sirenDetector = existingDetector;
        _ownsSirenDetector = false;
      }
      // 3.55 platform: no private detector any more. Nothing feeds it audio (no PTT/VOX hook
      // calls processPcmChunk), so it was idle memory; the siren pill shows only when an app
      // level SirenAcousticDetector is provided with a real audio source.
      _sirenDetector?.activeSirenNotifier.addListener(_onSirenAlert);
      // FEAT-MIC-01: the microphone stays OFF by default; the siren detector is never fed
      // continuous background audio (capture only while the rider holds PTT or uses VOX).

      final existingRemote = context.read<BleRemoteService?>();
      if (existingRemote != null) {
        _bleRemote = existingRemote;
        _ownsBleRemote = false;
      } else {
        final intercom = context.read<IntercomService?>();
        final safety = context.read<SafetyService?>();
        final convoys = context.read<ConvoyService?>();
        _bleRemote = BleRemoteService(
          intercomService: intercom,
          safetyService: safety,
          convoyService: convoys,
        );
        _ownsBleRemote = true;
      }
      _bleRemote?.statusNotifier.addListener(_onRemoteStatus);
      _bleRemote?.calmBinding = _buildCalmRemoteBinding();
      final voiceCmds = context.read<VoiceCommandService?>();
      _voiceCommands = voiceCmds;
      if (voiceCmds != null) {
        _bleRemote?.voiceCommandTrigger = voiceCmds.startListening;
        voiceCmds.bindCockpit(
          routeGuide: () => _guide,
          isMoving: () => !_advice.tapGate.canTap,
          nearestFuel: () => _nearestPlaceOf(PoiCategory.fuel),
          nearestHospital: () => _nearestPlaceOf(PoiCategory.hospital),
          openExternalMaps: ({String? preferredApp}) async {
            final convoy = _convoys?.activeConvoy;
            final uid = _convoys?.myUserId;
            final me = (convoy == null || uid == null) ? null : convoy.riders[uid];
            if (convoy == null || me == null) return false;
            final next = convoy.stopPoints.where((s) => !s.isVisited).firstOrNull;
            final double? lat = next?.lat ?? (RideFacts.hasDestination(convoy) ? convoy.destinationLat : null);
            final double? lng = next?.lng ?? (RideFacts.hasDestination(convoy) ? convoy.destinationLng : null);
            if (lat == null || lng == null || (lat == 0 && lng == 0)) return false;
            final label = next?.name.isNotEmpty == true ? next!.name : (convoy.destinationName.isNotEmpty ? convoy.destinationName : 'Destination');
            return navigateTo(
              lat,
              lng,
              label: label,
              startLat: RideFacts.hasPosition(me) ? me.lat : null,
              startLng: RideFacts.hasPosition(me) ? me.lng : null,
              twoWheeler: NavHandoff.isTwoWheeler(me.vehicleKind),
            );
          },
        );
      }
      BiometricSafetyBridge().snapshotNotifier.addListener(_onBiometricSnapshot);
      SmartAirbagBridgeService().connectionStateNotifier.addListener(_onAirbagUpdate);
      SmartAirbagBridgeService().telemetryNotifier.addListener(_onAirbagUpdate);

      final helmetVoice = context.read<HelmetVoiceService?>();
      _helmetVoice = helmetVoice;
      // Default microphone capture disabled on cockpit mount
      _helmetVoice?.stopListening();
    });
  }

  void _onRemoteStatus() {
    if (mounted) setState(() {});
  }

  void _onBiometricSnapshot() {
    if (mounted) setState(() {});
  }

  void _onAirbagUpdate() {
    if (mounted) setState(() {});
  }

  void _onSirenAlert() {
    _noteAlert();
    if (mounted) setState(() {});
  }

  /// An alert came (siren, a new important / critical card): the full cockpit at normal brightness at once.
  void _noteAlert() {
    _lastAlertMs = DateTime.now().millisecondsSinceEpoch;
    if (_chromeHidden) scheduleMicrotask(() => _setChromeHidden(false));
    if ((_dimmed || _aodOn) && mounted) scheduleMicrotask(() { if (mounted) _syncWakelock(); });
  }

  /// Locked mode, keyguard or heat changed.
  void _onLockCockpit() {
    if (!mounted) return;
    final wakeMs = _lockCockpit?.lastWakeMs ?? 0;
    if (wakeMs > _lastSeenWakeMs) {
      _lastSeenWakeMs = wakeMs;
      if (wakeMs > _lastTouchMs) _lastTouchMs = wakeMs;
    }
    setState(() {});
    _syncWakelock();
  }

  void _onPhoneCallChanged() {
    if (mounted) _syncWakelock();
  }

  /// Settings › Ride screen changed (idle display, keep screen on).
  void _onScreenSettings() {
    if (mounted) _syncWakelock();
  }

  /// Tells the lock-screen cockpit service whether this ride screen is the one in front.
  void _reportCockpit() {
    final svc = _lockCockpit;
    if (svc == null || !mounted) return;
    final route = ModalRoute.of(context);
    var active = false;
    try {
      final s = _convoys;
      final convoy = s == null ? null : (s.allConvoys[widget.convoyId] ?? s.activeConvoy);
      active = s != null &&
          convoy != null &&
          !_isTerminalTripStatus(convoy.tripStatus) &&
          (s.activeGroupId == null || s.activeGroupId == widget.convoyId);
    } catch (_) {
      active = false;
    }
    _reportedRoute = route;
    svc.setCockpit(route: route, visible: widget.isVisible && active);
  }

  @override
  void didUpdateWidget(covariant LiveCockpitMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.focus, widget.focus)) {
      oldWidget.focus?.removeListener(_onFocusRequest);
      widget.focus?.addListener(_onFocusRequest);
    }
    if (oldWidget.convoyId != widget.convoyId) {
      _dismissed.clear();
      _loadDismissed();
    }
    if (oldWidget.isVisible != widget.isVisible ||
        oldWidget.routeObserver != widget.routeObserver) {
      if (oldWidget.routeObserver != widget.routeObserver) {
        _subscribeRouteObserver();
      }
      _syncWakelock();
    }
  }

  /// The route status or the active line changed (a new route arrived, or I
  /// am back on the plan). Called from a convoy update or a finished route
  /// request, never while building.
  void _onGuide() {
    if (mounted) _syncEssentials();
    if (mounted) setState(() {});
  }

  GeoService _geoService() => _geo ??= GeoService(context.read<ApiClient>());

  Future<RouteModel?> _fetchRoute(List<(double, double)> waypoints) async {
    if (!mounted) return null;
    return _geoService().route(waypoints);
  }

  /// Every convoy change: keep the guide on the current plan and give it my
  /// newest fix. Only while the app is on screen: in the background nothing
  /// is matched or fetched (the ongoing notification works as before).
  void _onConvoyUpdate() {
    final s = _convoys;
    if (s == null || !mounted) return;
    // The shared guide may be a new one for a new ride session: keep my fuel-stop callback on it.
    _guide.onFuelStopDone ??= _onFuelStopDone;
    _syncWakelock();
    final convoy = s.allConvoys[widget.convoyId];
    final uid = _auth?.currentUserId ?? s.myUserId ?? '';
    if (convoy == null || uid.isEmpty) return;
    _syncCalmEffects(s, convoy, uid);
    final me = convoy.riders[uid];
    _checkAutoOfflineMapPreparation(convoy, me);
    if (me != null) _updateAdvisories(s, convoy, me);
    if (_rideEssentials != null) {
      if (_essentials?.snapshot == null && convoy.route != null) {
        _syncEssentials(category: 'FUEL');
      }
      return;
    }
    _guide.setConvoy(convoy, uid);
    if (!s.isRealGpsActive) return;
    final life = WidgetsBinding.instance.lifecycleState;
    final inactiveOverKeyguard = life == AppLifecycleState.inactive && (_lockCockpit?.overKeyguard ?? false);
    if (life != null && life != AppLifecycleState.resumed && !inactiveOverKeyguard) return;
    if (me == null || !RideFacts.hasPosition(me)) return;
    _guide.onFix(
      lat: me.lat,
      lng: me.lng,
      speedKmh: me.speedKmh,
      accuracyM: s.myFixAccuracyM,
      nowMs: DateTime.now().millisecondsSinceEpoch,
      online: s.isOnline,
      lowData: s.settings?.lowData ?? false,
    );
    _syncEssentials();

    // Auto-detect stop reason when stationary near a fuel/charging station (minimal rider input)
    if (me.speedKmh < 3 && me.statusReason.isEmpty) {
      final nearestFuel = _essentials?.upcoming.where((e) => e.category == 'FUEL' || e.category == 'EV').firstOrNull;
      if (nearestFuel != null && me.lat != 0 && me.lng != 0) {
        final distM = GeoMath.haversine(me.lat, me.lng, nearestFuel.lat, nearestFuel.lng);
        if (distM <= 250) {
          s.updateStatusReason(userId: me.userId, reason: 'FUELING', message: 'At ${nearestFuel.name}');
        }
      }
    } else if (me.speedKmh > 15 && me.statusReason == 'FUELING') {
      // Auto-clear fueling status after rider resumes riding on the road
      s.updateStatusReason(userId: me.userId, reason: '', message: '');
    }
  }

  /// Automatically prepares map tiles around rider location, active route corridor (2.5 km),
  /// stops, destination, and nearby group members in background during normal riding.
  void _checkAutoOfflineMapPreparation(ConvoyModel convoy, RiderModel? me) {
    if (!mounted) return;
    final prefetcher = context.read<TilePrefetcher?>();
    if (prefetcher == null || prefetcher.running) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final pos = (me != null && RideFacts.hasPosition(me)) ? (me.lat, me.lng) : null;

    final movedSignificant = pos != null &&
        (_lastPrepRiderPos == null ||
            GeoMath.haversine(pos.$1, pos.$2, _lastPrepRiderPos!.$1, _lastPrepRiderPos!.$2) > 1000);

    if (_lastAutoMapPrepMs == 0 || (now - _lastAutoMapPrepMs > 120000) || movedSignificant) {
      _lastAutoMapPrepMs = now;
      _lastPrepRiderPos = pos;

      final stops = [for (final s in convoy.plannedStops) (s.lat, s.lng)];
      final dest = (convoy.destinationLat != 0.0 && convoy.destinationLng != 0.0)
          ? (convoy.destinationLat, convoy.destinationLng)
          : null;
      final members = [
        for (final r in convoy.riders.values)
          if (r.userId != me?.userId && RideFacts.hasPosition(r)) (r.lat, r.lng)
      ];

      prefetcher.prepareActiveRide(
        routeLine: convoy.routeLine,
        riderLocation: pos,
        stops: stops,
        destination: dest,
        groupMembers: members,
        label: convoy.name,
        tripId: convoy.groupId,
      ).ignore();
    }
  }

  /// "Show on map" from the Alerts tab: centre on the rider and open their card.
  void _onFocusRequest() {
    final req = widget.focus?.take();
    if (req == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final r = context.read<ConvoyService>().allConvoys[widget.convoyId]?.riders[req.userId];
      if (r == null) return;
      if (RideFacts.hasPosition(r)) _focus(r.lat, r.lng);
      _openRider(r);
    });
  }

  /// The part of the active line still to ride, as map points. Before I
  /// first reach the planned route (riding to the start) the whole line.
  List<LatLng> _activeLine(List<LatLng> planPoints) {
    final active = _guide.active;
    if (active == null || !active.isUsable) return planPoints;
    if (!identical(active, _lineSource) || _lineVersion != _guide.routeVersion) {
      _lineSource = active;
      _lineVersion = _guide.routeVersion;
      _lineFull = [for (final (lat, lng) in active.points) LatLng(lat, lng)];
      _trimKey = null;
    }
    final m = _guide.started ? active.matched : null;
    if (m == null) return _lineFull;
    if (!identical(m, _trimKey)) {
      _trimKey = m;
      final from = m.index + 1;
      _lineTrimmed = [LatLng(m.lat, m.lng), if (from < _lineFull.length) ..._lineFull.sublist(from)];
    }
    return _lineTrimmed;
  }

  /// v3.64 ridden track: each of my fixes goes on the line at once; the map redraws it at most once a
  /// second (a timer catches the last fix of a burst). One trail per ride, kept when the cockpit reopens.
  void _onMyFix(TrackPoint fix) {
    if (!mounted) return;
    final ride = widget.convoyId;
    if (_trailRide != ride) {
      _trailRide = ride;
      _trail = LiveTrails.of(ride);
      _trailDrawnVersion = -1;
    }
    final trail = _trail!;
    if (!trail.add(fix.lat, fix.lng, tsMs: fix.ts, accuracyM: fix.accuracyM)) return;
    _scheduleTrailRedraw();
  }

  void _scheduleTrailRedraw() {
    final trail = _trail;
    if (trail == null || !mounted || _trailTimer != null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final wait = trail.waitMs(now);
    if (wait < 0) return;
    _trailTimer = Timer(Duration(milliseconds: wait), () {
      _trailTimer = null;
      if (!mounted) return;
      // In the background nothing is drawn; the trail keeps growing and is drawn on return.
      final life = WidgetsBinding.instance.lifecycleState;
      if (life != null && life != AppLifecycleState.resumed) return;
      setState(() {});
    });
  }

  /// The trail as map lines for this build (rebuilt only when it changed).
  List<List<LatLng>> _trailFor(String rideId) {
    if (_trailRide != rideId) {
      _trailRide = rideId;
      _trail = LiveTrails.of(rideId);
      _trailDrawnVersion = -1;
    }
    final trail = _trail!;
    if (trail.version != _trailDrawnVersion) {
      _trailDrawnVersion = trail.version;
      _trailLines = [
        for (final piece in trail.pieces) [for (final (lat, lng) in piece) LatLng(lat, lng)],
      ];
    }
    trail.markDrawn(DateTime.now().millisecondsSinceEpoch);
    return _trailLines;
  }

  /// v3.64 (lib/domain/route/provisional_route.dart): the planned route when it ends at the destination;
  /// else this ride's last good route; else at once a dashed guide start -> stops -> destination while the
  /// gateway is still working out the new route (it used to show nothing, or the route to the OLD destination).
  List<LatLng> _routeFor(ConvoyModel convoy, RiderModel me) {
    final dest = RideFacts.hasDestination(convoy) ? (convoy.destinationLat, convoy.destinationLng) : null;
    final start = (convoy.startLat != null && convoy.startLng != null) ? (convoy.startLat!, convoy.startLng!) : null;
    // My position only matters for a guide without a start point; ~100 m steps are plenty for that.
    final meKey = (start == null && RideFacts.hasPosition(me)) ? ((me.lat * 1000).round(), (me.lng * 1000).round()) : null;
    final key = (dest, start, meKey, convoy.stopPoints);
    if (!identical(convoy.route, _routeKey) || !identical(convoy.routeBreadcrumbs, _breadcrumbKey) || key != _routeChoiceKey) {
      _routeKey = convoy.route;
      _breadcrumbKey = convoy.routeBreadcrumbs;
      _routeChoiceKey = key;
      final route = convoy.route;
      final line = convoy.routeLine;
      if (route != null && !route.approximate && dest != null && ProvisionalRoute.endsAt(line, dest)) {
        RouteLineCache.put(convoy.groupId, line);
      }
      final choice = ProvisionalRoute.choose(
        routeLine: line,
        hasRoute: route != null && route.points.length >= 2,
        dest: dest,
        start: start,
        me: RideFacts.hasPosition(me) ? (me.lat, me.lng) : null,
        stops: [for (final s in convoy.plannedStops) (s.lat, s.lng)],
        cached: RouteLineCache.of(convoy.groupId),
      );
      _routeProvisional = choice.provisional;
      _routePoints = [for (final (lat, lng) in choice.points) LatLng(lat, lng)];
    }
    return _routePoints;
  }

  RideSnapshot _snapshotFor(ConvoyModel convoy, String uid) {
    final cached = _snap;
    if (cached != null && identical(convoy, _snapConvoy) && uid == _snapUser) return cached;
    _snapConvoy = convoy;
    _snapUser = uid;
    return _snap = RideFacts.snapshot(convoy, uid);
  }

  List<InAppAlert> _alertsFor(TimelineService? timeline, ConvoyModel convoy, String uid, int nowMs) {
    if (timeline == null || timeline.groupId != convoy.groupId) return const [];
    final viewer = alertViewerFor(convoy, uid);
    if (viewer == null) return const [];
    final events = timeline.events;
    if (identical(events, _alertsKey) && nowMs - _alertsAt < 30000) return _timelineAlerts;
    _alertsKey = events;
    _alertsAt = nowMs;
    return _timelineAlerts = inAppAlerts(events, viewer, nowMs: nowMs, policy: _policy);
  }

  @override
  void dispose() {
    _subscribedObserver?.unsubscribe(this);
    _subscribedObserver = null;
    _subscribedRoute = null;
    WidgetsBinding.instance.removeObserver(this);
    _convoys?.removeListener(_onConvoyUpdate);
    _trailSub?.cancel();
    _routeWeather?.detachRide(widget.convoyId);
    _trailTimer?.cancel();
    _powerSaveTimer?.cancel();
    _fuelGaugePromptTimer?.cancel();
    if (_convoys?.rideMoving == _chatMoving) _convoys?.rideMoving = null;
    widget.focus?.removeListener(_onFocusRequest);
    _rideEssentials?.removeListener(_essentialsChanged);
    if (_guide.onFuelStopDone == _onFuelStopDone) _guide.onFuelStopDone = null;
    final roadCare = _roadCareSafety?.roadCare;
    if (roadCare != null && roadCare.activeLine == _roadCareLine) roadCare.activeLine = null;
    if (roadCare != null && roadCare.roadData == _roadCareData) roadCare.roadData = null;
    if (_rideEssentials == null) {
      _localGuide.removeListener(_onGuide);
      _localGuide.dispose();
      _essentials?.removeListener(_essentialsChanged);
      _essentials?.dispose();
    }
    _waitTimer?.cancel();
    _staleTimer?.cancel();
    _hideTimer?.cancel();
    _tapGateTimer?.cancel();
    _autoDismissTimer?.cancel();
    _hudToastTimer?.cancel();
    _calmUiTimer?.cancel();
    if (_bleRemote != null) _bleRemote!.calmBinding = null;
    _awakeTimer?.cancel();
    if (_pointerRouted) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
      _pointerRouted = false;
    }
    if (_dimmed) SafetyNative.windowBrightness(null).ignore();
    _settingsRef?.removeListener(_onScreenSettings);
    _lockCockpit?.removeListener(_onLockCockpit);
    _phoneCall?.removeListener(_onPhoneCallChanged);
    if (_aodOn) _lockCockpit?.aodShowing = false;
    _lockCockpit?.clearCockpit(_reportedRoute);
    final theme = _theme;
    if (_rideDarkWanted && theme != null) scheduleMicrotask(() => theme.setRideDarkOverride(false));
    _navCam.removeListener(_onNavCamChanged);
    _navCam.dispose();
    _sheetTop.dispose();
    _sheetExpansion.dispose();
    _topCardsBottom.dispose();
    _criticalBottom.removeListener(_onCriticalEdge);
    if (LiveCockpitMapScreen._backHandler == _onBack) LiveCockpitMapScreen._backHandler = null;
    _criticalBottom.dispose();
    _topBarBottom.dispose();
    _columnRect.dispose();
    if (_intercomService?.onMicChunk == _sirenDetector?.processPcmChunk) {
      _intercomService?.onMicChunk = null;
    }
    _sirenDetector?.activeSirenNotifier.removeListener(_onSirenAlert);
    if (_ownsSirenDetector) {
      _sirenDetector?.dispose();
    }
    _bleRemote?.statusNotifier.removeListener(_onRemoteStatus);
    BiometricSafetyBridge().snapshotNotifier.removeListener(_onBiometricSnapshot);
    SmartAirbagBridgeService().connectionStateNotifier.removeListener(_onAirbagUpdate);
    SmartAirbagBridgeService().telemetryNotifier.removeListener(_onAirbagUpdate);
    if (_ownsBleRemote) {
      _bleRemote?.dispose();
    }
    _voiceCommands?.unbindCockpit();
    _helmetVoice?.stopListening();
    final activeTripConvoy = _convoys?.allConvoys[widget.convoyId] ?? _convoys?.activeConvoy;
    final tripLive = activeTripConvoy != null && activeTripConvoy.tripStatus != 'ENDED';
    if (!tripLive) {
      _intercomService?.stopCaptureOnTripEnd();
    }
    if (_wakelockActive || _keepScreenOn) {
      _wakelockActive = false;
      WakelockPlus.disable().catchError((e) => debugPrint('Wakelock dispose note: $e'));
    }
    super.dispose();
  }

  Future<void> _toggleKeepScreenOn() async {
    final next = !_keepScreenOn;
    _keepScreenOn = next;
    if (mounted) setState(() {});
    await _syncWakelock();
  }

  bool _calculateShouldKeepScreenOn() {
    if (!_keepScreenOn) return false;

    final emergency = SosHoldScreen.isOpen || EmergencySosSheet.isShowing || (_roadCareSafety?.emergencyOpen ?? false);
    final inPhoneCall = _phoneCall?.isCallActive ?? false;
    if (inPhoneCall && !emergency) {
      return false;
    }

    final life = WidgetsBinding.instance.lifecycleState;
    final allowInactiveOverKeyguard = life == AppLifecycleState.inactive && ((_lockCockpit?.overKeyguard ?? false) || emergency);
    if (life == AppLifecycleState.paused ||
        life == AppLifecycleState.hidden ||
        life == AppLifecycleState.detached ||
        (life == AppLifecycleState.inactive && !allowInactiveOverKeyguard)) {
      return false;
    }

    if (!widget.isVisible) return false;

    if (_isRouteObscured) return false;

    if (mounted) {
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        return false;
      }
    }

    final s = _convoys ?? (mounted ? _tryReadConvoyService() : null);
    if (s == null) {
      return true;
    }
    if (s.activeGroupId != null && s.activeGroupId != widget.convoyId) {
      return false;
    }
    final convoy = s.allConvoys[widget.convoyId] ?? s.activeConvoy;
    if (convoy == null || _isTerminalTripStatus(convoy.tripStatus)) {
      return false;
    }

    return _evaluateAwake(s, convoy).keepOn;
  }

  /// Any touch anywhere in the app wakes the dimmed ride screen and restarts the 30 s.
  void _onAnyPointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    // The Ride AOD's "Hold SOS" hint can be held without waking the full cockpit first.
    if (_aodOn && RideAodView.sosPointerDown) return;
    _lastTouchMs = DateTime.now().millisecondsSinceEpoch;
    if (_dimmed && mounted) _syncWakelock();
  }

  /// Riding with the ride screen in front: keep on (dim after 30 s) unless parked or low battery.
  ScreenAwakeDecision _evaluateAwake(ConvoyService s, ConvoyModel convoy) {
    final now = DateTime.now().millisecondsSinceEpoch;
    var moving = true;
    var battery = -1;
    var charging = false;
    try {
      final me = convoy.riders[s.myUserId ?? _auth?.currentUserId ?? ''];
      moving = me == null || me.speedKmh >= RideThresholds.movingSpeedKmh;
      battery = s.currentBatteryLevel;
      charging = s.isCharging;
    } catch (_) {
      // Partial test doubles of the service: no battery information (never blocks).
    }
    if (moving) {
      _parkedSinceMs = 0;
    } else if (_parkedSinceMs == 0) {
      _parkedSinceMs = now;
    }
    final emergency = SosHoldScreen.isOpen ||
        EmergencySosSheet.isShowing ||
        (_roadCareSafety?.emergencyOpen ?? false) ||
        convoy.activeAlerts.any((a) => !a.resolved);
    final settings = _settingsRef;
    final d = ScreenAwakePolicy.decide(
      riding: true,
      foreground: true,
      userKeepOn: true,
      nowMs: now,
      lastTouchMs: _lastTouchMs,
      parkedSinceMs: _parkedSinceMs,
      batteryPercent: battery,
      charging: charging,
      emergencyOpen: emergency,
      // v3.60: the cockpit is never replaced by the black AOD; idle only dims it a little.
      idleMode: rideAodEnabled ? (settings?.rideIdleMode ?? RideIdleMode.aod) : RideIdleMode.dim,
      keepOnMode: settings?.keepScreenOnMode ?? KeepScreenOnMode.whileMoving,
      lastAlertMs: _lastAlertMs,
      thermalStatus: _lockCockpit?.thermalStatus ?? 0,
      lockedOnKeyguard: _lockCockpit?.locked ?? false,
    );
    final before = _awake;
    _awake = d;
    final notice = d.notice;
    if (notice != null && (before == null || before.reason != d.reason)) {
      // Say why the screen may sleep now (never during a build: the toast calls setState).
      scheduleMicrotask(() {
        if (mounted) _showHudToast(notice, Icons.screen_lock_portrait_rounded);
      });
    }
    _armAwakeTimer(d, now);
    return d;
  }

  /// One timer for the next dim / parked change instead of polling.
  void _armAwakeTimer(ScreenAwakeDecision d, int now) {
    _awakeTimer?.cancel();
    _awakeTimer = null;
    final at = ScreenAwakePolicy.nextChangeAt(
      current: d,
      nowMs: now,
      lastTouchMs: _lastTouchMs,
      parkedSinceMs: _parkedSinceMs,
      lastAlertMs: _lastAlertMs,
      keepOnMode: _settingsRef?.keepScreenOnMode ?? KeepScreenOnMode.whileMoving,
      lockedOnKeyguard: _lockCockpit?.locked ?? false,
    );
    if (at == null) return;
    _awakeTimer = Timer(Duration(milliseconds: at - now), () {
      _awakeTimer = null;
      if (mounted) _syncWakelock();
    });
  }

  /// Lowers only CoRoute's window brightness (the system setting is never changed): dimmed cockpit or Ride AOD.
  void _syncBrightness(double? value) {
    if (value == _brightness) return;
    _brightness = value;
    _dimmed = value != null;
    SafetyNative.windowBrightness(value).ignore();
  }

  /// The black Ride AOD over the cockpit (idle with the screen kept on).
  void _syncAod(bool on) {
    // v3.60 owner decision: no black Ride AOD (speed and next turn on black). The cockpit itself stays on screen.
    if (!rideAodEnabled) on = false;
    if (on == _aodOn) return;
    _aodOn = on;
    _lockCockpit?.aodShowing = on;
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// Battery saver during an active ride: the dark ride theme and dark map.
  void _syncRideDark() {
    var want = false;
    try {
      final s = _convoys;
      final convoy = s == null ? null : (s.allConvoys[widget.convoyId] ?? s.activeConvoy);
      want = s != null && convoy != null && !_isTerminalTripStatus(convoy.tripStatus) && (s.batterySaverActive || _nightManual);
    } catch (_) {
      want = false;
    }
    if (want == _rideDarkWanted) return;
    _rideDarkWanted = want;
    final theme = _theme;
    if (theme == null) return;
    // Never notify the theme listeners in the middle of a build.
    scheduleMicrotask(() => theme.setRideDarkOverride(want));
  }

  ConvoyService? _tryReadConvoyService() {
    try {
      return context.read<ConvoyService?>();
    } catch (_) {
      return null;
    }
  }

  static bool _isTerminalTripStatus(String? status) {
    if (status == null) return false;
    final s = status.trim().toUpperCase();
    return s == 'ENDED' || s == 'CANCELLED' || s == 'COMPLETED';
  }

  Future<void> _syncWakelock() async {
    _navCam.setForeground(_mapOnScreen());
    final shouldKeepOn = _calculateShouldKeepScreenOn();
    if (!shouldKeepOn) {
      _awakeTimer?.cancel();
      _awakeTimer = null;
    }
    _syncBrightness(shouldKeepOn ? _awake?.brightness : null);
    _syncAod(shouldKeepOn && _awake?.display == RideDisplay.aod);
    _syncRideDark();
    _reportCockpit();
    if (shouldKeepOn == _wakelockActive) return;
    _wakelockActive = shouldKeepOn;
    try {
      if (shouldKeepOn) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (e) {
      debugPrint('Wakelock sync note: $e');
    }
  }

  // ---------------------------------------------------------------- actions

  /// Round 7: "Is this limit wrong?" for the road I am standing on (never while moving).
  void _openWrongLimit() {
    final roads = _roadCareSafety?.roadData;
    if (roads == null || roads.shownLimits.isEmpty || !_advice.tapGate.canTap || (_lockCockpit?.locked ?? false)) return;
    _popup<void>('wrong_limit', () => WrongLimitSheet.show(context, shown: roads.shownLimits.last, roads: roads));
  }

  /// The SOS from the ride notification: the hold screen (also over the lock
  /// screen); nothing is sent unless the rider holds SOS there.
  Future<void> _openSosHold(ConvoyService service, AuthService auth) async {
    final send = await SosHoldScreen.show(context);
    if (!send) return;
    if (!mounted) {
      if (!(SafetyService.hasInstance && SafetyService.instance.alarm != null)) {
        SafetyNative.alarmWindow(false).ignore();
      }
      return;
    }
    await _triggerSos(service, auth, overLockScreen: true);
  }

  /// The one SOS path: type CRASH_OR_EMERGENCY, kept on the phone and re-sent after a dead zone
  /// by ConvoyService, then the SOS sheet with the delivery state.
  ///
  /// Round 7 (SosFastPath): with a position already in memory (my rider record, else the safety
  /// service's last fix) the SOS is sent in this call, before any await and before any UI work.
  /// Without one: the system's last known position (at most 300 ms), else a fresh fix (at most
  /// 5 s, as before), then the SOS goes out whatever happened.
  Future<void> _triggerSos(ConvoyService service, AuthService auth, {bool overLockScreen = false}) async {
    final keepOverLock = overLockScreen || (_lockCockpit?.locked ?? false);
    final uid = auth.currentUserId ?? service.myUserId ?? '';
    final me = service.activeConvoy?.riders[uid];
    final safety = context.read<SafetyService?>();
    var lat = 0.0, lng = 0.0;
    final timing = await SosFastPath.run(
      cachedSources: [
        () => me == null ? null : (lat: me.lat, lng: me.lng, source: 'rider'),
        () {
          final f = safety?.lastFix;
          return f == null ? null : (lat: f.lat, lng: f.lng, source: 'safety_fix');
        },
      ],
      lastKnown: () async {
        final pos = await Geolocator.getLastKnownPosition();
        return pos == null ? null : (lat: pos.latitude, lng: pos.longitude, source: 'last_known');
      },
      current: () async {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 5)),
        );
        return (lat: pos.latitude, lng: pos.longitude, source: 'gps');
      },
      send: (la, lo) {
        lat = la;
        lng = lo;
        service.triggerSosAlert(
          userId: me?.userId ?? uid,
          userName: auth.currentUserName ?? me?.name ?? 'Rider',
          lat: la,
          lng: lo,
          type: 'CRASH_OR_EMERGENCY',
        );
      },
    );
    DiagLog.info(DiagCat.sos, 'fast_path', {'src': timing.source, 'waitMs': timing.waitedMs, 'pos': timing.hadPosition});
    if (mounted) _popup<void>('sos', () => EmergencySosSheet.show(context, lat: lat, lng: lng, overLockScreen: keepOverLock), protected: true);
  }

  Future<void> _addStopAt(BuildContext context, ConvoyService service, LatLng point) async {
    final lead = service.canEditRoute;
    final p = await MapPickerScreen.pick(
      context,
      title: lead ? 'Add a stop' : 'Suggest a stop',
      forStop: true,
      confirmLabel: lead ? 'Add stop' : 'Send suggestion',
      initial: PickedPlace(lat: point.latitude, lng: point.longitude),
    );
    if (p == null) return;
    final ok = lead ? service.addStop(p) : service.suggestStop(p);
    if (ok && !lead && context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Suggestion sent to the trip owner and the Lead.')));
    }
  }

  /// Long-press on the map. The lead gets "Meet here" (or add a stop there);
  /// anyone else suggests a stop, as before. Every rider also gets "Report a
  /// rider down here" (3.16), which sends the existing rider-down report.
  Future<void> _onLongPress(ConvoyService service, LatLng point) async {
    final convoy = service.allConvoys[widget.convoyId];
    if (convoy == null) return;
    final lead = service.canEditRoute;
    final uid = _auth?.currentUserId ?? service.myUserId ?? '';
    final me = convoy.riders[uid];
    final lat = point.latitude, lng = point.longitude;
    final distance = (me != null && RideFacts.hasPosition(me)) ? GeoMath.haversine(me.lat, me.lng, lat, lng) : null;
    final placement = lead
        ? RoutePlan.meetingPlacement(
            convoy,
            lat: lat,
            lng: lng,
            plan: _guide.plan,
            fromAlongM: _guide.started ? _guide.plan?.matched?.alongM : null,
          )
        : null;
    final old = placement?.replaces;
    final res = await showMeetHereSheet(
      context,
      placeName: () => _geoService().reverse(lat, lng),
      distanceFromMeM: distance,
      replacesName: old?.name,
      lead: lead,
      canReport: service.supports(ProtocolFeatures.safetyNet),
    );
    if (res == null || !mounted) return;
    if (res.action == MeetHereAction.addStop) {
      await _addStopAt(context, service, point);
      return;
    }
    if (res.action == MeetHereAction.reportDown) {
      await _reportDownAt(service, lat, lng, res.name);
      return;
    }
    final rtSvc = context.read<RideTogetherService?>();
    if (lead && rtSvc != null && context.featureOn('rideTogether') && context.featureOn('meetPoint')) {
      final snapCand = rtSvc.previewMeetSnap(lat, lng);
      final picked = await _popup<MeetPointSnapCandidate>(
        'meet_set',
        () => showMeetPointSetSheet(
          context,
          lat: lat,
          lng: lng,
          initialCandidate: snapCand,
          nearbyPlaces: _places?.all ?? const [],
        ),
      );
      if (picked == null || !mounted) return;
      final ok = rtSvc.sendMeetPoint(
        lat: picked.lat,
        lng: picked.lng,
        placeName: picked.placeName,
        category: picked.category,
        fallbackWait: picked.fallbackWait,
      );
      if (ok && mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Meet point set: ${picked.placeName}')),
        );
      }
      return;
    }
    if (placement == null) return;
    final ok = service.addMeetingPoint(
      PickedPlace(lat: lat, lng: lng, name: res.name.isEmpty ? StopKind.meeting.label : res.name, category: RoutePlan.meetingCategory),
      insertBefore: placement.insertBefore,
      replaceStopId: old?.stopId,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Meeting point set. Your group gets an alert.')));
    }
  }

  /// "Report a rider down here" (3.16): the report sheet, then the existing
  /// REPORT_DOWN message. Needs a gateway with the safety network.
  Future<void> _reportDownAt(ConvoyService service, double lat, double lng, String placeName) async {
    if (!service.supports(ProtocolFeatures.safetyNet)) {
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(L10n.t('report.unavailable'))));
      }
      return;
    }
    final sent = await _popup<bool>('report_down', () => showReportDownSheet(context, lat: lat, lng: lng, placeName: placeName));
    if (sent == null || !mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(sent ? L10n.t('report.sent') : 'Could not send the report. Try again.'),
    ));
  }

  /// "Leave ride" from the ride notification (3.16, item 3): the notification
  /// only asks; the rider confirms here, like the Leave button in the sheet.
  Future<void> _leaveFromNotification(ConvoyService service, String uid) =>
      leaveFromNotification(context, service, uid, embedded: widget.embedded);

  /// "Share my ETA": plain text through the phone's share sheet. No link and no coordinates.
  void _shareEta(ConvoyModel convoy, double? remainingM, Duration? eta) {
    final text = RideFacts.shareEtaText(
      destinationName: convoy.destinationName,
      remainingM: remainingM,
      arrival: eta == null ? null : _eta(eta),
    );
    LockedCockpit.run(context, CockpitAction.shareLiveLink, () => SharePlus.instance.share(ShareParams(text: text))).ignore();
  }

  void _focus(double lat, double lng) {
    if (lat == 0 && lng == 0) return;
    _setAutoFollow(false);
    _sheetKey.currentState?.collapse();
    try {
      _mapController.move(LatLng(lat, lng), 16.5);
    } catch (_) {}
  }

  bool _fuelRouting = false;

  /// One flow for "take me to fuel" (3.55): the pump is marked at once, the detour route is asked
  /// (awaited), and what the rider hears and reads says what really happened: routed, or marked
  /// without a route yet (no signal; retried from the next fixes). A second tap while a request is on
  /// its way does nothing. The group plan is never changed.
  Future<void> _autoRouteToFuel(ConvoyService service, RiderModel me,
      {required double lat, required double lng, required String name, double distM = 0, String? stationId}) async {
    if (_fuelRouting) return;
    // 3.55 admin feature switch: no automatic detour while fuel auto-route is off; the pump is shown.
    if (!context.featureOnNow('fuelAutoRoute')) {
      _focus(lat, lng);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Routing to fuel stations is turned off for now. $name is shown on the map.')));
      return;
    }
    _fuelRouting = true;
    final voice = context.read<VoiceService?>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final safety = context.read<SafetyService?>();
    // Every way here is the rider's own choice (Go there, a tap on a station): no offer while it runs.
    safety?.fuelRouteStarted(stationId ?? 'pin:${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}');
    final distText = distM > 0 ? ' ${(distM / 1000).toStringAsFixed(1)} km ahead' : '';
    bool ok = false;
    try {
      _focus(lat, lng);
      ok = await _guide.addPersonalFuelStop(lat: lat, lng: lng, name: name);
    } finally {
      _fuelRouting = false;
    }
    if (!mounted) return;
    final usable = safety?.estimatedUsableKm?.round();
    service.updateStatusReason(
      userId: me.userId,
      reason: 'FUELING',
      message: 'Refuelling at $name$distText${usable != null ? ' ($usable km left)' : ''}',
    );
    messenger?.clearSnackBars();
    if (ok) {
      voice?.speak('Fuel stop added. Routing you to $name$distText.', priority: VoicePriority.important);
      messenger?.showSnackBar(SnackBar(content: Text('Routing to $name$distText. Only your route changed.'), backgroundColor: AppTheme.brand));
    } else {
      voice?.speak('Fuel stop $name marked on your map. No route yet, trying again.', priority: VoicePriority.important);
      messenger?.showSnackBar(SnackBar(content: Text('$name is marked on your map. No route yet (no signal); trying again as you ride.')));
    }
  }

  /// My fuel stop was reached or passed (RouteGuide): the "refuelling" status ends.
  void _onFuelStopDone(StopPointModel stop, {required bool reached}) {
    if (!mounted) return;
    final service = _convoys;
    final uid = service?.myUserId;
    if (service != null && uid != null) service.updateStatusReason(userId: uid, reason: '', message: '');
    context.read<SafetyService?>()?.fuelRouteDone();
    final voice = context.read<VoiceService?>();
    voice?.speak(reached ? 'You have reached ${stop.name}.' : 'Fuel stop removed.', priority: VoicePriority.important);
  }

  /// Round 25: the stations the gateway knows (route essentials, cached for offline) for the fuel
  /// offer: on-route ones ahead with their real detour, nearby ones off the route only to name the
  /// nearest when nothing ahead is reachable (flagged behind; never offered as "ahead").
  List<FuelCandidate> _fuelExtraCandidates(double lat, double lng) {
    final e = _essentials;
    if (e == null) return const [];
    final progress = e.progressM;
    final fuelType = context.read<SafetyService?>()?.fuelEconomy.fuelType ?? BikeFuelType.petrol;
    final expectedCategory = fuelType == BikeFuelType.ev ? 'EV' : 'FUEL';
    final out = <FuelCandidate>[];
    final ids = <String>{};
    for (final s in e.onRouteStationsAhead(expectedCategory: expectedCategory)) {
      final along = s.routePositionM - progress;
      final reachM = (along.isFinite && along > 0 ? along : 0.0) + (s.detourDistanceM > 0 ? s.accessDistanceM : 0);
      if (!reachM.isFinite || !ids.add(s.placeId)) continue;
      out.add(FuelCandidate(id: s.placeId, name: s.name, lat: s.lat, lng: s.lng, reachKm: reachM / 1000,
          detourKm: s.detourDistanceM.isFinite ? s.detourDistanceM / 1000 : 0, brand: s.operatorName,
          openNow: s.openingHours?.replaceAll(' ', '') == '24/7' ? true : null));
    }
    // v3.64 (A13): without route stations ahead, nearby pumps in the direction of travel (±40°) count as ahead;
    // the rest stay "behind" (named only when nothing ahead is reachable).
    final noRouteAhead = out.isEmpty;
    final uid = _convoys?.myUserId;
    final me = uid == null ? null : _convoys?.allConvoys[widget.convoyId]?.riders[uid];
    final moving = me != null && me.speedKmh >= 8 && me.heading.isFinite;
    final nearby = e.nearbyFuelStations.where((s) => s.category == expectedCategory).toList();
    final inCone = noRouteAhead && moving
        ? pumpsByHeading(lat: lat, lng: lng, headingDeg: me.heading, maxKm: 120,
                pumps: [for (final s in nearby) PumpNear(id: s.placeId, name: s.name, lat: s.lat, lng: s.lng,
                    open24h: s.openingHours?.replaceAll(' ', '') == '24/7')])
            .map((p) => p.pump.id).toSet()
        : const <String>{};
    for (final s in nearby) {
      if (!ids.add(s.placeId)) continue;
      final d = GeoMath.haversine(lat, lng, s.lat, s.lng);
      if (!d.isFinite) continue;
      final ahead = inCone.contains(s.placeId);
      out.add(FuelCandidate(id: s.placeId, name: s.name, lat: s.lat, lng: s.lng, reachKm: d * 1.3 / 1000,
          detourKm: ahead ? 0.5 : d * 2 / 1000, brand: s.operatorName, behind: !ahead,
          openNow: s.openingHours?.replaceAll(' ', '') == '24/7' ? true : null));
    }
    return out;
  }

  /// Go there on the fuel offer: my own detour to the offered station (the group plan is unchanged).
  void _acceptFuelOffer(ConvoyService service, RiderModel me) {
    final s = context.read<SafetyService?>()?.acceptFuelOffer();
    if (s != null) _routeToFuelCandidate(service, me, s);
  }

  void _routeToFuelCandidate(ConvoyService service, RiderModel me, FuelCandidate s) {
    _autoRouteToFuel(service, me, lat: s.lat, lng: s.lng, name: s.displayName, distM: s.reachKm * 1000, stationId: s.id).ignore();
  }

  /// The lead's "Fuel stop for the whole group": the station becomes a group stop (everyone is
  /// routed through it by the group plan). Falls back to my own detour when the stop cannot be sent.
  void _acceptFuelOfferForGroup(ConvoyService service, RiderModel me) {
    final safety = context.read<SafetyService?>();
    final s = safety?.acceptFuelOffer();
    if (s == null) return;
    final ok = service.addStop(PickedPlace(name: s.displayName, lat: s.lat, lng: s.lng, category: 'FUEL'));
    if (!ok) {
      _routeToFuelCandidate(service, me, s);
      return;
    }
    service.updateStatusReason(userId: me.userId, reason: 'FUELING', message: 'Group fuel stop: ${s.displayName}');
    context.read<VoiceService?>()?.speak('Fuel stop added for the group: ${s.displayName}.', priority: VoicePriority.important);
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Group fuel stop added: ${s.displayName}'), backgroundColor: AppTheme.brand));
  }

  void _handleFuelPromptAction(ConvoyService service, RiderModel? me) {
    if (me == null) return;
    final safety = context.read<SafetyService?>();
    if (safety?.fuelOffer != null) {
      _acceptFuelOffer(service, me); // the rider explicitly tapped Go there on the offer
      return;
    }
    if (me.lat != 0 && me.lng != 0) {
      final ft = safety?.fuelEconomy.fuelType.name ?? 'petrol';
      _essentials?.fetchNearbyFuel(lat: me.lat, lng: me.lng, fuelType: ft, force: true);
    }
    // Never auto-route directly without asking the rider to pick/confirm first.
    _openNearbyFuelSheet(service, me);
  }


  /// v3.64 (A3): "Filled up?" -> "Some": the amount in ₹ or litres (with optional full-tank toggle);
  /// without a known level (and not full) the gauge is asked.
  Future<void> _refuelSome(SafetyService safety) async {
    final settings = context.read<SettingsService?>();
    final res = await RefuelAmountSheet.showFillAmount(context, tankL: settings?.fuelProfile.capacityL ?? 0);
    if (!mounted || res == null) return;
    if (!safety.answerRefuelPartial(res.litres, full: res.full)) {
      // v3.62 QA: the cockpit's inline gauge card (never a modal over the SOS button).
      setState(() => _fuelAsk = (title: 'How much fuel is in the tank now?', ev: safety.fuelAhead?.type == BikeFuelType.ev));
    }
  }

  Future<bool> _confirmAndApplyGroupFuelStop(BuildContext dialogContext, ConvoyService service, RiderModel me, RouteEssential st) async {
    final picked = PickedPlace(name: st.name.isEmpty ? 'Fuel stop' : st.name, lat: st.lat, lng: st.lng, category: st.category == 'EV' ? 'FUEL' : st.category);
    final lead = service.canEditRoute;
    final ok = lead ? service.addStop(picked) : service.suggestStop(picked);
    if (!ok) {
      if (lead) {
        // Fallback to personal fuel detour if group addStop cannot be sent (e.g., offline), never overwriting convoy destination.
        await _autoRouteToFuel(service, me, lat: st.lat, lng: st.lng, name: picked.name, stationId: st.placeId);
      }
      return false;
    }
    _focus(st.lat, st.lng);
    context.read<SafetyService?>()?.answerPrompt(SafetyConstants.promptFuel);
    service.updateStatusReason(
      userId: me.userId,
      reason: 'FUELING',
      message: lead ? 'Group fuel stop: ${picked.name}' : 'Suggested fuel stop: ${picked.name}',
    );
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(lead ? 'Group fuel stop added: ${picked.name}' : 'Suggested fuel stop: ${picked.name}'),
          backgroundColor: AppTheme.brand,
        ));
    }
    return true;
  }

  void _openNearbyFuelSheet(ConvoyService service, RiderModel me) {
    final safety = context.read<SafetyService?>();
    final usableKm = safety?.estimatedUsableKm;
    final fuelType = safety?.fuelEconomy.fuelType ?? BikeFuelType.petrol;
    final isEv = fuelType == BikeFuelType.ev;
    final expectedCategory = isEv ? 'EV' : 'FUEL';
    final essentials = _essentials;
    final matchedStops = safety?.fuelAhead?.stops ?? const [];
    final progressM = essentials?.progressM ?? 0;
    final merged = <RouteEssential>[];
    final seen = <String>{};
    for (final s in matchedStops) {
      if (safety?.isStationClosed(s.poi.id) == true) continue;
      final coordKey = '${s.poi.lat.toStringAsFixed(4)},${s.poi.lng.toStringAsFixed(4)}';
      if (!seen.add(s.poi.id) || !seen.add(coordKey)) continue;
      merged.add(RouteEssential(
        placeId: s.poi.id,
        visitId: s.poi.id,
        name: s.poi.displayName,
        category: expectedCategory,
        source: 'OpenStreetMap',
        lat: s.poi.lat,
        lng: s.poi.lng,
        routePositionM: progressM + s.distanceKm * 1000,
        entryM: s.alongM,
        exitM: s.alongM + s.offM,
        accessDistanceM: s.offM,
        detourDistanceM: s.offM * 2,
        detourDurationS: (s.offM * 2 / 8.33).round(),
        openingHours: s.poi.tags['opening_hours'],
        isCoco: (s.poi.tags['fuel:coco'] == 'yes' || s.poi.tags['coco'] == 'yes'),
        operatorName: s.poi.tags['operator'] ?? s.poi.tags['brand'],
        priority: s.confirmed ? 1 : 2,
      ));
    }
    for (final st in [
      ...?essentials?.onRouteStationsAhead(expectedCategory: expectedCategory),
      ...?essentials?.nearbyFuelStations.where((e) => e.category == expectedCategory),
    ]) {
      if (safety?.isStationClosed(st.placeId) == true) continue;
      final coordKey = '${st.lat.toStringAsFixed(4)},${st.lng.toStringAsFixed(4)}';
      if (!seen.add(st.placeId) || !seen.add(coordKey)) continue;
      merged.add(st);
    }

    if (merged.isEmpty && me.lat != 0 && me.lng != 0) {
      essentials?.fetchNearbyFuel(lat: me.lat, lng: me.lng, fuelType: fuelType.name, force: true);
    }

    _popup<void>('fuel_nearby', () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: AppScrim.color,
      constraints: BoxConstraints(maxWidth: 600, maxHeight: MediaQuery.sizeOf(context).height * 0.88),
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheetTop),
      builder: (ctx) {
        List<RouteEssential> currentList = List.from(merged);
        return StatefulBuilder(
          builder: (context, setSheetState) {
            bool isScanning = essentials?.loading ?? false;
            return SafeArea(
              // Only as tall as its content: the rest of the screen is the
              // scrim, so a tap there closes the sheet.
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.s24, Space.s16, Space.s24, Space.s24),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                            ),
                          ),
                          const SizedBox(height: Space.s16),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(Space.s8),
                                decoration: BoxDecoration(color: AppTheme.brand.withOpacity(0.15), shape: BoxShape.circle),
                                child: Icon(isEv ? Icons.ev_station_rounded : Icons.local_gas_station_rounded, color: AppTheme.brand, size: 28),
                              ),
                              const SizedBox(width: Space.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(isEv ? 'Charging points near you' : 'Fuel stations near you', style: AppText.title),
                                    Text(
                                      usableKm != null
                                          ? 'Usable range ~${usableKm.round()} km · Tap a station to confirm route'
                                          : 'Mapped stations around your position',
                                      style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: Space.s16),
                          const Divider(),
                          const SizedBox(height: Space.s8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(isEv ? 'NEARBY CHARGING POINTS' : 'NEARBY FUEL STATIONS', style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppTheme.muted)),
                              if (me.lat != 0 && me.lng != 0)
                                TextButton.icon(
                                  onPressed: isScanning ? null : () async {
                                    setSheetState(() { isScanning = true; });
                                    final res = await essentials?.fetchNearbyFuel(lat: me.lat, lng: me.lng, fuelType: fuelType.name, force: true);
                                    if (ctx.mounted && res != null) {
                                      setSheetState(() {
                                        currentList = res.where((s) => !(safety?.isStationClosed(s.placeId) ?? false)).toList();
                                        isScanning = false;
                                      });
                                    }
                                  },
                                  icon: isScanning ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh_rounded, size: 14),
                                  label: Text(isScanning ? 'Searching…' : 'Search again', style: const TextStyle(fontSize: 12)),
                                ),
                            ],
                          ),
                          const SizedBox(height: Space.s8),
                          if (currentList.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: Space.s24),
                              child: Column(
                                children: [
                                  Icon(Icons.location_searching_rounded, size: 40, color: AppTheme.muted),
                                  const SizedBox(height: Space.s12),
                                  Text(
                                    isScanning
                                        ? (isEv ? 'Finding charging points near you…' : 'Finding fuel stations near you…')
                                        : (isEv ? 'No charging points found within 25 km.' : 'No fuel stations found within 25 km.'),
                                    textAlign: TextAlign.center,
                                    style: AppText.body.copyWith(color: AppTheme.muted),
                                  ),
                                ],
                              ),
                            )
                          else
                            for (final st in currentList) ...[
                              Builder(builder: (_) {
                                final distM = GeoMath.haversine(me.lat, me.lng, st.lat, st.lng);
                                final distStr = formatDistanceRounded(distM);
                                return Container(
                                  margin: const EdgeInsets.only(bottom: Space.s8),
                                  padding: const EdgeInsets.all(Space.s12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.bg,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppTheme.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(isEv ? Icons.ev_station_rounded : Icons.local_gas_station_rounded, color: AppTheme.brand, size: 22),
                                      const SizedBox(width: Space.s8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(st.name.isEmpty ? (isEv ? 'Charging point' : 'Petrol pump') : st.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 14)),
                                            Text(
                                              st.isCoco ? 'COCO · $distStr away' : (st.operatorName != null ? '${st.operatorName} · $distStr away' : '$distStr away'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.bold),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: Icon(Icons.block_rounded, size: 18, color: AppTheme.warnText),
                                        tooltip: 'Mark station closed',
                                        onPressed: () {
                                          if (ctx.mounted) Navigator.pop(ctx);
                                          _handleStationClosed(st, service, me);
                                        },
                                      ),
                                      const SizedBox(width: Space.s4),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.brand,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                          minimumSize: const Size(0, 44),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                        onPressed: () async {
                                          final isSolo = service.activeConvoy?.isSolo ?? true;
                                          final lead = service.canEditRoute;
                                          final label = st.name.isEmpty ? (isEv ? 'Charging point' : 'Petrol pump') : st.name;
                                          final choice = await showDialog<String>(
                                            context: ctx,
                                            builder: (dCtx) => AlertDialog(
                                              title: Text('Route to $label?'),
                                              content: Text('$distStr away. Confirm before changing your route.'),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.of(dCtx).pop(),
                                                  child: const Text('Cancel'),
                                                ),
                                                if (!isSolo)
                                                  TextButton(
                                                    onPressed: () => Navigator.of(dCtx).pop('group'),
                                                    child: Text(lead ? 'Add stop for group' : 'Suggest to group'),
                                                  ),
                                                ElevatedButton(
                                                  onPressed: () => Navigator.of(dCtx).pop('personal'),
                                                  child: const Text('Route just me'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (choice == null || !ctx.mounted) return;
                                          Navigator.pop(ctx);
                                          if (choice == 'group') {
                                            await _confirmAndApplyGroupFuelStop(context, service, me, st);
                                          } else {
                                            await _autoRouteToFuel(service, me, lat: st.lat, lng: st.lng, name: label, distM: distM, stationId: st.placeId);
                                          }
                                        },
                                        icon: const Icon(Icons.navigation_rounded, size: 16),
                                        label: const Text('Route', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          const SizedBox(height: Space.s12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.text,
                                    side: BorderSide(color: AppTheme.border, width: 1.5),
                                    padding: const EdgeInsets.symmetric(vertical: Space.s12, horizontal: Space.s16),
                                    minimumSize: const Size(0, 48),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: () {
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    _popup<void>('fuel', () => showFuelSheet(context));
                                  },
                                  icon: const Icon(Icons.tune_rounded, size: 18),
                                  label: const Text('Configure Tank Range & Mileage'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ));
  }

  void _handleStationClosed(RouteEssential station, ConvoyService service, RiderModel? me) {
    if (me == null) return;
    final safety = context.read<SafetyService?>();
    safety?.markStationClosed(station.placeId);
    // The closed pump was my fuel stop: it goes (the next one is picked below).
    final mine = _guide.personalFuelStop;
    if (mine != null && GeoMath.haversine(mine.lat, mine.lng, station.lat, station.lng) < 60) _guide.clearPersonalFuelStop();

    // Round 25: never a reroute without the rider's Yes (this used to auto-route to the next pump).
    // The closed pump is skipped and, if fuel is needed, the next station is OFFERED on the next fix.
    final usableKm = safety?.estimatedUsableKm;
    final fuelType = safety?.fuelEconomy.fuelType ?? BikeFuelType.petrol;
    final expectedCategory = fuelType == BikeFuelType.ev ? 'EV' : 'FUEL';
    final word = fuelType.stationWord;
    final voice = context.read<VoiceService?>();
    final next = (_essentials?.onRouteStationsAhead(expectedCategory: expectedCategory) ?? const <RouteEssential>[])
        .where((e) => e.placeId != station.placeId && !(safety?.isStationClosed(e.placeId) ?? false))
        .firstOrNull;
    final nextKm = next == null ? null : next.aheadM(_essentials?.progressM ?? 0) / 1000 + (next.detourDistanceM > 0 ? next.accessDistanceM / 1000 : 0);
    // Unknown range (no bike profile, pillion): no guess (it used to assume 30 km).
    // Plenty of fuel and nothing mapped ahead yet is not an emergency either (no SOS dialog then).
    if (usableKm == null || (next != null && nextKm! <= usableKm) || (next == null && usableKm > fuelLowAtKm(0))) {
      final name = station.name.isEmpty ? 'This $word' : station.name;
      voice?.speak('$name marked closed.'); // the offer (if any) names the next one
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(next == null ? '$name marked closed.' : '$name marked closed · next: ${next.name.isEmpty ? word : next.name} (${nextKm!.toStringAsFixed(1)} km)'),
        backgroundColor: AppTheme.warnText,
        // No action button: when fuel is needed the next station is offered on the card (one
        // question, never two), and the rider can still tap any station in the fuel capsule.
      ));
      return;
    }

    voice?.speak('Warning: no $word within ${usableKm.round()} kilometers. Turn back or call for help.');
    _popup<void>('fuel_warning', () => showDialog<void>(
      context: context,
      barrierColor: AppScrim.color,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('No reachable $word ahead', style: TextStyle(color: AppTheme.sos, fontWeight: FontWeight.bold)),
        content: Text(
          'Every mapped $word ahead is beyond your usable range (${usableKm.round()} km).\n\nTurn back to the last $word you passed, or call for roadside help.',
          style: AppText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Dismiss', style: TextStyle(color: AppTheme.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.sos),
            onPressed: () {
              Navigator.pop(ctx);
              final auth = context.read<AuthService>();
              _openSosHold(service, auth);
            },
            child: const Text('Emergency Assist', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    ));
  }

  void _openRider(RiderModel r) {
    setState(() => _selectedRiderId = r.userId);
    _popup<void>('rider_card:${r.userId}', () => showRiderCard(
      context,
      convoyId: widget.convoyId,
      userId: r.userId,
      onShowOnMap: (rider) => _focus(rider.lat, rider.lng),
    ));
  }

  /// The ride has no seat left (the host's membership seats): an invite could not be used.
  bool _rideFull(ConvoyModel convoy) {
    if (!convoy.isFull) return false;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('This ride is full (${convoy.riderCountLabel} riders).')));
    return true;
  }

  void _shareInvite(ConvoyModel convoy) {
    if (_rideFull(convoy)) return;
    final link = '${AppConfig.apiBaseUrl}/join/${convoy.joinCode}';
    if (FeatureFlagsService.on('shareKit')) {
      final myUid = _convoys?.myUserId;
      final isHost = myUid != null && myUid == (convoy.tripOwnerUserId ?? convoy.createdByUserId);
      final payload = ShareItemPayload.rideInvite(
        rideName: convoy.name,
        code: convoy.joinCode,
        link: link,
        hostName: convoy.createdByUserName,
        riders: convoy.riders.length,
        groupId: convoy.groupId,
        canEmailInvite: isHost,
      );
      LockedCockpit.run(
        context,
        CockpitAction.shareInvite,
        () => showShareKitSheet(context, payload: payload),
      ).ignore();
      return;
    }
    LockedCockpit.run(
      context,
      CockpitAction.shareInvite,
      () => SharePlus.instance.share(ShareParams(
        // v3.63: the link on its own line, so WhatsApp / Telegram build the rich invite card from it.
        text: 'Join my CoRoute ride "${convoy.name}". Code ${convoy.joinCode}.\n$link',
        subject: 'CoRoute ride: ${convoy.name}',
      )),
    ).ignore();
  }

  void _copyCode(ConvoyModel convoy) {
    if (_rideFull(convoy)) return;
    LockedCockpit.run(context, CockpitAction.shareInvite, () {
      Clipboard.setData(ClipboardData(text: convoy.joinCode));
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Code ${convoy.joinCode} copied')));
      }
    }).ignore();
  }

  Future<void> _endRide(ConvoyService service) async {
    // v3.64 safety: never end the ride while a rider's SOS is open (the server refuses too; offline it was queued).
    final current = service.allConvoys[widget.convoyId] ?? service.activeConvoy;
    const closed = {EmergencyStatus.resolved, EmergencyStatus.falseAlarm, EmergencyStatus.cancelled, EmergencyStatus.expired};
    final blocked = RideEndGuard.blockMessage([
      for (final a in current?.activeAlerts ?? const <SosAlertModel>[]) (a.userName, !a.resolved && !closed.contains(a.effectiveStatus)),
    ]);
    if (blocked != null) {
      await confirmAction(context, title: 'SOS still open', message: blocked, confirmLabel: 'OK');
      return;
    }
    // v3.62 wave 7 (Ride_EndRide): the same question as a sheet, same words; the guard above still runs first.
    final ok = rideV362OnNow(context)
        ? await showRideConfirmV362(
            context,
            icon: Icons.flag_rounded,
            title: 'End ride?',
            message: 'Live location sharing for the whole group will stop and the ride is saved.',
            confirmLabel: 'End ride',
            confirmKey: const Key('ride_v362_end_confirm'),
          )
        : await confirmAction(
      context,
      title: 'End ride?',
      message: 'Live location sharing for the whole group will stop and the ride is saved.',
      confirmLabel: 'End ride',
      destructive: true,
    );
    if (!ok || !mounted) return;
    // Read before the end clears the active convoy: used for the post-trip review prompt.
    final endedConvoy = service.allConvoys[widget.convoyId] ?? service.activeConvoy;
    final endedUid = _auth?.currentUserId ?? service.myUserId ?? '';
    // When offline, preserve locally available trip and rider info, and queue ENDED in outbox
    if (!service.isOnline) {
      await service.endTripOffline();
      _intercomService?.stopCaptureOnTripEnd();
      await _syncWakelock();
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline: Trip saved locally. End of ride queued for server sync.')),
        );
        _scheduleTripReviewPrompt(endedConvoy, endedUid);
        if (!widget.embedded) Navigator.of(context).maybePop();
      }
      return;
    }
    // ConvoyService saves the trip when the server confirms the end (_onTripEnded); no second save here.
    service.updateTripState('ENDED');
    _intercomService?.stopCaptureOnTripEnd();
    await _syncWakelock();
    if (!mounted) return;
    _scheduleTripReviewPrompt(endedConvoy, endedUid);
    if (!widget.embedded) Navigator.of(context).maybePop();
  }

  Future<void> _leaveRide(ConvoyService service, String uid) async {
    // v3.62 wave 7 (Ride_EndRide, "Middle or sweeper sees"): the same question as a sheet, same words.
    final ok = rideV362OnNow(context)
        ? await showRideConfirmV362(
            context,
            icon: Icons.logout_rounded,
            title: 'Leave ride?',
            message: 'Your live location sharing with this group will stop. Your ride is saved.',
            confirmLabel: 'Leave ride',
            confirmKey: const Key('ride_v362_leave_confirm'),
          )
        : await confirmAction(
      context,
      title: 'Leave ride?',
      message: 'Your live location sharing with this group will stop. Your ride is saved.',
      confirmLabel: 'Leave ride',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final leftConvoy = service.allConvoys[widget.convoyId] ?? service.activeConvoy;
    service.leaveActiveConvoy(uid);
    _intercomService?.stopCaptureOnTripEnd();
    await _syncWakelock();
    if (!mounted) return;
    _scheduleTripReviewPrompt(leftConvoy, uid);
    if (!widget.embedded) Navigator.of(context).maybePop();
  }

  /// Asks once for a post-trip review after the rider ended or left the trip (it is saved by
  /// then). Called while the cockpit is still mounted, right before it closes; the sheet opens
  /// a moment later on the app's root navigator, so it never blocks or delays that navigation.
  /// Shares the once-per-trip flag with [TripReportScreen] (`review_prompted_<id>`, written for
  /// both the rider's trip record id and the convoy id it falls back to), so the rider is asked
  /// at most once whichever screen gets there first.
  void _scheduleTripReviewPrompt(ConvoyModel? convoy, String uid) {
    if (!mounted || convoy == null || convoy.groupId.isEmpty) return;
    final nav = Navigator.maybeOf(context, rootNavigator: true);
    if (nav == null) return;
    ApiClient? api;
    try {
      api = context.read<ApiClient>();
    } catch (_) {
      api = null;
    }
    if (api == null) return;
    final groupId = convoy.groupId;
    // Same id ConvoyService.buildTripHistory gives the rider's trip record.
    final recordId = uid.isEmpty ? '' : 'TRIP-${groupId.replaceAll('GRP-', '')}-$uid';
    // 3.55: places I stayed at and did not rate in the cockpit join the wrap-up (at most 2,
    // skippable; admin switches placeReviews and reviewPrompt).
    final places = context.read<PlaceReviewService?>();
    final placesOn = context.featureOnNow('placeReviews') && context.featureOnNow('reviewPrompt');
    places?.onRideEnded(rideId: groupId);
    unawaited(_promptWrapUp(nav, api, groupId: groupId, recordId: recordId, tripName: convoy.name, places: places, placesOn: placesOn));
  }

  /// 3.55 after-ride wrap-up (docs/features_355/ratings_reviews.md): one sheet with "How was the
  /// ride?" and up to 2 places, then, once it is closed, the "Rate CoRoute" ask on its own rules
  /// (usually nothing). A clean ride leaves the ask pending for the next app open; a ride with an
  /// SOS or crash alarm never leads to it.
  static Future<void> _promptWrapUp(NavigatorState nav, ApiClient api,
      {required String groupId, required String recordId, required String tripName, PlaceReviewService? places, bool placesOn = false}) async {
    final keys = <String>{'review_prompted_$groupId', if (recordId.isNotEmpty) 'review_prompted_$recordId'};
    // Let the cockpit close and the server record the end first.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!nav.mounted) return;
    var hadProblem = false;
    try {
      hadProblem = (await RideStatsStore.load(groupId))?.hadEmergency ?? false;
    } catch (_) {}
    hadProblem = hadProblem || EngagementService.sessionHealth().safetyProblem;
    await EngagementService.instance?.onRideEnded(hadProblem: hadProblem);
    var canReviewTrip = false;
    var reviewed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!keys.any((k) => prefs.getBool(k) == true)) {
        // The convoy id is accepted by the gateway at once (the trip record syncs a minute later).
        final res = await api.getTripReview(groupId);
        canReviewTrip = res['canReview'] == true;
        reviewed = TripReview.tryParse(res['feedback']) != null;
        if (canReviewTrip && !reviewed) {
          for (final k in keys) {
            await prefs.setBool(k, true);
          }
        }
      }
    } catch (_) {
      // Offline or no answer: the trip report offers the trip review later (up to 7 days).
    }
    if (!nav.mounted) return;
    await RideWrapUpSheet.show(nav.context,
        api: api,
        tripId: groupId,
        tripName: tripName,
        canReviewTrip: canReviewTrip,
        tripReviewed: reviewed,
        places: places,
        placesEnabled: placesOn,
        rideId: groupId);
    if (nav.mounted) await AppReviewPrompt.maybeAskAfterRide(nav.context);
  }

  /// Feeds my newest position to the navigation camera, which follows it
  /// smoothly (course-up or north-up, speed zoom) while auto-follow is on and
  /// animates my marker between fixes. Bad fixes are dropped there.
  void _follow(RiderModel me) {
    if (me.lat == 0 && me.lng == 0) return;
    final service = _convoys;
    _navCam.onRiderFix(
      lat: me.lat,
      lng: me.lng,
      speedKmh: me.speedKmh,
      heading: me.heading,
      timestampMs: me.lastSeenEpochMs,
      accuracyM: me.trackingConfidence == TrackingConfidence.gpsFix ? service?.myFixAccuracyM : null,
      estimated: me.trackingConfidence != TrackingConfidence.gpsFix,
    );
    var saving = false;
    try {
      // v3.64 B12: a hot phone also gets the relaxed camera frame rate (15 fps), never fewer safety features.
      saving = (service?.batterySaverActive ?? false) || (service?.heatSaverActive ?? false);
    } catch (_) {
      // Partial test doubles of the service: no battery information.
    }
    _navCam.setPowerSaving(saving);
  }

  /// Auto-follow on or off, for the camera and the recenter chip.
  void _setAutoFollow(bool value) {
    if (value) {
      _navCam.resumeFollow();
    } else {
      _navCam.pauseFollow();
    }
    if (mounted && _autoFollow != value) setState(() => _autoFollow = value);
  }

  /// The camera paused or resumed by itself (a gesture, or riding again after a pan).
  void _onNavCamChanged() {
    if (!mounted || _autoFollow == _navCam.following) return;
    setState(() => _autoFollow = _navCam.following);
  }

  /// Tells the camera which part of the map is covered (top bar, sheet or side panel).
  void _syncNavInsets() {
    _navCam.setObscuredInsets(_navSide
        ? EdgeInsets.only(left: _navPanelW, top: _navTopReserve)
        : EdgeInsets.only(top: _navTopReserve, bottom: _sheetRestTop));
  }

  /// The map is actually on screen (app in front, this tab shown, nothing pushed over it).
  bool _mapOnScreen() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return false;
    return mounted && widget.isVisible && !_isRouteObscured;
  }

  /// Several far riders merged into a bubble: zoom in on them (stops following).
  void _zoomToCluster(LatLng center) {
    _setAutoFollow(false);
    try {
      _mapController.move(center, (_mapController.camera.zoom + 2.0).clamp(3.0, 19.0).toDouble());
    } catch (_) {}
  }

  /// Approximate location (Android "Approximate" / iOS precise off) puts me and
  /// the group kilometres off on the map: ask once per session to turn precise on.
  /// Never while riding (no dialog at speed); it is asked again on the next resume.
  Future<void> _checkPreciseLocation() async {
    if (_precisePromptShown || !mounted) return;
    if (!await LocationPrecision.isApproximate() || !mounted || _precisePromptShown) return;
    final s = _convoys;
    final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
    final speed = s?.allConvoys[widget.convoyId]?.riders[uid]?.speedKmh ?? 0.0;
    if (speed >= 10.0 || !_mapOnScreen()) return;
    _precisePromptShown = true;
    final enable = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn on precise location'),
        content: const Text(
            'With approximate location you can show up kilometres away. Precise location keeps the map, your group and SOS accurate.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Use precise location')),
        ],
      ),
    );
    if (enable != true || !mounted) return;
    final after = await LocationPrecision.requestPrecise();
    if (after == LocationAccuracyStatus.reduced && mounted) {
      _showHudToast('Precise location is still off: turn on "Use precise location" in Settings', Icons.gps_not_fixed_rounded);
      await LocationPrecision.openSettings();
    }
  }

  /// Where to open the map: my position, else another rider's, else the trip start.
  LatLng _initialCenter(RiderModel me, ConvoyModel convoy) {
    if (me.lat != 0 || me.lng != 0) return LatLng(me.lat, me.lng);
    for (final r in convoy.riders.values) {
      if (r.lat != 0 || r.lng != 0) return LatLng(r.lat, r.lng);
    }
    if (convoy.startLat != null && convoy.startLng != null) return LatLng(convoy.startLat!, convoy.startLng!);
    return const LatLng(AppConstants.defaultMapLat, AppConstants.defaultMapLng); // centre of India
  }

  void _armWaitTimer(int expiresAtMs, int nowMs) {
    if (_waitTimerAt == expiresAtMs && _waitTimer != null) return;
    _waitTimer?.cancel();
    _waitTimerAt = expiresAtMs;
    _waitTimer = Timer(Duration(milliseconds: (expiresAtMs - nowMs).clamp(0, 120000).toInt() + 500), () {
      _waitTimer = null;
      if (mounted) setState(() {});
    });
  }

  void _armStaleTimer() {
    _staleTimer ??= Timer(const Duration(minutes: 1), () {
      _staleTimer = null;
      if (mounted) setState(() {});
    });
  }

  /// "I'm OK" for an automatic check about me: closes it for the group.
  void _imOk(ConvoyService service) {
    final ok = service.sendCheckIn(CheckInResult.ok);
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Your group knows you are OK.' : 'Could not tell the group right now. Riding on also closes this alert.'),
    ));
  }

  bool _calmFlag(String id) => _convoys?.featureOn?.call(id) ?? (mounted ? context.featureOnNow(id) : FeatureFlagsService.on(id));

  SosAlertModel? _activeCalmAskAlert(ConvoyService? s, ConvoyModel? convoy, String uid) {
    if (!_calmFlag('calmAlerts') || !_calmFlag('peerCheck')) return null;
    if (s == null || convoy == null || uid.isEmpty) return null;
    for (final a in convoy.activeAlerts) {
      if (!a.resolved && a.userId != uid && a.isChecking && (a.check?.asked.contains(uid) ?? false)) {
        return a;
      }
    }
    return null;
  }

  SosAlertModel? _activeCalmVetoAlert(ConvoyModel? convoy, String uid, int nowMs) {
    if (!_calmFlag('calmAlerts')) return null;
    if (convoy == null || uid.isEmpty) return null;
    for (final a in convoy.activeAlerts) {
      if (a.resolved || a.userId != uid) continue;
      final vetoUntil = a.pendingClose?.vetoUntil ?? a.check?.vetoUntil ?? 0;
      if (vetoUntil > nowMs) return a;
    }
    return null;
  }

  CalmRemoteBinding _buildCalmRemoteBinding() {
    return CalmRemoteBinding(
      isAskOpen: () {
        final s = _convoys;
        final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
        return _activeCalmAskAlert(s, s?.allConvoys[widget.convoyId], uid) != null;
      },
      onAskOk: () {
        final s = _convoys;
        final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
        final a = _activeCalmAskAlert(s, s?.allConvoys[widget.convoyId], uid);
        if (a != null) s?.voteCheck(a.alertId, CalmCheckVoteKind.ok);
      },
      onAskHelp: () {
        final s = _convoys;
        final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
        final a = _activeCalmAskAlert(s, s?.allConvoys[widget.convoyId], uid);
        if (a != null) s?.voteCheck(a.alertId, CalmCheckVoteKind.help);
      },
      isVetoOpen: () {
        final s = _convoys;
        final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
        return _activeCalmVetoAlert(s?.allConvoys[widget.convoyId], uid, DateTime.now().millisecondsSinceEpoch) != null;
      },
      onVetoKeep: () {
        final s = _convoys;
        final uid = _auth?.currentUserId ?? s?.myUserId ?? '';
        final a = _activeCalmVetoAlert(s?.allConvoys[widget.convoyId], uid, DateTime.now().millisecondsSinceEpoch);
        if (a != null) s?.vetoKeep(a.alertId);
      },
      isCountdownOpen: () {
        if (!mounted) return false;
        final safety = context.read<SafetyService?>();
        return safety?.alarm != null && !safety!.alarm!.sent;
      },
      onCountdownOk: () {
        if (!mounted) return;
        context.read<SafetyService?>()?.alarmImOk();
      },
    );
  }

  void _syncCalmEffects(ConvoyService service, ConvoyModel convoy, String uid) {
    // Red alarm plays once, then goes quiet while another rider is marked "With them".
    final anyWithThem = convoy.activeAlerts.any((a) => !a.resolved && a.responders.any((r) => r.kind == SosResponseKind.withThem));
    if (anyWithThem) {
      context.read<SafetyService?>()?.silenceSiren();
    }
    if (!_calmFlag('calmAlerts')) {
      _calmUiTimer?.cancel();
      _calmUiTimer = null;
      _shownGuardedFor = null;
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final voice = mounted ? context.read<VoiceService?>() : null;
    final askAlert = _calmFlag('peerCheck') ? _activeCalmAskAlert(service, convoy, uid) : null;
    if (askAlert != null) {
      final k = 'calm_ask:${askAlert.alertId}';
      if (_calmVoiced.add(k)) {
        final name = askAlert.userName.isNotEmpty ? askAlert.userName : (convoy.riders[askAlert.userId]?.name ?? 'Rider');
        voice?.speak(CalmAlertCopy.voiceAsk(name), priority: VoicePriority.important, key: k).ignore();
      }
    }
    final vetoAlert = _activeCalmVetoAlert(convoy, uid, nowMs);
    if (vetoAlert != null) {
      final vetoUntil = vetoAlert.pendingClose?.vetoUntil ?? vetoAlert.check?.vetoUntil ?? 0;
      final k = 'calm_veto:${vetoAlert.alertId}:$vetoUntil';
      if (_calmVoiced.add(k)) {
        voice?.speak(CalmAlertCopy.voiceVeto, priority: VoicePriority.important, key: k).ignore();
      }
    }
    for (final c in service.calmClears) {
      final k = 'calm_clear:${c.alertId}';
      if (_calmVoiced.add(k)) {
        voice?.speak(CalmAlertCopy.voiceClear(c.riderName), priority: VoicePriority.important, key: k).ignore();
      }
    }
    final guarded = _calmFlag('guardedClose') ? service.guardedClosePrompt : null;
    if (guarded != null && _shownGuardedFor != guarded.alertId) {
      _shownGuardedFor = guarded.alertId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // v3.62 audit: the incident sheet's "Mark as handled" may already have opened it for this prompt; never a
        // second one on top (it closes the prompt itself, and the `guarded == null` branch below resets this).
        if (GuardedCloseSheet.isShowing) return;
        GuardedCloseSheet.show(
          context,
          alertId: guarded.alertId,
          riderName: guarded.riderName,
          withThemName: guarded.withThemName,
        ).whenComplete(() {
          if (mounted) _convoys?.dismissGuardedClose();
          _shownGuardedFor = null;
        });
      });
    } else if (guarded == null) {
      _shownGuardedFor = null;
    }
    final needTicker = vetoAlert != null || service.lateSosPrompt != null || (askAlert != null && (askAlert.check?.deadlineAt ?? 0) > nowMs);
    if (needTicker) {
      _calmUiTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _calmUiTimer?.cancel();
      _calmUiTimer = null;
    }
  }

  List<Widget> _buildCalmTopBanners(ConvoyModel convoy, String uid, ConvoyService service) {
    final calmOn = context.featureOn('calmAlerts');
    if (!calmOn) return const [];
    final peerOn = context.featureOn('peerCheck');
    final out = <Widget>[];
    if (peerOn) {
      for (final a in convoy.activeAlerts) {
        if (a.resolved || !a.isChecking || a.userId == uid) continue;
        final asked = a.check?.asked ?? const <String>[];
        if (asked.isEmpty || asked.contains(uid)) continue;
        final name = a.userName.isNotEmpty ? a.userName : (convoy.riders[a.userId]?.name ?? 'Rider');
        out.add(Padding(
          padding: const EdgeInsets.only(top: Space.s8),
          child: PackCalmBanner(
            key: Key('calm_pack_banner_${a.alertId}'),
            riderName: name,
            checkerName: a.check?.checkerName,
          ),
        ));
      }
    }
    for (final c in service.calmClears) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: Space.s8),
        child: PackGreenBanner(
          key: Key('calm_pack_green_${c.alertId}'),
          riderName: c.riderName,
          checkerName: c.checkerName,
          onDismiss: () => service.dismissCalmClear(c.alertId),
        ),
      ));
    }
    return out;
  }

  List<Widget> _buildCalmBottomOverlay({
    required ConvoyModel convoy,
    required RiderModel me,
    required String uid,
    required ConvoyService service,
    required SafetyService? safety,
    required int nowMs,
    required bool side,
    required double panelW,
    required double leftInset,
    required double rightInset,
    required double bottomInset,
    required double topInset,
    required double height,
  }) {
    final calmOn = context.featureOn('calmAlerts');
    if (!calmOn) return const [];
    final peerOn = context.featureOn('peerCheck');
    final lateOn = context.featureOn('lateSosPrompt');
    final guardOn = context.featureOn('guardedClose');
    Widget? card;
    final latePrompt = lateOn ? service.lateSosPrompt : null;
    final vetoAlert = _activeCalmVetoAlert(convoy, uid, nowMs);
    final askOk = guardOn ? service.askOkNotice : null;
    final askAlert = peerOn ? _activeCalmAskAlert(service, convoy, uid) : null;

    if (latePrompt != null) {
      final elapsedS = ((nowMs - latePrompt.askedAtMs) / 1000).floor().clamp(0, 10);
      card = LateSosCard(
        key: const Key('calm_late_sos_card'),
        queuedSec: latePrompt.queuedSec,
        autoSendSecondsLeft: (10 - elapsedS).clamp(0, 10),
        onSendNow: () => service.sendLateSosNow(confirmed: true),
        onSafeDrop: service.dropLateSosSafe,
      );
    } else if (vetoAlert != null) {
      final until = vetoAlert.pendingClose?.vetoUntil ?? vetoAlert.check?.vetoUntil ?? 0;
      final left = ((until - nowMs) / 1000).ceil().clamp(0, 60);
      final checker = (vetoAlert.pendingClose?.byName ?? '').isNotEmpty
          ? vetoAlert.pendingClose!.byName
          : ((vetoAlert.check?.checkerName ?? '').isNotEmpty ? vetoAlert.check!.checkerName : 'A rider');
      card = VetoCard(
        key: Key('calm_veto_card_${vetoAlert.alertId}'),
        checkerName: checker,
        secondsLeft: left,
        onKeepOpen: () => service.vetoKeep(vetoAlert.alertId),
        onConfirmSafe: () => service.cancelMySos(reason: ResolveReason.falseAlarm),
      );
    } else if (askOk != null) {
      card = AskOkCard(
        key: Key('calm_ask_ok_card_${askOk.alertId}'),
        byName: askOk.byName,
        onConfirmSafe: () => service.cancelMySos(reason: ResolveReason.falseAlarm),
        onKeepOpen: service.dismissAskOkNotice,
      );
    } else if (askAlert != null) {
      final name = askAlert.userName.isNotEmpty ? askAlert.userName : (convoy.riders[askAlert.userId]?.name ?? 'Rider');
      String? distText;
      if (RideFacts.hasPosition(me) && (askAlert.lat != 0 || askAlert.lng != 0)) {
        final dM = GeoMath.haversine(me.lat, me.lng, askAlert.lat, askAlert.lng);
        if (dM.isFinite) distText = dM < 1000 ? '${dM.round()} m' : '${(dM / 1000).toStringAsFixed(1)} km';
      }
      final deadline = askAlert.check?.deadlineAt ?? 0;
      final left = deadline > nowMs ? ((deadline - nowMs) / 1000).ceil() : null;
      card = NearbyAskCard(
        key: Key('calm_nearby_ask_${askAlert.alertId}'),
        riderName: name,
        distanceText: distText,
        rollUpRequired: askAlert.check?.rollUpRequired ?? false,
        secondsLeft: left,
        onVoteOk: () => service.voteCheck(askAlert.alertId, CalmCheckVoteKind.ok),
        onVoteHelp: () => service.voteCheck(askAlert.alertId, CalmCheckVoteKind.help),
        onVoteCantSee: () => service.voteCheck(askAlert.alertId, CalmCheckVoteKind.notInSight),
      );
    } else {
      // NearestGo or escalated PackRed compact card if none of the higher-priority interactive cards are showing.
      for (final a in convoy.activeAlerts) {
        if (a.resolved || a.userId == uid || a.isChecking) continue;
        final isNotInSightEscalation = a.check?.votes.any((v) => v.vote == 'NOT_IN_SIGHT') ?? false;
        if (!isNotInSightEscalation && a.source != EmergencySource.crashAuto) continue;
        final name = a.userName.isNotEmpty ? a.userName : (convoy.riders[a.userId]?.name ?? 'Rider');
        String distText = '';
        if (RideFacts.hasPosition(me) && (a.lat != 0 || a.lng != 0)) {
          final dM = GeoMath.haversine(me.lat, me.lng, a.lat, a.lng);
          if (dM.isFinite) distText = dM < 1000 ? '${dM.round()} m away' : '${(dM / 1000).toStringAsFixed(1)} km away';
        }
        final isNearestGo = isNotInSightEscalation && (a.ownNearest?.userId == uid || a.check?.checkerId == uid || a.responders.isEmpty);
        card = PackRedCard(
          key: Key('calm_pack_red_${a.alertId}'),
          riderName: name,
          distanceText: distText,
          isNearestGo: isNearestGo,
          onNavigate: () => navigateToEmergency(context, NavTarget(kind: NavTargetKind.groupEmergency, ref: a.alertId, label: name), a.lat, a.lng),
          onOpenSheet: () => _popup<void>('incident', () => showIncidentSheet(context, convoyId: widget.convoyId, subjectUserId: a.userId, alertId: a.alertId)),
        );
        break;
      }
    }
    if (card == null) return const [];
    final bottom = side ? bottomInset + Space.s16 : _clampSafe(_sheetTop.value + Space.s12, bottomInset + Space.s12, height - topInset - 260);
    return [
      Positioned(
        left: side ? panelW + Space.s12 : leftInset + Space.s12,
        right: rightInset + Space.s12,
        bottom: bottom,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: card,
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildBottomCardOverlay({
    required ConvoyModel convoy,
    required RiderModel me,
    required String uid,
    required ConvoyService service,
    required SafetyService? safety,
    required VoiceCommandService? voiceCommands,
    required int nowMs,
    required bool side,
    required double panelW,
    required double leftInset,
    required double rightInset,
    required double bottomInset,
    required double topInset,
    required double height,
  }) {
    final calm = _buildCalmBottomOverlay(
      convoy: convoy,
      me: me,
      uid: uid,
      service: service,
      safety: safety,
      nowMs: nowMs,
      side: side,
      panelW: panelW,
      leftInset: leftInset,
      rightInset: rightInset,
      bottomInset: bottomInset,
      topInset: topInset,
      height: height,
    );
    if (calm.isNotEmpty) return calm;
    Widget? card;
    if (voiceCommands != null) {
      final showSos = voiceCommands.phase == VoiceCommandPhase.sosCountdown;
      if (showSos || context.featureOn('voiceCommands')) {
        final voiceActive = !(voiceCommands.phase == VoiceCommandPhase.idle &&
            voiceCommands.heardReport == null &&
            !voiceCommands.handedOffToMaps);
        if (voiceActive) {
          card = VoiceOverlayCard(voice: voiceCommands, calmCardShowing: false);
        }
      }
    }
    if (card == null &&
        safety?.emergencyOpen != true &&
        safety?.fuelOffer == null &&
        safety?.refuelQuestion == null) {
      final rtSvc = context.watch<RideTogetherService?>();
      final rtCard = (rtSvc != null && rtSvc.isEnabled) ? rtSvc.activeCard : null;
      if (rtCard != null) {
        card = RideTogetherBottomCard(
          card: rtCard,
          isLead: rtSvc!.isLead,
          myLat: RideFacts.hasPosition(me) ? me.lat : null,
          myLng: RideFacts.hasPosition(me) ? me.lng : null,
          onOwnRoute: () {
            rtSvc.chooseMyOwnRoute();
            _showHudToast('On your own route', Icons.alt_route_rounded, AppTheme.accentText);
          },
          onRejoinLead: (s) {
            rtSvc.rejoinLeadRoute();
            _focus(s.rejoinLat, s.rejoinLng);
          },
          onOpenMeetBoard: () {
            final mp = rtSvc.activeMeetPoint;
            if (mp == null) return;
            _popup<void>(
              'meet_board',
              () => showMeetArrivalBoardSheet(
                context,
                meetPoint: mp,
                rows: rtSvc.arrivalRows,
                isLead: rtSvc.isLead,
                onConfirmRideOn: rtSvc.clearMeetPoint,
              ),
            );
          },
          onRideOn: () {
            final mp = rtSvc.activeMeetPoint;
            if (mp != null && MeetPointSnapper.hasEnRouteRiders(rtSvc.arrivalRows)) {
              _popup<void>(
                'meet_board',
                () => showMeetArrivalBoardSheet(
                  context,
                  meetPoint: mp,
                  rows: rtSvc.arrivalRows,
                  isLead: rtSvc.isLead,
                  onConfirmRideOn: rtSvc.clearMeetPoint,
                ),
              );
            } else {
              rtSvc.clearMeetPoint();
            }
          },
          onSetSplitMeet: rtSvc.acceptSplitMeetPoint,
          onRouteGroupFuel: rtSvc.routeGroupToFuelStop,
          onOpenMeetPicker: () async {
            if (!RideFacts.hasPosition(me)) return;
            final snapCand = rtSvc.previewMeetSnap(me.lat, me.lng);
            final picked = await _popup<MeetPointSnapCandidate>(
              'meet_set',
              () => showMeetPointSetSheet(
                context,
                lat: me.lat,
                lng: me.lng,
                initialCandidate: snapCand,
                nearbyPlaces: _places?.all ?? const [],
              ),
            );
            if (picked == null || !mounted) return;
            rtSvc.sendMeetPoint(
              lat: picked.lat,
              lng: picked.lng,
              placeName: picked.placeName,
              category: picked.category,
              fallbackWait: picked.fallbackWait,
            );
          },
          onDismiss: rtSvc.dismissCurrentCard,
        );
      }
    }
    if (card == null) return const [];
    final bottom = side
        ? bottomInset + Space.s16
        : _clampSafe(_sheetTop.value + Space.s12, bottomInset + Space.s12, height - topInset - 260);
    return [
      Positioned(
        left: side ? panelW + Space.s12 : leftInset + Space.s12,
        right: rightInset + Space.s12,
        bottom: bottom,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: card,
          ),
        ),
      ),
    ];
  }

  ({String name, double lat, double lng, double distanceKm})? _nearestPlaceOf(PoiCategory cat) {
    final convoy = _convoys?.activeConvoy;
    final uid = _convoys?.myUserId;
    final me = (convoy == null || uid == null) ? null : convoy.riders[uid];
    final places = _places?.all ?? const [];
    if (me == null || !RideFacts.hasPosition(me) || places.isEmpty) return null;
    PlacePoi? best;
    var bestM = double.infinity;
    for (final p in places) {
      if (p.category != cat) continue;
      final d = GeoMath.haversine(me.lat, me.lng, p.lat, p.lng);
      if (d < bestM) {
        bestM = d;
        best = p;
      }
    }
    if (best == null || !bestM.isFinite) return null;
    final label = best.name.isEmpty ? cat.singular : best.name;
    return (name: label, lat: best.lat, lng: best.lng, distanceKm: bestM / 1000.0);
  }

  void _openIncident(IncidentView i) {
    if (i.hasPosition) _focus(i.lat, i.lng);
    _popup<void>('incident', () => showIncidentSheet(context, convoyId: widget.convoyId, subjectUserId: i.subjectUserId, alertId: i.alertId));
  }

  void _openAssist(AssistRequest a) {
    _focus(a.lat, a.lng);
    _popup<void>('assist', () => showAssistSheet(context, incidentId: a.incidentId));
  }

  /// Rebuilds once when the earliest short notice ([NetworkConstants.assistTakenShowFor],
  /// [NetworkConstants.waveShowFor]) should go. One-shot; nothing while idle.
  void _armHideTimer(int atMs, int nowMs) {
    if (_hideTimer != null && _hideTimerAt <= atMs && _hideTimerAt > nowMs) return;
    _hideTimer?.cancel();
    _hideTimerAt = atMs;
    _hideTimer = Timer(Duration(milliseconds: (atMs - nowMs).clamp(0, 600000).toInt() + 300), () {
      _hideTimer = null;
      _hideTimerAt = 0;
      if (mounted) setState(() {});
    });
  }

  // ------------------------------------------- 3.55 heritage places, off the group's route

  /// From the convoy listener: updates the advisories and says their lines once.
  void _updateAdvisories(ConvoyService s, ConvoyModel convoy, RiderModel me) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final sosOpen = s.pendingSos != null || convoy.activeAlerts.any((a) => !a.resolved);
    // 3.55 admin feature switches (unknown or no service: on).
    _advice.heritageEnabled = context.featureOnNow('heritagePlaces') && !SosBatteryReserve.isActive; // 3.55 SOS battery reserve
    _advice.offGroupEnabled = context.featureOnNow('offRouteGroupPrompt');
    final couldTap = _advice.tapGate.canTap;
    final lines = _advice.update(convoy: convoy, me: me, guide: _guide, places: _places, sosOpen: sosOpen, nowMs: nowMs);
    if (_advice.tapGate.canTap != couldTap) setState(() {});
    _armTapGateTimer(nowMs);
    if (lines.isEmpty) return;
    final voice = context.read<VoiceService?>();
    for (final l in lines) {
      // Heritage at the lowest voice priority; leaving the group's route as navigation.
      voice?.speak(l.text, priority: l.heritage ? VoicePriority.important : VoicePriority.warning, key: l.key).ignore();
    }
  }

  /// 3.55 taps while moving: once the speed has stayed low, the gate flips to stopped after
  /// [RideTapGate.stoppedHold] even when no new fix comes; one one-shot timer, nothing while idle.
  void _armTapGateTimer(int nowMs) {
    final at = _advice.tapGate.settleAtMs;
    if (at == null) {
      _tapGateTimer?.cancel();
      _tapGateTimer = null;
      return;
    }
    if (_tapGateTimer?.isActive ?? false) return;
    _tapGateTimer = Timer(Duration(milliseconds: (at - nowMs).clamp(0, 60000).toInt() + 100), () {
      _tapGateTimer = null;
      if (!mounted) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (_advice.tapGate.tick(now)) setState(() {});
      _armTapGateTimer(now);
    });
  }

  /// "Route to group": my own route to the group's planned route near the closest rider.
  Future<void> _routeToGroup(ConvoyModel convoy, RiderModel me) async {
    final target = _advice.rejoinTarget(convoy, me, DateTime.now().millisecondsSinceEpoch);
    setState(_advice.resolveOffGroup);
    if (target == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await _guide.routeToGroup(lat: target.lat, lng: target.lng, name: target.name);
    if (!mounted) return;
    messenger?.clearSnackBars();
    if (ok) {
      // v3.60: re-routing is not spoken (owner decision); the snackbar says it.
      messenger?.showSnackBar(SnackBar(content: Text('Routing you to the group near ${target.peer.name}. Only your route changed.')));
    } else {
      messenger?.showSnackBar(const SnackBar(content: Text('No route to the group yet (no signal). Trying again as you ride.')));
    }
  }

  /// "Add stop" on a historic place: the lead adds it, anyone else suggests it.
  void _heritageStop(ConvoyService service, HeritageAhead h) {
    final place = PickedPlace(lat: h.poi.lat, lng: h.poi.lng, name: h.poi.displayName, category: 'SCENIC', plannedDwellMin: 30);
    final lead = service.canEditRoute;
    final ok = lead ? service.addStop(place) : service.suggestStop(place);
    setState(_advice.dismissHeritage);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(ok
          ? (lead ? '${h.poi.displayName} added as a stop.' : '${h.poi.displayName} suggested to the trip owner.')
          : 'Could not add the stop now. Try again with signal.'),
    ));
  }

  // ------------------------------------------------------------- alert slot

  /// 3.55 ride chat: moving per the cockpit's tap gate (8 km/h, 5 s stop hold).
  bool _chatMoving() => _advice.tapGate.moving;

  void _openChat(ConvoyModel convoy, RiderModel me) =>
      _popup<void>('messages', () => showMessagesSheet(context, convoyId: convoy.groupId, me: me));

  List<_Slot> _slots({
    required ConvoyModel convoy,
    required ConvoyService service,
    required RiderModel me,
    required String uid,
    required List<InAppAlert> timelineAlerts,
    required List<IncidentView> incidents,
    required List<SafetyPrompt> prompts,
    required int nowMs,
    EmergencyGuidance? guidance,
  }) {
    final calmOn = context.featureOn('calmAlerts');
    final out = <_Slot>[];
    // v3.62 safety audit (3): my SOS, another rider's SOS / crash and assistance requests; they always sort above
    // everything else (the overspeed "SLOW DOWN" card used to outrank another rider's crash and hide it).
    final emergencyKeys = <String>{};
    final incidentSubjects = <String>{};
    final incidentKeys = {for (final i in incidents) i.key};
    final mySos = convoy.activeAlerts.where((a) => !a.resolved && a.userId == uid).toList();
    final myCheckingOnly = calmOn && mySos.isNotEmpty && mySos.every((a) => a.isChecking);
    final waiting = service.pendingSos != null;
    final waitingChecking = calmOn && waiting && service.pendingSos?.countdownEndsAt != null && !(service.pendingSos?.immediateRed ?? false);
    if ((mySos.isNotEmpty && !myCheckingOnly) || (waiting && !waitingChecking)) {
      final delivered = mySos.isNotEmpty && !waiting;
      emergencyKeys.add('MY_SOS');
      out.add(_Slot(
        subject: uid,
        key: 'MY_SOS',
        tier: AlertTier.critical,
        title: delivered ? 'Your SOS is on' : (service.isOnline ? 'Sending your SOS' : 'SOS waiting to send'),
        message: delivered ? 'Your group can see where you are.' : 'It is kept on the phone and sent as soon as there is signal.',
        actionLabel: 'View SOS',
        onAction: () => _popup<void>('sos', () => EmergencySosSheet.show(context, lat: me.lat, lng: me.lng), protected: true),
        priority: AlertPriority.sos,
        order: 1000,
      ));
    }
    // Someone else's emergency in my group: the big incident banner (SOS and crash first).
    // Calm Alerts Rule 2 & Round 3: CHECKING alerts never show red IncidentBanner in the pack.
    final myPos = RideFacts.hasPosition(me);
    for (final i in incidents.where((x) => !x.isMe)) {
      final live = i.alertId == null
          ? null
          : convoy.activeAlerts.where((a) => a.alertId == i.alertId).firstOrNull;
      if (live != null && live.isChecking) continue;
      // v3.62 owner QA ("+1 more" with a single SOS): one banner per rider; a second alert of the same rider (an SOS
      // and a crash, or an older alert still open) is the same emergency, not one more.
      if (!incidentSubjects.add(i.subjectUserId)) continue;
      emergencyKeys.add(i.key);
      out.add(_Slot(
        subject: i.subjectUserId,
        key: i.key,
        tier: AlertTier.critical,
        title: i.title,
        priority: i.isAlert ? AlertPriority.sos : AlertPriority.groupSafety,
        order: 900,
        child: IncidentBanner(
          incident: i,
          myLat: myPos ? me.lat : null,
          myLng: myPos ? me.lng : null,
          nowMs: nowMs,
          route: convoy.routeLine,
          phone: convoy.riders[i.subjectUserId]?.phone ?? '',
          onOpen: () => _openIncident(i),
        ),
      ));
    }
    // Assistance requests from other groups (mine first). After "Can't assist" only the Alerts tab keeps it.
    final assists = <AssistRequest>[];
    final active = service.activeAssist;
    if (active != null) assists.add(active);
    for (final a in service.assistRequests) {
      if (active != null && a.incidentId == active.incidentId) continue;
      if (a.myStatus == ResponderStatus.declined || assistStageOf(a) == AssistStage.closed) continue;
      assists.add(a);
    }
    for (var k = 0; k < assists.length; k++) {
      final a = assists[k];
      emergencyKeys.add('ASSIST:${a.incidentId}');
      out.add(_Slot(
        subject: 'ASSIST:${a.incidentId}',
        key: 'ASSIST:${a.incidentId}',
        tier: AlertTier.critical,
        title: AssistTexts.requestTitle,
        priority: AlertPriority.assistRequest,
        order: 900 - k,
        child: AssistBanner(
          request: a,
          myLat: myPos ? me.lat : null,
          myLng: myPos ? me.lng : null,
          route: convoy.routeLine,
          nowMs: nowMs,
          onOpen: () => _openAssist(a),
        ),
      ));
    }
    // Accidents reported ahead (amber, never red).
    final views = <String, HazardView>{for (final v in guidance?.hazards ?? const <HazardView>[]) v.hazard.hazardId: v};
    for (final h in service.hazards) {
      if (guidance != null && !views.containsKey(h.hazardId)) continue; // passed
      final key = 'HAZARD:${h.hazardId}';
      out.add(_Slot(
        key: key,
        tier: AlertTier.important,
        title: L10n.t('hazard.title').toUpperCase(),
        priority: AlertPriority.hazard,
        dismissible: true,
        child: HazardBanner(
          hazard: h,
          view: views[h.hazardId],
          onTap: () => _focus(h.lat, h.lng),
          onDismiss: () => _dismissAlert(key),
        ),
      ));
    }
    // FEAT-02: Severe road hazard alerts ahead (within 500m)
    for (final rh in service.roadHazards) {
      final d = myPos ? GeoMath.haversine(me.lat, me.lng, rh.lat, rh.lng) : null;
      if (d != null && d <= 500 && d >= 10) {
        final key = 'ROAD_HAZARD:${rh.eventId}';
        out.add(_Slot(
          key: key,
          tier: AlertTier.important,
          title: RoadHazardHudPill.titleFor(rh), // 3.55: by kind
          priority: AlertPriority.hazard,
          dismissible: true,
          child: RoadHazardHudPill(
            hazard: rh,
            distanceM: d.round(),
            onTap: () => _focus(rh.lat, rh.lng),
            onDismiss: () => _dismissAlert(key),
            // 3.55: a saved report the rider finds fixed.
            onFixed: rh.fromHistory ? () => service.clearSavedRoadHazard(rh.eventId) : null,
          ),
        ));
      }
    }
    // FEAT-03: Emergency Siren Acoustic Frequency Detector
    final sirenEvent = _sirenDetector?.activeSirenNotifier.value;
    if (sirenEvent != null) {
      // 3.55: keyed per episode, so a dismissed card does not hide later sirens on this ride.
      final key = 'EMERGENCY_SIREN_${_sirenDetector?.sirenEpisode ?? 0}';
      out.add(_Slot(
        key: key,
        tier: AlertTier.critical,
        title: 'EMERGENCY SIREN',
        priority: AlertPriority.hazard,
        dismissible: true,
        child: SirenHudPill(
          event: sirenEvent,
          onDismiss: () => _dismissAlert(key),
        ),
      ));
    }
    // FEAT-01: BLE Handlebar Wireless Remote Paired Status
    final remote = _bleRemote;
    if (remote != null && remote.status == BleRemoteStatus.paired) {
      const key = 'BLE_REMOTE_STATUS';
      out.add(_Slot(
        key: key,
        tier: AlertTier.normal,
        title: 'HANDLEBAR REMOTE',
        priority: AlertPriority.routeInfo,
        dismissible: true,
        child: BleRemoteHudPill(
          status: remote.status,
          batteryPercent: remote.batteryLevel,
          onDismiss: () => _dismissAlert(key),
        ),
      ));
    }
    // FEAT-04: Smartwatch Biometric Trauma & Pulse HUD Pill
    final bioBridge = BiometricSafetyBridge();
    if (bioBridge.isActive && (bioBridge.snapshot.isConnected || bioBridge.snapshot.currentBpm > 0)) {
      const key = 'BIOMETRIC_PULSE_STATUS';
      out.add(_Slot(
        key: key,
        tier: bioBridge.snapshot.isCritical ? AlertTier.critical : AlertTier.normal,
        title: 'BIOMETRIC PULSE',
        priority: bioBridge.snapshot.isCritical ? AlertPriority.sos : AlertPriority.routeInfo,
        dismissible: !bioBridge.snapshot.isCritical,
        child: BiometricPulseHudPill(
          snapshot: bioBridge.snapshot,
          onDismiss: () => _dismissAlert(key),
        ),
      ));
    }
    // FEAT-06: Smart Airbag Vest Peripheral Bluetooth Bridge HUD Pill
    final airbag = SmartAirbagBridgeService();
    if (airbag.isConnected ||
        airbag.connectionState == AirbagConnectionState.fault) {
      const key = 'SMART_AIRBAG_STATUS';
      final isDeployed = airbag.connectionState == AirbagConnectionState.deployed;
      out.add(_Slot(
        key: key,
        tier: isDeployed ? AlertTier.critical : AlertTier.normal,
        title: 'AIRBAG VEST',
        priority: isDeployed ? AlertPriority.sos : AlertPriority.routeInfo,
        dismissible: !isDeployed,
        child: SmartAirbagHudPill(
          connectionState: airbag.connectionState,
          telemetry: airbag.telemetry,
          batteryLevel: airbag.batteryLevel,
          onDismiss: () => _dismissAlert(key),
        ),
      ));
    }

    // "Another nearby rider is responding": neutral, hides by itself.
    for (final n in service.assistNotices) {
      if (n.reason != AssistClosedReason.taken) continue;
      final until = n.at + NetworkConstants.assistTakenShowFor.inMilliseconds;
      if (nowMs >= until) continue;
      _armHideTimer(until, nowMs);
      out.add(_Slot(
        key: 'ASSIST_TAKEN:${n.incidentId}',
        tier: AlertTier.normal,
        title: AssistTexts.takenTitle,
        message: AssistTexts.takenBody,
        priority: AlertPriority.routeInfo,
        dismissible: true,
      ));
    }
    // About me: the group was asked to check on me (or my lead heard no reply): one tap says I'm OK.
    for (final i in incidents.where((x) => x.isMe && !x.isAlert)) {
      out.add(_Slot(
        key: i.key,
        tier: AlertTier.important,
        title: i.title,
        message: "Automatic check. Tap I'm OK if you are fine.",
        actionLabel: "I'm OK",
        onAction: () => _imOk(service),
      ));
    }
    // Ride safety prompts on this phone only ("Are you OK?", "Time for a break", "Overspeed", "Fuel").
    final safetySvc = context.read<SafetyService?>();
    final hasFuelOfferCard = safetySvc?.fuelOffer != null;
    final hasRefuelCard = safetySvc?.refuelQuestion != null;
    for (final p in prompts) {
      final second = p.secondaryLabel;
      final isOverspeed = p.kind == SafetyPromptKind.overspeed;
      final isFuel = p.kind == SafetyPromptKind.fuel;
      // DEDUPLICATION: Only suppress fuel/refuel prompts when their dedicated interactive
      // card (FuelApprovalCard or RefuelQuestionCard) is actively shown; keep range-only
      // reminders and passed-pump "Turn back" alerts visible in the HUD.
      if (p.key == SafetyConstants.promptFuel && hasFuelOfferCard) continue;
      if (p.key == SafetyConstants.promptRefuelCheck && hasRefuelCard) continue;
      out.add(_Slot(
        key: p.key,
        tier: p.tier,
        priority: isOverspeed ? AlertPriority.sos : (p.tier == AlertTier.critical ? AlertPriority.sos : (p.tier == AlertTier.important ? AlertPriority.groupSafety : null)),
        order: isOverspeed ? 960 : 800,
        title: p.title,
        message: p.message,
        actionLabel: p.primaryLabel,
        onAction: () {
          if (isFuel) {
            if (p.key == SafetyConstants.promptFuel && p.primaryLabel == 'Go there') {
              _handleFuelPromptAction(service, me);
            } else {
              context.read<SafetyService>().answerPrompt(p.key);
            }
          } else {
            context.read<SafetyService>().answerPrompt(p.key);
          }
        },
        onDismiss: second == null ? null : () => context.read<SafetyService>().answerPrompt(p.key, primary: false),
        dismissible: !isOverspeed,
      ));
    }
    // 3.55 ride chat: a text from another rider (8 s). Reply opens the chat (typing only when stopped).
    // Locked cockpit: "New message from <name>", never the text (same rule as the lock-screen notification).
    final chat = service.chatBanner;
    if (chat != null) {
      final line = LockScreenCockpitPolicy.chatBanner(locked: _lockCockpit?.locked ?? false, senderName: chat.senderName, text: chat.text);
      out.add(_Slot(
        key: 'CHAT:${chat.messageId}',
        tier: AlertTier.normal,
        priority: AlertPriority.social,
        title: line.title,
        message: line.message,
        actionLabel: 'Open chat',
        onAction: () {
          service.dismissChatBanner();
          _openChat(convoy, me);
        },
        onDismiss: service.dismissChatBanner,
        dismissible: true,
      ));
    }
    final broadcast = service.systemBroadcastMessage;
    if (broadcast != null) {
      out.add(_Slot(key: 'BROADCAST', tier: AlertTier.critical, title: 'Safety message', message: broadcast));
    }
    // Alerts from the group timeline (same rules as the notifications). SOS is above already.
    for (final a in timelineAlerts) {
      if (a.key.startsWith('SOS:') || incidentKeys.contains(a.key)) continue;
      // The route status line already says it (and a new route is on the way).
      if (a.key == 'OFF_ROUTE:$uid' && _guide.handlesOffRoute) continue;
      if (!a.standing && a.tier == AlertTier.normal) continue;
      final r = a.userId == null ? null : convoy.riders[a.userId];
      final routeInfo = a.key.startsWith('OFF_ROUTE:') || a.key == AlertPolicy.meetingKey;
      out.add(_Slot(
        key: a.key,
        tier: a.tier,
        priority: routeInfo ? AlertPriority.routeInfo : null,
        title: a.spec.title,
        message: a.spec.body.isEmpty ? null : a.spec.body,
        actionLabel: (r != null && r.userId != uid) ? 'Show on map' : null,
        onAction: (r != null && r.userId != uid)
            ? () {
                _focus(r.lat, r.lng);
                _openRider(r);
              }
            : null,
        dismissible: a.tier != AlertTier.critical,
      ));
    }
    // "Wait for me": the newest request of the last 2 minutes, gone by itself after that.
    String? waitName;
    var waitAt = 0;
    convoy.waitRequests.forEach((name, at) {
      if (nowMs - at < 120000 && at > waitAt) {
        waitAt = at;
        waitName = name;
      }
    });
    final wn = waitName;
    if (wn != null) {
      _armWaitTimer(waitAt + 120000, nowMs);
      final mine = wn == me.name;
      out.add(_Slot(
        key: 'WAIT:$waitAt',
        tier: AlertTier.important,
        title: mine ? 'You asked the group to wait' : '$wn asked the group to wait',
        message: mine ? null : 'Pull over safely and wait for them.',
        dismissible: true,
      ));
    }
    final ok = service.sosOkNotice;
    if (ok != null) out.add(_Slot(key: 'SOS_OK', tier: AlertTier.normal, title: ok));
    // 3.55 place reviews: "How was Sri Sai Dhaba?" after a while there, only when stopped
    // (the service never offers it while riding or during an SOS / crash alarm).
    final placePrompt = context.select<PlaceReviewService?, PlaceReviewPrompt?>((s) => s?.prompt);
    final placeReviews = context.read<PlaceReviewService?>();
    // 3.55 taps while moving: the non-urgent cards below that need a tap show their buttons only
    // when stopped (a pillion can always tap); while moving, one line once and a chip.
    final canTap = _advice.tapGate.canTap;
    if (placePrompt != null && placeReviews != null && context.featureOn('placeReviews') && !canTap) {
      final key = 'PLACE_REVIEW:${placePrompt.placeId}';
      if (_advice.movingLines.take(key)) {
        context.read<VoiceService?>()?.speak(MovingCardText.reviewSpoken(placePrompt.place.displayName), priority: VoicePriority.important, key: key).ignore();
      }
      out.add(_Slot(
        key: key,
        tier: AlertTier.normal,
        priority: AlertPriority.social,
        title: placePrompt.title,
        child: MovingCardChip(text: MovingCardText.reviewChip(placePrompt.place.displayName), icon: Icons.star_rounded),
      ));
    } else if (placePrompt != null && placeReviews != null && context.featureOn('placeReviews')) {
      out.add(_Slot(
        key: 'PLACE_REVIEW:${placePrompt.placeId}',
        tier: AlertTier.normal,
        priority: AlertPriority.social,
        title: placePrompt.title,
        message: placePrompt.message,
        actionLabel: 'Rate',
        onAction: () => PlaceReviewPromptBanner.rate(context, placeReviews, placePrompt),
        dismissible: true,
        onDismiss: placeReviews.dismissPrompt,
        // v3.62 safety audit (5): no points on the cockpit ("+10 RP" on the stop card): the card reads the points from
        // RoadCredService, which is hidden from it here (the rating sheet it opens is a route of its own).
        child: Provider<RoadCredService?>.value(
          value: null,
          child: PlaceReviewPromptBanner(prompt: placePrompt, service: placeReviews),
        ),
      ));
    }
    // v3.64 r31: a place riders liked, a few km ahead on the route (never spoken; buttons only when it is safe to tap).
    final liked = _likedAhead(convoy, me, nowMs);
    if (liked != null) {
      out.add(_Slot(
        key: 'LIKED_AHEAD:${liked.suggestion.placeId}',
        tier: AlertTier.normal,
        priority: AlertPriority.social,
        title: liked.label,
        message: canTap ? (liked.suggestion.topChips.isEmpty ? null : liked.suggestion.topChips.take(3).join(' · ')) : null,
        actionLabel: canTap ? 'Add stop' : null,
        onAction: canTap ? () => _addLikedStop(service, liked) : null,
        dismissible: true,
        onDismiss: () => setState(() => _liked = null),
        child: canTap ? null : MovingCardChip(text: liked.label, icon: liked.suggestion.isStay ? Icons.hotel_rounded : Icons.restaurant_rounded),
      ));
    }
    // 3.55 riding roles: "You are now the sweeper, drop back..." (mine is important, others normal).
    final role = service.roleNotice;
    if (role != null) {
      out.add(_Slot(
        key: 'ROLE:${role.title}',
        tier: role.mine ? AlertTier.important : AlertTier.normal,
        title: role.title,
        message: role.message.isEmpty ? null : role.message,
        dismissible: true,
        onDismiss: service.dismissRoleNotice,
      ));
    }
    // 3.55: "You left the group's route": the way back first, then a wait request or my own way.
    if (_advice.offGroupShow && !canTap) {
      out.add(_Slot(
        key: 'OFF_GROUP:${_advice.offGroupSinceMs}',
        tier: AlertTier.important,
        title: OffRouteGroupMonitor.title,
        child: const MovingCardChip(text: MovingCardText.offRouteChip, icon: Icons.alt_route_rounded, important: true),
      ));
    } else if (_advice.offGroupShow) {
      final key = 'OFF_GROUP:${_advice.offGroupSinceMs}';
      final target = _advice.rejoinTarget(convoy, me, nowMs);
      out.add(_Slot(
        key: key,
        tier: AlertTier.important,
        title: OffRouteGroupMonitor.title,
        child: RideAlert(
          tier: AlertTier.important,
          title: OffRouteGroupMonitor.title,
          message: target == null ? 'No recent position from the group.' : 'The group is near ${StatusText.safetyNameOr(target.peer.name, 'a rider')}.',
          actionLabel: target == null ? null : 'Route to group',
          onAction: target == null ? null : () => _routeToGroup(convoy, me),
          moreActions: [
            ('Ask group to wait', () {
              service.requestWait(me.name);
              setState(_advice.resolveOffGroup);
            }),
            ('Keep my own route', () => setState(_advice.resolveOffGroup)),
          ],
        ),
      ));
    }
    // Item 6: unified seat & bike change approvals (bottom slot, below SOS/CalmAlerts & voice; never over turn banner).
    final seatAsk = service.seatChangeAsk;
    if (seatAsk != null && !canTap) {
      out.add(_Slot(
        key: 'SEAT_ASK:${seatAsk.requestId}',
        tier: AlertTier.important,
        title: seatAsk.title,
        priority: AlertPriority.routeInfo,
        order: 249,
        child: MovingCardChip(text: '${seatAsk.title} · Stop to reply', icon: Icons.swap_horiz_rounded, important: true),
      ));
    } else if (seatAsk != null) {
      out.add(_Slot(
        key: 'SEAT_ASK:${seatAsk.requestId}',
        tier: AlertTier.important,
        title: seatAsk.title,
        priority: AlertPriority.routeInfo,
        order: 249,
        child: SeatChangeApproveCard(
          ask: seatAsk,
          nowMs: nowMs,
          stopped: true,
          onAccept: () => service.answerSeatChange(seatAsk.requestId, true),
          onDecline: () => service.answerSeatChange(seatAsk.requestId, false),
        ),
      ));
    }
    final seatNotice = service.seatChangeNotice;
    if (seatNotice != null) {
      out.add(_Slot(
        key: 'SEAT_NOTICE:${seatNotice.title}',
        tier: seatNotice.mine ? AlertTier.important : AlertTier.normal,
        title: seatNotice.title,
        priority: AlertPriority.routeInfo,
        order: 249,
        dismissible: true,
        onDismiss: service.dismissSeatChangeNotice,
        child: SeatChangeResultLine(notice: seatNotice, onDismiss: service.dismissSeatChangeNotice),
      ));
    }
    // 3.55 bike / pillion swap: someone asked me (Accept / Decline), then the outcome.
    final ask = service.swapAsk;
    if (ask != null && !canTap) {
      // The ask itself is spoken once by ConvoyService ("... Stop when safe to accept or decline.").
      out.add(_Slot(
        key: 'SWAP_ASK:${ask.requestId}',
        tier: AlertTier.important,
        title: ask.title,
        priority: AlertPriority.routeInfo,
        order: 250,
        child: MovingCardChip(text: MovingCardText.swapChip(ask.title), icon: Icons.swap_horiz_rounded, important: true),
      ));
    } else if (ask != null) {
      out.add(_Slot(
        key: 'SWAP_ASK:${ask.requestId}',
        tier: AlertTier.important,
        title: ask.title,
        priority: AlertPriority.routeInfo,
        order: 250,
        child: RideAlert(
          tier: AlertTier.important,
          title: ask.title,
          message: ask.message,
          actionLabel: 'Accept',
          onAction: () => service.answerSwap(ask.requestId, true),
          moreActions: [('Decline', () => service.answerSwap(ask.requestId, false))],
        ),
      ));
    }
    final swap = service.swapNotice;
    if (swap != null) {
      out.add(_Slot(
        key: 'SWAP:${swap.title}',
        tier: swap.mine ? AlertTier.important : AlertTier.normal,
        title: swap.title,
        message: swap.message.isEmpty ? null : swap.message,
        priority: AlertPriority.routeInfo,
        dismissible: true,
        onDismiss: service.dismissSwapNotice,
      ));
    }
    // 3.55 pillion seat: someone sat on my bike (Decline within a minute; later "Remove pillion" on
    // their rider card), and a pillion without a bike picks one (a pillion can always tap).
    final offer = service.pillionOffer;
    if (offer != null) {
      out.add(_Slot(
        key: 'PILLION_OFFER:${offer.pillionUserId}',
        tier: AlertTier.normal,
        title: offer.title,
        priority: AlertPriority.routeInfo,
        order: 251,
        child: canTap
            ? RideAlert(
                tier: AlertTier.normal,
                title: offer.title,
                message: offer.message,
                actionLabel: 'OK',
                onAction: service.dismissPillionOffer,
                moreActions: [('Decline', () => service.unseatPillion(offer.pillionUserId))],
              )
            : MovingCardChip(text: offer.title, icon: Icons.airline_seat_recline_normal_rounded),
      ));
    }
    if (service.pillionNeedsSeat && service.supportsPillionSeat) {
      out.add(_Slot(
        key: 'PILLION_PICK',
        tier: AlertTier.normal,
        title: 'Pick the bike you ride on',
        priority: AlertPriority.routeInfo,
        order: 252,
        child: RideAlert(
          tier: AlertTier.normal,
          title: 'Pick the bike you ride on',
          message: 'Your group then sees you on that bike.',
          actionLabel: 'Pick bike',
          onAction: () => showPillionSeatSheet(context, service),
          moreActions: [('Not now', service.dismissPillionPick)],
        ),
      ));
    }
    // 3.55: "Historic place on your way: Golconda Fort" (normal tier, Show / Add stop).
    final heritage = _advice.heritage;
    if (heritage != null && nowMs < _advice.heritageUntilMs && !canTap) {
      // Spoken once when it was found (RideAdvisories); the Show / Add stop buttons wait for a stop.
      out.add(_Slot(
        key: 'HERITAGE:${heritage.poi.id}',
        tier: AlertTier.normal,
        title: 'Historic place on your way: ${heritage.poi.displayName}',
        child: MovingCardChip(text: MovingCardText.heritageChip(heritage.poi.displayName), icon: Icons.account_balance_rounded),
      ));
    } else if (heritage != null && nowMs < _advice.heritageUntilMs) {
      final key = 'HERITAGE:${heritage.poi.id}';
      final title = 'Historic place on your way: ${heritage.poi.displayName}';
      out.add(_Slot(
        key: key,
        tier: AlertTier.normal,
        title: title,
        child: RideAlert(
          tier: AlertTier.normal,
          title: title,
          message: heritage.message,
          actionLabel: 'Show',
          onAction: () => _focus(heritage.poi.lat, heritage.poi.lng),
          moreActions: [('Add stop', () => _heritageStop(service, heritage))],
          onDismiss: () {
            _advice.dismissHeritage();
            _dismissAlert(key);
          },
        ),
      ));
    }
    // v3.64 B10: Android battery saver turned on during the ride (location may pause with the screen off).
    // Informational, below every safety card; never while an emergency is open; once per ride; never spoken.
    if (_powerSaveTip.shouldShow(
      rideId: convoy.groupId,
      rideLive: !_isTerminalTripStatus(convoy.tripStatus),
      osPowerSave: _osPowerSave,
      emergencyOpen: service.pendingSos != null || convoy.activeAlerts.any((a) => !a.resolved),
    )) {
      out.add(_Slot(
        key: 'POWER_SAVE_TIP',
        tier: AlertTier.normal,
        title: PowerSaveTip.title,
        message: PowerSaveTip.message,
        priority: AlertPriority.routeInfo,
        dismissible: true,
        onDismiss: () => setState(_powerSaveTip.done),
        actionLabel: PowerSaveTip.actionLabel,
        onAction: () async {
          setState(_powerSaveTip.done);
          if (!await SafetyNative.openBatterySaverSettings()) await SafetyNative.openAppBatterySettings();
        },
      ));
    }
    // 3.55 engine care from the garage bike's details: a rest after a long hard stretch.
    final safetyForEngine = context.read<SafetyService?>();
    final engine = safetyForEngine?.engineNotice;
    if (safetyForEngine != null && engine != null) {
      out.add(_Slot(
        key: 'ENGINE:${engine.title}',
        tier: AlertTier.normal,
        title: engine.title,
        message: engine.message.isEmpty ? null : engine.message,
        dismissible: true,
        onDismiss: safetyForEngine.dismissEngineNotice,
      ));
    }
    // 3.55 road context: sharp bend, road speed limit, altitude or night care (informational;
    // road care itself stays silent and hidden while an emergency is open).
    final roadNotice = safetyForEngine?.roadCare.notice;
    if (safetyForEngine != null && roadNotice != null) {
      out.add(_Slot(
        key: roadNotice.key,
        tier: roadNotice.important ? AlertTier.important : AlertTier.normal,
        title: roadNotice.title,
        message: roadNotice.message.isEmpty ? null : roadNotice.message,
        priority: AlertPriority.routeInfo,
        dismissible: true,
        onDismiss: safetyForEngine.roadCare.dismissNotice,
        // Round 9: rough road, twisty road and nudges have no Settings switch; they can be quieted
        // for this ride from their card (the next ride starts with them on again).
        actionLabel: safetyForEngine.roadCare.canMute(roadNotice.key) ? RideWarningMute.actionLabel : null,
        onAction: safetyForEngine.roadCare.canMute(roadNotice.key) ? () => safetyForEngine.roadCare.muteForRide(roadNotice.key) : null,
      ));
    }
    // 3.55 SOS battery reserve (below 10%): "Battery saver for SOS is on" (informational).
    final reserve = context.read<SosBatteryReserve?>();
    if (reserve != null && reserve.showCard) {
      out.add(_Slot(
        key: 'SOS_RESERVE',
        tier: AlertTier.important,
        title: SosBatteryReserve.cardTitle,
        message: reserve.beaconSent ? SosBatteryReserve.cardMessage : SosBatteryReserve.cardMessageNotSent,
        priority: AlertPriority.groupSafety,
        order: 150,
        dismissible: true,
        onDismiss: reserve.dismissCard,
      ));
    }
    // 3.55 phone-mount check: once per ride when the phone is not in a handlebar mount.
    final sensorNotice = safetyForEngine?.sensorSafety.notice;
    if (safetyForEngine != null && sensorNotice != null) {
      out.add(_Slot(
        key: sensorNotice.key,
        tier: AlertTier.normal,
        title: sensorNotice.title,
        message: sensorNotice.message,
        priority: AlertPriority.routeInfo,
        dismissible: true,
        onDismiss: safetyForEngine.sensorSafety.dismissNotice,
      ));
    }
    // 3.55 no-signal ahead (mine and other riders'): informational route cards, never above safety.
    final soloGuardian = context.read<SoloGuardianService?>();
    for (final n in soloGuardian?.notices ?? const <SoloGuardianNotice>[]) {
      out.add(_Slot(key: n.key, tier: AlertTier.normal, title: n.title, message: n.message, dismissible: true,
          onDismiss: () => soloGuardian?.dismissNotice(n.key)));
    }
    // 3.55 group safety (missing-rider check, buddy, stretch, group break, risky stretch): group
    // safety priority at most, so SOS / crash / incidents always rank above; the card is the child
    // (slot message left empty so no other filter hides it).
    final groupSafety = context.watch<GroupSafetyService?>();
    if (groupSafety != null) {
      for (final n in groupSafety.notices) {
        out.add(_Slot(
          key: 'GS:${n.key}',
          tier: GroupSafetyCard.tierOf(n),
          title: n.title,
          child: GroupSafetyCard(notice: n, service: groupSafety, onSos: () => _triggerSos(service, _auth ?? context.read<AuthService>())),
        ));
      }
    }
    // The invite code belongs to a group ride; a solo ride (Community host) has none to share.
    if (convoy.riders.length <= 1 && convoy.hasGroupFeatures) {
      out.add(_Slot(
        key: 'SHARE_CODE',
        tier: AlertTier.normal,
        title: 'Share code ${convoy.joinCode}',
        message: 'Your group joins with this code.',
        actionLabel: 'Share',
        onAction: () => _shareInvite(convoy),
        dismissible: true,
      ));
    }
    // Other public groups nearby (social): only when nothing safety related is open.
    final anyEmergency = out.any((s) => s.priority == AlertPriority.sos);
    final social = AlertArbiter.socialAllowed(
      anyEmergency: anyEmergency,
      anyAssist: service.assistRequests.isNotEmpty || service.activeAssist != null,
      anyHazard: service.hazards.isNotEmpty,
    );
    if (social) {
      for (final e in service.encounters) {
        final waved = e.theyWavedAt;
        if (waved != null) {
          final until = waved + NetworkConstants.waveShowFor.inMilliseconds;
          if (nowMs < until) {
            _armHideTimer(until, nowMs);
            out.add(_Slot(
              key: 'MEET:${e.encounterId}:WAVE:$waved',
              tier: AlertTier.normal,
              title: DiscoveryTexts.waved(e),
              priority: AlertPriority.social,
              order: 200,
              child: WavedLine(encounter: e),
            ));
          }
        }
        out.add(_Slot(
          key: 'MEET:${e.encounterId}',
          tier: AlertTier.normal,
          title: DiscoveryTexts.title(e),
          priority: AlertPriority.social,
          order: 100,
          child: DiscoveryCard(
            encounter: e,
            onView: () => _popup<void>('discovery', () => showDiscoverySheet(context, e, onWave: () => service.wave(e.encounterId))),
            onWave: () => service.wave(e.encounterId),
            onIgnore: () => service.ignoreEncounter(e.encounterId),
          ),
        ));
      }
    }
    // DEDUPLICATION: Suppress offer/convoy-duplicate fuel alerts when their dedicated card or pill
    // already owns them; never strip explicit "Turn back" passed-pump or simple-range prompts.
    // v3.62 safety audit (4): never a safety card (see [cockpitDropsAsFuelDuplicate]).
    out.removeWhere((s) => cockpitDropsAsFuelDuplicate(
          key: s.key,
          tier: s.tier,
          priority: s.priority,
          title: s.title,
          message: s.message,
          emergency: emergencyKeys.contains(s.key),
          fuelOfferCard: hasFuelOfferCard,
          refuelCard: hasRefuelCard,
        ));
    // v3.62 QA5 (B20, "2 in ride alerts" in a solo ride with nothing to see): the line under an empty slot counts the
    // hidden cards that still matter (important or critical, one per rider / incident), not the plain info cards that
    // went away by themselves after a few seconds (the share code, route tips).
    _activeAlertCount = out
        .where((s) => _dismissed.contains(s.key) && s.tier != AlertTier.normal)
        .map((s) => s.subject ?? s.key)
        .toSet()
        .length;
    final visible = out.where((s) => !_dismissed.contains(s.key)).toList();
    // Priority first (SOS, assistance, hazard, group safety, route, social), then
    // critical before important before normal; within that the order above (stable).
    // v3.62 safety audit (3): emergencies (mine, another rider's SOS / crash, assistance) before everything else.
    return arrangeCockpitSlots<_Slot>(visible,
        priority: (s) => s.priority, order: (s) => s.order, emergency: (s) => emergencyKeys.contains(s.key));
  }

  /// v3.62 wave 7 (board Ride_Alerts): a SEPARATED or STOPPED slot drawn as [RidePackAlertV362], or null to keep
  /// [RideAlert]. Only the drawing changes: the slot's tier, words, action and dismiss are passed as they are, and
  /// critical slots (and everything else) keep the old card.
  Widget? _packAlertV362(_Slot slot, ConvoyModel convoy, RiderModel me, String uid) {
    if (!_v362 || slot.tier == AlertTier.critical) return null;
    final kind = packAlertKindOf(slot.key, uid);
    if (kind == null) return null;
    final subject = convoy.riders[packAlertSubject(slot.key)];
    final myTag = rideRoleTag(lead: RideFacts.findLead(convoy)?.userId == uid, sweeper: me.isSweeper);
    return RidePackAlertV362(
      kind: kind,
      tier: slot.tier,
      title: slot.title,
      message: slot.message,
      riderName: subject?.name,
      myRoleTag: myTag,
      actionLabel: slot.actionLabel,
      onAction: slot.onAction,
      onDismiss: slot.onDismiss ?? (slot.key != 'MY_SOS' ? () => _dismissAlert(slot.key) : null),
    );
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final service = context.watch<ConvoyService>();
    final rtState = context.select<RealtimeService?, RealtimeState>((r) => r?.state ?? RealtimeState.connected);
    final timeline = context.watch<TimelineService?>();
    final guidance = context.watch<EmergencyGuidance?>();
    final lowData = context.select<SettingsService?, bool>((s) => s?.lowData ?? false);
    // v3.61: the rider's thumb side (talk + map buttons left, SOS right when on).
    final controlsLeft = context.select<SettingsService?, bool>((s) => s?.cockpitControlsLeft ?? false);
    _v362 = rideV362On(context); // v3.62 wave 7: look only (see [_v362]).
    // This phone's ride safety prompts ("Are you OK?", "Time for a break").
    final prompts = widget.debugSafetyPrompts ?? safetyPromptsOf(context);
    // 3.55 engine care: rebuild when the "give your engine a rest" notice comes or goes.
    context.select<SafetyService?, Object?>((s) => s?.engineNotice);
    // 3.55 no-signal ahead cards (lib/data/services/solo_guardian_service.dart).
    context.select<SoloGuardianService?, int>((s) => s?.notices.length ?? 0);
    // 3.55 road context card and night contrast for alert cards.
    context.select<SafetyService?, (Object?, bool)>((s) => (s?.roadCare.notice, s?.roadCare.isNight ?? false));
    // 3.55 phone-mount card and the SOS battery reserve card.
    context.select<SafetyService?, Object?>((s) => s?.sensorSafety.notice);
    context.select<SosBatteryReserve?, (bool, bool)>((r) => (r?.showCard ?? false, r?.beaconSent ?? false));
    // 3.16: the fuel reminder row, the weather line and the route map prefetch state.
    final fuelRangeKm = context.select<SettingsService?, int>((s) => s?.fuelRangeKm ?? 0);
    final riddenKm = context.select<SafetyService?, int>((s) => ((s?.riddenSinceFillM ?? 0) / 1000).round());
    // v3.62 QA (fix_portrait2.png): weather being off (gateway 503 WEATHER_OFF) no longer counts as "Offline mode", so
    // the cockpit does not watch WeatherService as a whole any more (only the rain line below).
    final weatherLine = context.select<WeatherService?, String?>((w) {
      final last = w?.last;
      return (last != null && last.rain) ? last.line : null;
    });
    // Rebuilds only when the prefetch state changes (at most every 500 ms while it runs).
    context.select<TilePrefetcher?, (bool, int, int, String?)>((p) => (p?.running ?? false, p?.done ?? 0, p?.total ?? 0, p?.error));
    final prefetcher = context.read<TilePrefetcher?>();
    final convoy = service.allConvoys[widget.convoyId];

    if (convoy == null || convoy.tripStatus == 'ENDED') return _ended(context);

    final isOffline = !service.isOnline || rtState != RealtimeState.connected;
    // v3.62 QA: "Offline mode" only when the app is really offline (no network or no live link). Weather alone being
    // unavailable shows nothing here: the ride sheet simply has no weather line.
    final isOfflineMode = isOffline;

    final uid = auth.currentUserId ?? service.myUserId ?? '';
    final me = convoy.riders[uid] ??
        RiderModel(userId: uid.isEmpty ? '0' : uid, name: auth.currentUserName ?? 'Rider', lat: 0.0, lng: 0.0, lastSeenEpochMs: 0);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Remaining distance and ETA along the part of the route still to ride, once I am on it.
    final guideLeft = RideFacts.hasDestination(convoy) ? _guide.remainingM : null;
    final baseSnap = _snapshotFor(convoy, uid);
    final snap = guideLeft == null ? baseSnap : baseSnap.withRemaining(guideLeft, _guide.eta);
    final planPoints = _routeFor(convoy, me);
    // v3.64: the dashed guide is drawn as it is (the guide's matched line belongs to the old route).
    final routePoints = _routeProvisional ? planPoints : _activeLine(planPoints);
    final colors = MemberColors.assign(convoy.riders.keys);
    final statuses = <String, RiderStatus>{
      for (final r in convoy.riders.values)
        r.userId: riderStatusOf(r, convoy,
            isMe: r.userId == uid,
            nowMs: now,
            online: rtState == RealtimeState.connected,
            gpsActive: service.isRealGpsActive,
            myAccuracyM: service.myFixAccuracyM),
    };
    final stoppedFor = RideFacts.stoppedFor(me, nowMs: now, thresholdSeconds: convoy.stopThresholdSeconds);
    final lead = service.canEditRoute;

    // "Leave ride" from the ride notification (3.16): never one tap; a confirm first.
    if (service.leaveRequestedFromNotification && !_leaveNoticeScheduled) {
      _leaveNoticeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _leaveNoticeScheduled = false;
        if (!mounted) return;
        _leaveFromNotification(service, uid);
      });
    }

    // SOS from the ride notification: nothing was sent; the hold screen asks for the hold first.
    if (service.sosRequestedFromNotification && !_sosNoticeScheduled) {
      _sosNoticeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sosNoticeScheduled = false;
        if (!mounted) return;
        service.clearSosRequest();
        if (!SosHoldScreen.isOpen) _openSosHold(service, auth);
      });
    }

    _follow(me);

    // Connection and GPS in words, for the top bar.
    var newestOther = 0;
    for (final r in convoy.riders.values) {
      if (r.userId != uid && r.lastSeenEpochMs > newestOther) newestOther = r.lastSeenEpochMs;
      final speedExpiresAt = r.lastSeenEpochMs + RideThresholds.staleAfter.inMilliseconds;
      if (r.lastSeenEpochMs > 0 && speedExpiresAt > now) _armHideTimer(speedExpiresAt, now);
    }
    final connection = ConnectionBanner.status(
      state: rtState,
      lastUpdateMs: newestOther,
      nowMs: now,
      serverUnreachable: service.serverUnreachable,
      serverBusy: service.serverBusy,
    );
    if (connection != null) {
      _armStaleTimer();
    }
    final gps = RideFacts.gpsState(
      active: service.isRealGpsActive,
      lastFixMs: me.lastSeenEpochMs,
      accuracyM: service.myFixAccuracyM,
      moving: me.speedKmh >= RideThresholds.movingSpeedKmh,
      nowMs: now,
    );

    // One top slot, by priority: my SOS, my group's emergency (the big incident banner), an
    // assistance request, an accident ahead, group safety, route info, then other groups nearby.
    final incidents = incidentsFor(convoy, timeline, uid, now);
    final slots = _slots(
      convoy: convoy,
      service: service,
      me: me,
      uid: uid,
      timelineAlerts: _alertsFor(timeline, convoy, uid, now),
      incidents: incidents,
      prompts: prompts,
      nowMs: now,
      guidance: guidance,
    );
    final topSlot = slots.isEmpty ? null : slots.first;
    // v3.62 QA (S2): a critical alert (my SOS, another rider's SOS / crash) goes right under the top bar, above the
    // lower-priority cards (permission warning, offline, public ride...), so it shows at once and fully on screen.
    final criticalTop = topSlot != null && topSlot.tier == AlertTier.critical;
    // v3.62 QA6 SAFETY: any open alert of the group (an SOS, a crash, a Calm Alerts check "may have fallen") or my own
    // SOS being sent keeps the top column (banner / check cards) on screen through a map tap.
    final hudHidden = LiveCockpitMapScreen.hudHidden(
      chromeHidden: _chromeHidden,
      criticalTop: criticalTop || convoy.activeAlerts.any((a) => !a.resolved) || service.pendingSos != null,
    );
    if (!criticalTop && _criticalBottom.value != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _criticalBottom.value = 0;
      });
    }
    // v3.60 join approval: a new rider waiting to be let in shows the controls again (host / head only).
    final pendingJoins = lead ? convoy.pendingMembers : const <String, String>{};
    if (pendingJoins.length > _lastPendingCount && _chromeHidden) scheduleMicrotask(() => _setChromeHidden(false));
    _lastPendingCount = pendingJoins.length;
    // v3.60 meet first: while the group gathers, each rider is routed to the meeting point on their own.
    final gather = convoy.gathering != null && convoy.gathering!.active ? convoy.gathering : null;
    final gatherDistM = gather != null && RideFacts.hasPosition(me) ? GeoMath.haversine(me.lat, me.lng, gather.lat, gather.lng) : null;
    final gatherArrived = gather == null
        ? 0
        : convoy.riders.values.where((r) => RideFacts.hasPosition(r) && GeoMath.haversine(r.lat, r.lng, gather.lat, gather.lng) <= RideGathering.arrivedM).length;
    if (gather != null && gatherDistM != null && gatherDistM > RideGathering.arrivedM && _gatherRoutedFor != convoy.groupId) {
      _gatherRoutedFor = convoy.groupId;
      final name = gather.name.isEmpty ? 'Meeting point' : gather.name;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _guide.routeToGroup(lat: gather.lat, lng: gather.lng, name: name).ignore();
      });
    }
    // v3.57.7 ride kinds: a destination ride routes each rider to the destination on their own, and the cockpit shows
    // who's on the way (also while a meet-up gathers, instead of the one-line gathering card).
    final destRide = convoy.rideKind == RideKind.destination && (convoy.destinationLat != 0 || convoy.destinationLng != 0);
    if (destRide && _destRoutedFor != convoy.groupId && RideFacts.hasPosition(me) &&
        GeoMath.haversine(me.lat, me.lng, convoy.destinationLat, convoy.destinationLng) > 300) {
      _destRoutedFor = convoy.groupId;
      final name = convoy.destinationName.isEmpty ? 'Destination' : convoy.destinationName;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _guide.routeToGroup(lat: convoy.destinationLat, lng: convoy.destinationLng, name: name).ignore();
      });
    }
    final boardTarget = gather != null ? (gather.lat, gather.lng) : (destRide ? (convoy.destinationLat, convoy.destinationLng) : null);
    final boardRows = boardTarget == null || convoy.riders.length < 2
        ? null
        : ArrivalBoard.rows(
            [
              for (final r in convoy.riders.values)
                ArrivalInput(
                  userId: r.userId,
                  name: r.name,
                  lat: RideFacts.hasPosition(r) ? r.lat : null,
                  lng: RideFacts.hasPosition(r) ? r.lng : null,
                  speedKmh: r.speedKmh,
                  lastSeenMs: r.lastSeenEpochMs,
                  arrivedAtMs: destRide ? (convoy.destinationArrivals[r.userId]?.arrivedAt ?? 0) : 0,
                  parkingNote: convoy.parkingNotes[r.userId]?.note ?? '',
                ),
            ],
            targetLat: boardTarget.$1,
            targetLng: boardTarget.$2,
            myId: me.userId,
            nowMs: now,
          );
    // A new important / critical card (off-route, regroup, hazard...) brings the full cockpit back from the AOD.
    if (topSlot?.key != _lastAlertKey) {
      _lastAlertKey = topSlot?.key;
      if (topSlot != null && topSlot.tier != AlertTier.normal) _noteAlert();
    }
    // v3.62 QA5 (B31-B36): an emergency (only those slots carry a subject) that is new on top closes the open ride sheet,
    // so the banner, its Navigate / Call / View buttons and the SOS button are all clear at once (a second SOS of the
    // same rider has a new alert id, so a new key).
    final emergencyKey = criticalTop && topSlot.subject != null ? topSlot.key : null;
    _emergencyTop = emergencyKey != null;
    if (emergencyKey != _lastEmergencyKey) {
      _lastEmergencyKey = emergencyKey;
      if (emergencyKey != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sheetKey.currentState?.collapse();
        });
      }
    }
    // v3.62 owner QA: with a critical card on top, "+N more" counts only OTHER emergencies (different riders /
    // assistance incidents); the non-critical cards wait (Alerts tab) until it is over.
    final extra = criticalTop
        ? slots.skip(1).where((s) => s.subject != null && s.subject != topSlot.subject).map((s) => s.subject).toSet().length
        : slots.length - 1;
    const dismissSec = NetworkConstants.mapAlertDismissSeconds;

    if (topSlot != null) {
      if (topSlot.key != _autoDismissKey || _autoDismissDurationSec != dismissSec) {
        final isPermanent = topSlot.key == 'MY_SOS' || topSlot.key == SafetyConstants.promptOverspeed || !topSlot.dismissible;
        _scheduleAutoDismiss(topSlot.key, dismissSec, dismissible: !isPermanent);
      }
    } else if (_autoDismissKey != null) {
      _cancelAutoDismiss();
    }
    // Why other riders' positions are old, and who has a possible incident (ladder words and chip).
    final offlinePlaces = <String, String>{};
    final possible = <String>{};
    if (timeline != null && timeline.groupId == convoy.groupId) {
      for (final r in convoy.riders.values) {
        if (r.userId == uid) continue;
        final off = timeline.openFor(r.userId, 'OFFLINE');
        if (off != null && off.placeName.isNotEmpty) offlinePlaces[r.userId] = off.placeName;
      }
    }
    for (final i in incidents) {
      if (i.kind == IncidentKind.possibleIncident) possible.add(i.subjectUserId);
    }

    final personalLimit = context.select<SettingsService?, int>((s) => s?.speedLimitWarningKmh ?? 0);
    // 3.55 fix: the lead's town limit near the start, the destination and planned stops shows here too.
    final groupHere = groupLimitAt(
      groupKmh: convoy.speedLimitKmh,
      townKmh: convoy.townLimitKmh,
      lat: me.lat,
      lng: me.lng,
      places: [
        if (convoy.startLat != null && convoy.startLng != null) (convoy.startLat!, convoy.startLng!),
        (convoy.destinationLat, convoy.destinationLng),
        for (final s in convoy.plannedStops) (s.lat, s.lng),
      ],
    );
    final speedLimit = effectiveSpeedLimit(groupKmh: groupHere, personalKmh: personalLimit);
    final showSpeed = speedLimit > 0 && me.speedKmh >= speedLimit - 10;
    // "Guardian on" in the ride-summary card: this phone's crash detection setting.
    final guardianOn = context.select<SettingsService?, bool>((s) => s?.crashDetection ?? true);

    final cockpit = Scaffold(
      backgroundColor: AppTheme.map,
      body: LayoutBuilder(builder: (context, box) {
        final h = box.maxHeight;
        final w = box.maxWidth;
        final side = w > h && w >= 560;
        final panelW = side ? (w * 0.45).clamp(320.0, 420.0).toDouble() : w;
        // The SOS button's real footprint: the 68 dp button inside its 14 dp pulse ring.
        const sosSize = 68.0 + 14.0;
        final safe = MediaQuery.paddingOf(context);
        final bottomInset = safe.bottom;
        final topInset = safe.top;
        final leftInset = safe.left;
        final rightInset = safe.right;
        final textScaler = MediaQuery.textScalerOf(context);
        // Room kept above the fully open sheet in portrait: the top bar and, under it, the SOS
        // button, so SOS rides on the sheet's edge without covering the sheet or leaving the screen.
        // Round 11 HUD: the destination pill and the turn card stay visible above the full sheet.
        final topBarReserve = textScaler.scale(200).clamp(200.0, 300.0).toDouble();
        final sheetMax = side
            ? 0.85
            : ((h - topInset - Space.s8 - topBarReserve - Space.s8 - sosSize - Space.s12) / h).clamp(0.5, 0.85).toDouble();
        // Zoom pair plus the map orientation (compass) button above it: 3 x 44 dp + 2 x 8.
        // Places button, orientation, zoom in, zoom out: 4 x 44 dp + 3 x 8.
        // 3.55 ride chat: the always-visible Chat button (56 dp + 8) on top in a group ride.
        final showChat = !convoy.isSoloRide && convoy.hasGroupFeatures;
        // Round 11 HUD: the 56 dp control column (zoom only when the screen is tall enough).
        final groupMap = !convoy.isSolo && convoy.riders.length > 1;
        final showZoom = side ? h >= 640 : h >= 860;
        // v3.64: turn-by-turn voice switch, and the Focus mode switch where the phone supports it.
        final quickToggles = <Widget>[const TurnVoiceToggleButton(), if (FocusModeService.instance.supported) const FocusModeToggleButton()];
        final zoomH = HudControlColumn.heightFor(group: groupMap, recenter: !_autoFollow, zoom: showZoom, extras: quickToggles.length) + (showChat ? RideChatButton.size + 8.0 : 0.0);
        _navSide = side;
        _navPanelW = panelW;
        _navTopReserve = topInset + topBarReserve;
        _syncNavInsets();
        double floatingOpacity() => side ? 1.0 : _floatingOpacity(_sheetExpansion.value);

        // The in-cockpit alert slot and its "+N more" line. v3.62 QA (S2): placed under the top bar when critical
        // (else where it was).
        List<Widget> alertBlock() => [
              AnimatedSwitcher(
                duration: Motion.screen,
                switchInCurve: Motion.curve,
                switchOutCurve: Motion.curve,
                child: topSlot == null
                    ? const SizedBox.shrink()
                    : KeyedSubtree(
                        key: ValueKey<String>(topSlot.key),
                        child: Padding(
                          padding: const EdgeInsets.only(top: Space.s8),
                          // v3.62 wave 7 (Ride_Alerts): SEPARATED / STOPPED in the new card, same words and taps.
                          child: topSlot.child ??
                              _packAlertV362(topSlot, convoy, me, uid) ??
                              RideAlert(
                                tier: topSlot.tier,
                                title: topSlot.title,
                                message: topSlot.message,
                                actionLabel: topSlot.actionLabel,
                                onAction: topSlot.onAction,
                                onDismiss: topSlot.onDismiss ??
                                    (topSlot.key != 'MY_SOS' ? () => _dismissAlert(topSlot.key) : null),
                              ),
                        ),
                      ),
              ),
              if (extra > 0)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsets.only(top: Space.s4),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 40),
                        backgroundColor: AppTheme.card,
                        foregroundColor: AppTheme.accentText,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: AppTheme.border, width: 2),
                        ),
                      ),
                      onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.alerts),
                      child: Text('+$extra more', maxLines: 1, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w600)),
                    ),
                  ),
                )
              else if (topSlot == null && _activeAlertCount > 0)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsets.only(top: Space.s4),
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 40),
                        backgroundColor: AppTheme.card,
                        foregroundColor: AppTheme.accentText,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: AppTheme.border, width: 2),
                        ),
                      ),
                      onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.alerts),
                      icon: const Icon(Icons.notifications_none_rounded, size: 16),
                      label: Text('$_activeAlertCount in ride alerts', style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
            ];

        // v3.62 QA (fix_portrait2.png: the control column covered the right end of "SOS: QA · Tap to locate"): a floating
        // card keeps the column's width (plus a gap) free on the column's side while the column reaches up beside it.
        // In portrait the map pill also keeps the SOS button's side free ([sosSide]) so on a narrow phone it never
        // reaches over the SOS button; when the two leave too little room the column steps aside during a critical
        // alert instead (see [_minPillW] in the column below).
        // v3.62 owner QA: in landscape the SOS button sits at the bottom-left of the map pane, under the HUD, so a card
        // that can reach down that far ([sosLandscape]) keeps the SOS button's width free on the left.
        // v3.62 QA5 (B19: "Background S..." cut short, the pill kept the column's width free while the column sat far
        // below it): the card keeps the column's width free only when the column reaches up beside the card itself
        // (its own top and bottom, measured after layout); until measured, as before (beside any of the top cards).
        Widget clearOfColumn(Widget child, {bool sosSide = false, bool sosLandscape = false}) => _SelfRect(
            builder: (_, self) => ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[_columnRect, _topCardsBottom]),
              builder: (_, c) {
                final col = _columnRect.value;
                final beside = col != null &&
                    (self == null ? col.top < _topCardsBottom.value : col.top < self.bottom + Space.s8 && col.bottom > self.top - Space.s8);
                final colGap = beside ? col.width + Space.s8 : 0.0;
                final colLeft = col != null && col.center.dx < w / 2;
                final room = (side ? w - panelW : w - leftInset) - rightInset - 2 * Space.s12;
                var sosGap = (sosSide && !side) || (sosLandscape && side) ? sosSize + Space.s8 : 0.0;
                // v3.62 owner QA: a card never gets narrower than a short pill (320 dp phone at x1.3 while the column
                // reaches up beside it); the SOS reserve gives way first, the column's room is kept.
                if (room - colGap - sosGap < _minPillW) sosGap = 0.0;
                final sosLeft = side || !controlsLeft;
                final left = (colLeft ? colGap : 0.0) + (sosLeft ? sosGap : 0.0);
                final right = (colLeft ? 0.0 : colGap) + (sosLeft ? 0.0 : sosGap);
                // Always a Padding, so the card keeps its state when the column comes and goes.
                return Padding(padding: EdgeInsets.only(left: left, right: right), child: c);
              },
              child: child,
            ));

        return Stack(
          children: [
            // 1. Full-screen map (hero layer)
            _map(convoy, service, me, uid, routePoints, colors, statuses, lowData, now,
                guidance: guidance, incidents: incidents),
            // Frame ticker for the navigation camera (draws nothing).
            NavCameraTicker(controller: _navCam),

            // 2. Draggable Ride Sheet (bottom sheet in portrait, left panel in landscape)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: panelW,
              // Landscape: the panel's right edge is not the screen edge, so no right cutout inset.
              child: AnimatedSlide(
                offset: _chromeHidden ? (side ? const Offset(-1, 0) : const Offset(0, 1)) : Offset.zero,
                duration: Motion.screen,
                curve: Motion.curve,
                child: IgnorePointer(
                ignoring: _chromeHidden,
                child: MediaQuery.removePadding(
                context: context,
                removeRight: side,
                child: RideSheet(
                key: _sheetKey,
                onTopChanged: (v) => _sheetTop.value = v,
                onTopSettled: (v) {
                  _sheetRestTop = v;
                  _syncNavInsets();
                },
                onExpansionChanged: (t) => _sheetExpansion.value = t,
                maxFraction: side ? sheetMax : _emergencySheetMax(sheetMax, h, sosSize),
                strictMax: !side && _emergencyTop && _criticalBottom.value > 0,
                minFraction: null, // Anchors sheet to exact bottom of hands-free VOX/PTT bar; cannot drag down further
                header: _sheetHeader(convoy, me, snap, stoppedFor, now,
                    controlsLeft: controlsLeft,
                    guardianOn: guardianOn,
                    meshPeersCount: service.p2pMeshPeerCount,
                    limitKmh: speedLimit,
                    connection: connection,
                    service: service,
                    uid: uid),
                body: _sheetBody(convoy, service, me, uid, snap, stoppedFor, colors, statuses, lead, now,
                    limitKmh: speedLimit,
                    offlinePlaces: offlinePlaces,
                    possibleIncident: possible,
                    fuelRangeKm: fuelRangeKm,
                    riddenKm: riddenKm,
                    weatherLine: weatherLine,
                    prefetcher: prefetcher),
                ),
              ),
                ),
              ),
            ),

            // 3. Disciplined Top HUD Column (Top Bar, Toasts, Alerts, Fuel Stack - strictly non-overlapping)
            // Bounded by the sheet's top edge and clipped there, so alerts never cover the open
            // sheet; only this Positioned follows the drag (the column is built once per frame).
            // Empty space inside stays click-through to the map.
            ListenableBuilder(
              listenable: _sheetMotion,
              builder: (_, hud) {
                final hudTop = topInset + Space.s8;
                // v3.62 QA6 (r67): with the sheet open the SOS button (riding on the sheet's edge) sat on the "How much
                // fuel" card. While the sheet is open and no critical alert shows, the cards end above the SOS button
                // (same place as its Positioned below). Collapsed, nothing changes (the cards keep their room). With a
                // critical alert the sheet's largest size already keeps SOS under the banner ([_emergencySheetMax]), and
                // the banner is never clipped for it.
                final sosClear = !side && !criticalTop && !_chromeHidden && _sheetExpansion.value > 0.02
                    ? _clampSafe(_sheetTop.value + Space.s12, bottomInset + Space.s12, h - sosSize - topInset - Space.s8) + sosSize + Space.s8
                    : 0.0;
                final hudBottom = side
                    ? bottomInset + Space.s8
                    : _clampSafe(math.max(_sheetTop.value + Space.s8, sosClear), 0, h - hudTop - 48);
                return Positioned(
                  top: hudTop,
                  left: (side ? panelW : leftInset) + Space.s12,
                  right: rightInset + Space.s12,
                  bottom: hudBottom,
                  // v3.62 QA6 SAFETY (r77): one tap on the map during an SOS hid the red emergency banner too. While a
                  // critical alert is on top (my SOS, another rider's SOS / crash, assistance) the top column never
                  // hides; only the non-critical chrome (sheet, control column, Orbit) does.
                  key: const Key('cockpit_hud_column'),
                  child: AnimatedOpacity(
                    opacity: hudHidden ? 0 : 1,
                    duration: Motion.screen,
                    child: IgnorePointer(
                      ignoring: hudHidden,
                      child: ClipRect(
                        clipper: const _HudBottomClipper(),
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: 0,
                          maxHeight: double.infinity,
                          child: hud,
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Round 11 HUD: back + destination pill, the turn card (road + limit sign without a
                  // route), the safety strip (one advisory at a time). Speed lives in the sheet.
                  // v3.61: one combined top bar (back, turn, destination, limit sign); owner 15 Nov 2026.
                  HudCombinedBar(
                    model: _hudTurnModel(convoy, snap),
                    title: _hudDestinationTitle(convoy, snap),
                    subtitle: _hudDestinationSubtitle(snap),
                    connection: connection,
                    onBack: widget.embedded ? null : () => Navigator.of(context).maybePop(),
                    onRouteOptions: () => _popup<void>('route_options', () => _openRouteOptions(convoy, me, snap)),
                    routeStatus: guidance?.statusLine ?? _guide.statusLine,
                    emergencyRoute: guidance?.statusLine != null,
                    onStopNavigation: guidance?.target == null ? null : guidance?.stop,
                    chips: [
                      if (SmartAirbagBridgeService().isConnected || SmartAirbagBridgeService().connectionState == AirbagConnectionState.connected)
                        const HudStatusChip(icon: Icons.shield_outlined, label: 'Airbag'),
                      // v3.63 privacy zones: near a saved place my position is not shared (never in an emergency).
                      if (service.myLocationHidden)
                        const HudStatusChip(key: Key('cockpit_pill_location_hidden'), icon: Icons.shield_moon_outlined, label: 'Location hidden'),
                      if (_bleRemote?.status == BleRemoteStatus.paired) const HudStatusChip(icon: Icons.radio_button_checked_rounded, label: 'Remote'),
                      if ((gps == GpsState.lowAccuracy || gps == GpsState.unavailable) && !me.isTunnelCoasting)
                        HudStatusChip(icon: Icons.gps_not_fixed_rounded, label: gps.label, warn: true),
                      if (isOfflineMode)
                        HudStatusChip(
                          key: const Key('cockpit_pill_offline_mode'),
                          icon: Icons.cloud_off_rounded,
                          label: 'Offline mode',
                          warn: true,
                          onTap: () => _popup<void>('offline', () => _showOfflineExplainer(context, convoy, service)),
                        ),
                      if (convoy.rideKind == RideKind.commute)
                        const HudStatusChip(
                          key: Key('cockpit_pill_commute'),
                          icon: Icons.commute_rounded,
                          label: 'Commute · Auto-ends on arrival',
                        ),
                      if (convoy.rideKind == RideKind.long)
                        HudStatusChip(
                          key: const Key('cockpit_pill_long_day'),
                          icon: Icons.today_rounded,
                          label: 'Day ${convoy.tripDay}${convoy.overnightHalt ? ' · Overnight halt' : ''}',
                        ),
                      if (convoy.rideKind == RideKind.long &&
                          (context.read<SafetyService?>()?.hudStats.movingMs ?? 0) >= RideKindPolicy.hydrationBreak.inMilliseconds)
                        HudStatusChip(
                          key: const Key('cockpit_pill_break_due'),
                          icon: Icons.local_cafe_rounded,
                          label: '90 min break check',
                          warn: true,
                          onTap: () => _showHudToast(
                            '90+ min moving — consider a stretch & water break.',
                            Icons.local_cafe_rounded,
                            AppTheme.warnText,
                          ),
                        ),
                    ],
                    limitSign: _roadCareSafety == null
                        ? null
                        : RepaintBoundary(
                            child: ValueListenableBuilder<RoadAheadView>(
                              valueListenable: _roadCareSafety!.roadCare.roadView,
                              builder: (_, v, _) => v.limit == null
                                  ? const SizedBox.shrink()
                                  : RoadLimitSign(
                                      limit: v.limit!,
                                      level: v.level,
                                      size: CockpitLayout.of(width: side ? w - panelW : w, height: h, textScale: textScaler.scale(1.0)).signSize,
                                      // "Wrong limit?" only while standing still (speak while moving, act when stopped).
                                      onTap: _advice.tapGate.canTap ? _openWrongLimit : null,
                                    ),
                            ),
                          ),
                  ),
                  // v3.62 QA (sos_landscape.png): where the top bar ends; the landscape control column stays below it.
                  _EdgeReporter(onEdge: (y) => _topBarBottom.value = y),
                  // v3.62 owner QA: the group row ("Group · 2 bikes") has a fixed place right under the top bar (it used to
                  // float between the alert cards).
                  Builder(
                    builder: (ctx) {
                      final rtSvc = ctx.watch<RideTogetherService?>();
                      if (rtSvc == null || !rtSvc.isEnabled) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: Space.s8),
                        child: RideTogetherGroupStrip(
                          riderCount: RideFacts.activeBikeCount(convoy.riders),
                          bikeCount: RideFacts.activeBikeCount(convoy.riders),
                          // v3.62 fix C: a one-seat or "Lone wolf" ride nobody joined says "Solo".
                          solo: LoneWolfRides.showSolo(soloRide: convoy.isSoloRide, groupId: convoy.groupId, bikes: RideFacts.activeBikeCount(convoy.riders)),
                          spread: rtSvc.spreadSummary,
                          activeMeetPoint: rtSvc.activeMeetPoint,
                          statusBanner: rtSvc.statusBanner,
                          onTap: () {
                            final mp = rtSvc.activeMeetPoint;
                            if (mp != null) {
                              _popup<void>(
                                'meet_board',
                                () => showMeetArrivalBoardSheet(
                                  context,
                                  meetPoint: mp,
                                  rows: rtSvc.arrivalRows,
                                  isLead: rtSvc.isLead,
                                  onConfirmRideOn: rtSvc.clearMeetPoint,
                                ),
                              );
                            } else if (rtSvc.spreadSummary != null) {
                              _popup<void>(
                                'group_spread',
                                () => showGroupSpreadSheet(
                                  context,
                                  summary: rtSvc.spreadSummary!,
                                ),
                              );
                            }
                          },
                        ),
                      );
                    },
                  ),
                  // v3.62 QA (S2): a critical alert right under the top bar, above every lower-priority card; the
                  // marker under it keeps the control column and the Orbit button off it.
                  if (criticalTop) ...[
                    // Landscape: the control column fills the map's right edge (placed with `right:`), so the
                    // critical card and its "+N more" keep the column's width plus a gap free on that side (v3.62 QA:
                    // its real width, which is wider when the chat bubble sits beside it).
                    ValueListenableBuilder<Rect?>(
                      valueListenable: _columnRect,
                      builder: (_, col, block) => Padding(
                        padding: EdgeInsets.only(right: side ? math.max(kHudGlove, col?.width ?? 0) + Space.s8 : 0),
                        child: block,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: alertBlock(),
                      ),
                    ),
                    _EdgeReporter(onEdge: (y) => _criticalBottom.value = y),
                  ],
                  HudSafetyStrip(view: _roadCareSafety?.roadCare.roadView),
                  // v3.62 owner QA: one clear alert stack. While a critical card (my SOS, another rider's SOS / crash,
                  // assistance) shows, the non-critical cards below wait; the permission warning stays as a one-line
                  // pill.
                  if (!criticalTop && boardRows != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: ArrivalBoardCard(
                        title: gather != null
                            ? (gather.name.isEmpty ? 'Meeting point' : 'Meet at ${gather.name}')
                            : (convoy.destinationName.isEmpty ? 'Destination' : convoy.destinationName),
                        badge: gather != null ? 'MEET UP' : 'DESTINATION',
                        rows: boardRows,
                        note: RideKindPolicy.boardNote(gather != null ? RideKind.meetup : RideKind.destination),
                        canStart: gather != null && lead,
                        delayMin: convoy.gatheringDelayMin,
                        onDelayGathering: gather != null && lead
                            ? (m) async {
                                final err = await service.delayGathering(m);
                                if (!mounted) return;
                                _showHudToast(
                                  err ?? 'Start shifted +$m min',
                                  err == null ? Icons.schedule_rounded : Icons.error_outline_rounded,
                                  err == null ? AppTheme.warnText : AppTheme.sos,
                                );
                              }
                            : null,
                        onParkHere: RideKindPolicy.supportsParkingPin(convoy.rideKind)
                            ? () => _openParkingNoteSheet(service, me)
                            : null,
                        onStart: gather == null
                            ? null
                            : () async {
                                final err = await service.startFromMeetingPoint();
                                if (!mounted) return;
                                _showHudToast(err ?? 'Riding together: group alerts are on', err == null ? Icons.groups_rounded : Icons.error_outline_rounded, err == null ? AppTheme.accentText : AppTheme.sos);
                              },
                        onNudge: (r) async {
                          final err = await service.nudgeArrivalRider(r.userId);
                          if (!mounted) return;
                          _showHudToast(
                            err ?? 'Nudged ${r.name}',
                            err == null ? Icons.notifications_active_rounded : Icons.error_outline_rounded,
                            err == null ? AppTheme.accentText : AppTheme.sos,
                          );
                        },
                      ),
                    )
                  else if (!criticalTop && gather != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: GatheringCard(
                        placeName: gather.name,
                        arrived: gatherArrived,
                        total: convoy.riders.length,
                        myDistanceM: gatherDistM,
                        canStart: lead,
                        delayMin: convoy.gatheringDelayMin,
                        onDelayGathering: lead
                            ? (m) async {
                                final err = await service.delayGathering(m);
                                if (!mounted) return;
                                _showHudToast(
                                  err ?? 'Start shifted +$m min',
                                  err == null ? Icons.schedule_rounded : Icons.error_outline_rounded,
                                  err == null ? AppTheme.warnText : AppTheme.sos,
                                );
                              }
                            : null,
                        onStart: () async {
                          final err = await service.startFromMeetingPoint();
                          if (!mounted) return;
                          _showHudToast(err ?? 'Ride started from the meeting point', err == null ? Icons.flag_rounded : Icons.error_outline_rounded, err == null ? AppTheme.accentText : AppTheme.sos);
                        },
                      ),
                    ),
                  if (!criticalTop &&
                      convoy.rideKind == RideKind.commute &&
                      service.commuteArrivalPlace != null &&
                      convoy.destinationLat != 0 &&
                      convoy.destinationLng != 0 &&
                      SavedPlaces.distanceM(me.lat, me.lng, convoy.destinationLat, convoy.destinationLng) <= SavedPlaces.hereM)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: DsCard(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(children: [
                          Icon(Icons.check_circle_rounded, color: AppTheme.success),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Reached ${service.commuteArrivalPlace}!',
                              style: AppText.body.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              final place = service.commuteArrivalPlace ?? '';
                              final phone = context.read<AuthService>().emergencyContact ?? '';
                              final name = context.read<AuthService>().currentUserName ?? '';
                              service.setCommuteArrivalPlace(null);
                              final body = Uri.encodeComponent(SmsText.arrivedSafely(name: name, place: place));
                              final uri = Uri.parse(phone.isNotEmpty ? 'sms:$phone?body=$body' : 'sms:?body=$body');
                              launchUrl(uri).ignore();
                            },
                            child: const Text('Text contact'),
                          ),
                          IconButton(
                            tooltip: 'Dismiss',
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () => service.setCommuteArrivalPlace(null),
                          ),
                        ]),
                      ),
                    ),
                  // v3.58: meet-up Phase 2 latecomer quick catch-up to moving Lead.
                  if (!criticalTop && convoy.rideKind == RideKind.meetup && convoy.gathering != null && !convoy.gathering!.active)
                    Builder(builder: (_) {
                      final leadRider = RideFacts.findLead(convoy);
                      if (leadRider == null || leadRider.userId == uid || !RideFacts.hasPosition(me) || !RideFacts.hasPosition(leadRider)) {
                        return const SizedBox.shrink();
                      }
                      final d = GeoMath.haversine(me.lat, me.lng, leadRider.lat, leadRider.lng);
                      if (d <= 600) return const SizedBox.shrink();
                      final first = StatusText.safetyNameOr(leadRider.name, 'the Lead');
                      return Padding(
                        padding: const EdgeInsets.only(top: Space.s8),
                        child: DsCard(
                          key: const Key('meetup_catchup_card'),
                          tinted: true,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          onTap: () => _guide.routeToGroup(lat: leadRider.lat, lng: leadRider.lng, name: 'Catch up to $first').ignore(),
                          child: Row(children: [
                            Icon(Icons.directions_rounded, color: AppTheme.brand),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Group started · Catch up to $first (${ArrivalBoard.distanceLabel(d)} ahead)',
                                style: AppText.label.copyWith(color: AppTheme.text, fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text('Route', style: AppText.label.copyWith(color: AppTheme.brand, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      );
                    }),
                  // v3.58: Ride Together pre-start roll call at the start point.
                  if (!criticalTop &&
                      gather == null &&
                      convoy.notStarted &&
                      convoy.rideKind == RideKind.together &&
                      !convoy.isSolo &&
                      convoy.startLat != null &&
                      convoy.startLng != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: DsCard(
                        key: const Key('together_roll_call_chip'),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(children: [
                          Icon(Icons.how_to_reg_rounded, size: 18, color: AppTheme.accentText),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Start roll call: ${convoy.riders.values.where((r) => RideFacts.hasPosition(r) && GeoMath.haversine(r.lat, r.lng, convoy.startLat!, convoy.startLng!) <= RideGathering.arrivedM).length}/${convoy.riders.length} ready · ${convoy.distanceThresholdMeters.round()} m pack',
                              style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  // v3.64 rider-started rides: planned / scheduled until the host taps Start ride (asks when riding).
                  if (!criticalTop && gather == null && convoy.notStarted)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: RideNotStartedCard(
                        convoy: convoy,
                        me: me,
                        canStart: lead,
                        onStart: () async {
                          final ok = await service.updateTripStatus('STARTED');
                          return ok ? null : (service.lastError ?? 'Could not start the ride. Try again.');
                        },
                      ),
                    ),
                  if (!criticalTop && pendingJoins.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: JoinRequestsCard(
                        pending: pendingJoins,
                        onDecide: (userId, approve) async {
                          final err = await service.decideJoinRequest(userId, approve);
                          if (err != null && mounted) _showHudToast(err, Icons.error_outline_rounded, AppTheme.sos);
                        },
                      ),
                    ),
                  // HUD Toast Banner (cleanly positioned under top bar, never covering it)
                  if (_hudToastMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s8),
                      child: Center(
                        child: CockpitHudToast(
                          message: _hudToastMessage!,
                          icon: _hudToastIcon ?? Icons.info_outline_rounded,
                          color: _hudToastColor,
                        ),
                      ),
                    ),
                  if (!criticalTop && me.isTunnelCoasting)
                    Container(
                      key: const Key('tunnel_mode_banner'),
                      margin: const EdgeInsets.only(top: Space.s8),
                      padding: const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s8),
                      decoration: BoxDecoration(
                        color: AppTheme.card.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.brand.withValues(alpha: 0.8), width: 1.5),
                        boxShadow: dsFloatingShadow(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('🚇', style: TextStyle(fontSize: 14)),
                          const SizedBox(width: Space.s8),
                          Flexible(
                            child: Text(
                              'Tunnel Mode · GPS lost',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.label.copyWith(
                                color: AppTheme.accentText,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // Public ride: road warnings ahead, requests to my ride, open chats, "Warn riders".
                  if (!criticalTop) const PublicRideHud(),
                  if (!criticalTop && connection != null && prefetcher != null)
                    CockpitDualStateBanner(
                      isOffline: true,
                      isPackActive: prefetcher.isRouteCached(convoy.routeLine),
                      peerCount: service.p2pMeshPeerCount,
                      margin: const EdgeInsets.only(top: Space.s8),
                    ),
                  // v3.62 QA (fix_portrait2.png): informational, so a one-line pill while a critical alert shows (the
                  // control column keeps its room) and after its first minute; the key keeps its state when the
                  // critical slot above it comes and goes.
                  KeyedSubtree(
                    key: const ValueKey('cockpit_permission_card'),
                    // v3.62 owner QA: always the one-line pill during a ride (tap to open); a critical alert folds it again.
                    child: clearOfColumn(sosLandscape: true, CockpitPermissionWarningBanner(
                      margin: const EdgeInsets.only(top: Space.s8),
                      compact: true,
                      autoCollapse: true,
                      alertOpen: criticalTop,
                    )),
                  ),
                  // Round 10 offline link: "Offline link: 5 riders, 2 hops", voice-message and chain-keeper notes.
                  if (!criticalTop) const OfflineLinkChip(margin: EdgeInsets.only(top: Space.s8)),
                  // Calm Alerts v3.58.2: slim 1-line top banners under the turn banner (never covering it).
                  if (!convoy.isSolo) ..._buildCalmTopBanners(convoy, uid, service),
                  // In-cockpit alert slot (a critical one sits under the top bar instead, v3.62 QA S2).
                  if (!criticalTop) ...alertBlock(),
                  // Minimal speed warning if near/over speed limit
                  if (showSpeed) ...[
                    const SizedBox(height: Space.s8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: MinimalSpeedAlert(speedKmh: me.speedKmh, limitKmh: speedLimit),
                    ),
                  ],
                  // Round 25: the fuel reroute question (route changes only on Go there) and
                  // "Filled up?" after a stop at a pump. Never shown during an alarm / SOS.
                  Builder(builder: (ctx) {
                    final safety = ctx.watch<SafetyService?>();
                    if (safety == null) return const SizedBox.shrink();
                    // "Go there" pressed on the notification: route now that the map is here.
                    final pending = safety.takePendingFuelRoute();
                    if (pending != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _routeToFuelCandidate(service, me, pending);
                      });
                    }
                    if (safety.emergencyOpen || criticalTop) return const SizedBox.shrink();
                    final offer = safety.fuelOffer;
                    if (offer != null) {
                      final groupLead = lead && convoy.riders.length > 1;
                      return Padding(
                        padding: const EdgeInsets.only(top: Space.s8),
                        child: FuelApprovalCard(
                          key: ValueKey('fuel-offer-${offer.station?.id}-${offer.need.name}'),
                          title: offer.title,
                          message: offer.message,
                          secondsLeft: safety.fuelOfferSecondsLeft,
                          urgent: offer.need == FuelNeed.critical,
                          onGo: () => _acceptFuelOffer(service, me),
                          onNotNow: safety.declineFuelOffer,
                          onTimeout: safety.declineFuelOffer,
                          onGroup: groupLead ? () => _acceptFuelOfferForGroup(service, me) : null,
                        ),
                      );
                    }
                    final ask = safety.refuelQuestion;
                    if (ask != null) {
                      return Padding(
                        padding: const EdgeInsets.only(top: Space.s8),
                        child: RefuelQuestionCard(
                          title: 'Filled up?',
                          message: 'You stopped at ${ask.name}.',
                          onAnswer: (filled) => safety.answerPrompt(SafetyConstants.promptRefuelCheck, primary: filled),
                          onSome: () => _refuelSome(safety),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  }),
                  // v3.62 QA: the one-tap fuel gauge question, inline (not a modal: the SOS button stays above it and
                  // takes touches). It waits while any SOS / crash alert is open, mine or another rider's.
                  if (_fuelAsk != null)
                    Builder(builder: (ctx) {
                      final safety = ctx.watch<SafetyService?>();
                      final ask = _fuelAsk!;
                      final show = FuelGaugeCard.mayShow(
                        myEmergencyOpen: (safety?.emergencyOpen ?? false) || SosHoldScreen.isOpen,
                        criticalAlert: criticalTop,
                        anyRiderSos: convoy.activeAlerts.any((a) => !a.resolved),
                      );
                      if (!show) return const SizedBox.shrink();
                      return clearOfColumn(sosLandscape: true, Padding(
                        padding: const EdgeInsets.only(top: Space.s8),
                        child: FuelGaugeCard(
                          ev: ask.ev,
                          title: ask.title,
                          onPick: (level) {
                            setState(() => _fuelAsk = null);
                            safety?.setFuelGauge(level);
                          },
                          // "Not now": not asked again for a while (SafetyService.skipFuelGauge). Waiting for an
                          // emergency to end never counts as "Not now".
                          onSkip: () {
                            setState(() => _fuelAsk = null);
                            safety?.skipFuelGauge();
                          },
                        ),
                      ));
                    }),
                  // Round 7: the road's limit sign and the bend chip sit at the start edge of the row
                  // whose end edge holds the action stack, so they share the row without overlapping
                  // and nothing below is pushed down. They repaint on their own (RepaintBoundary +
                  // their own listenable) and are empty during an emergency.
                  // v3.62 owner QA: hidden while a critical card shows: its "SOS: <name> · Tap to locate" pill repeated
                  // the banner, and its Fuel chip was cut by the sheet; both come back when the alert is over.
                  if (!criticalTop)
                  Stack(
                    children: [
                  // Disciplined right-side fuel & action stack (flows under top bar & alerts without
                  // collision); fades out with the other floating controls as the sheet opens.
                  ValueListenableBuilder<double>(
                    valueListenable: _sheetExpansion,
                    builder: (_, t, stack) => _fade(side ? 1.0 : _floatingOpacity(t), stack!),
                    child: Builder(
                    builder: (ctx) {
                      final safety = ctx.watch<SafetyService?>();
                      return clearOfColumn(sosSide: true, Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Padding(
                          padding: const EdgeInsets.only(top: Space.s8),
                          child: CockpitActionStack(
                            convoy: convoy,
                            me: me,
                            essentialsService: _essentials,
                            estimatedUsableKm: safety?.estimatedUsableKm,
                            fuelNotTracked: safety?.isRidingUntrackedBike ?? false,
                            isLead: lead,
                            fuelType: safety?.fuelEconomy.fuelType,
                            matchedFuelStops: safety?.fuelAhead?.stops,
                            isStationClosed: safety?.isStationClosed,
                            onAddStationStop: (station) async {
                              final distM = (station.routePositionM > (_essentials?.progressM ?? 0))
                                  ? (station.routePositionM - (_essentials?.progressM ?? 0))
                                  : station.accessDistanceM;
                              await _autoRouteToFuel(service, me, lat: station.lat, lng: station.lng,
                                  name: station.name.isEmpty ? 'Petrol pump' : station.name, distM: distM, stationId: station.placeId);
                            },
                            onAddGroupFuelStop: (station) => _confirmAndApplyGroupFuelStop(ctx, service, me, station),
                            onFocusLocation: (lat, lng) => _focus(lat, lng),
                            onOpenFuelSheet: () => _popup<void>('fuel', () => showFuelSheet(context)),
                            onOpenStopsSheet: () => _openStops(convoy),
                          ),
                        ),
                      ));
                    },
                    ),
                  ),
                      // Round 11 HUD: the round 7 limit sign is in the turn card and the bend in the
                      // safety strip (both at least as large there), so RoadAheadChips is not shown here.
                    ],
                  ),
                  // v3.60.0 review (P1): marks where the top cards (and the fuel / action stack) end, so the
                  // Orbit button stays below them.
                  _EdgeReporter(onEdge: (y) => _topCardsBottom.value = y),
                ],
              ),
            ),

            // 5-6. Round 11 HUD control column (right side, just above the sheet's top edge in
            // portrait, bottom corner of the map in landscape), fading out as the sheet opens.
            // Orientation, layers, night map, group view; Recenter when panned; zoom when there is room.
            ListenableBuilder(
              listenable: _sheetMotion,
              builder: (_, column) {
                final base = side ? bottomInset + Space.s16 : _sheetTop.value + Space.s12;
                final mirror = controlsLeft && !side;
                return Positioned(
                  right: mirror ? null : rightInset + Space.s12,
                  left: mirror ? leftInset + Space.s12 : null,
                  bottom: _clampSafe(base, bottomInset + Space.s12, h - zoomH - topInset - Space.s16),
                  child: _fade(_chromeHidden ? 0.0 : floatingOpacity(), column!),
                );
              },
              child: ListenableBuilder(
                listenable: Listenable.merge(<Listenable>[_navCam, _topCardsBottom, _sheetTop, _criticalBottom, _topBarBottom]),
                builder: (context, _) {
                  // v3.60.0 review (P2, D-2: the column ran up into the Fuel chip on small phones): the column
                  // must end below the top cards. Short of room it first leaves out the quick toggles (also in
                  // quick settings), then puts the chat button beside the column instead of on top.
                  final colBottom = _clampSafe(side ? bottomInset + Space.s16 : _sheetTop.value + Space.s12, bottomInset + Space.s12, h - zoomH - topInset - Space.s16);
                  // v3.62 QA (sos_landscape.png: the chat bubble sat ~3 dp over the top bar): in landscape the column ends
                  // below the top bar (the cards there sit beside it).
                  final cards = side ? _topBarBottom.value : _topCardsBottom.value;
                  final room = cards > 0 ? h - colBottom - (cards + Space.s8) : double.infinity;
                  final withoutExtras = zoomH - (quickToggles.isEmpty ? 0 : HudControlColumn.heightFor(group: groupMap, recenter: false, zoom: false, extras: quickToggles.length) - HudControlColumn.heightFor(group: groupMap, recenter: false, zoom: false));
                  final chatH = showChat ? RideChatButton.size + 8.0 : 0.0;
                  final fit = CockpitColumnFit.choose(
                    room: room,
                    full: zoomH,
                    withoutExtras: withoutExtras,
                    chatH: chatH,
                  );
                  final chat = showChat ? RideChatButton(unread: service.unreadChat(convoy.groupId), onTap: () => _openChat(convoy, me)) : null;
                  final column = HudControlColumn(
                  leading: fit == CockpitColumnFit.chatBeside ? null : chat,
                  extras: fit == CockpitColumnFit.full ? quickToggles : const <Widget>[],
                  headingUp: _navCam.courseUp,
                  onToggleOrientation: _navCam.toggleOrientation,
                  following: _autoFollow,
                  onRecenter: () => _setAutoFollow(true),
                  onLayers: switch (_placesFor(lowData)) {
                    final places? => () => _popup<void>('places', () => showPlacesSheet(
                          context,
                          places,
                          usableKm: context.read<SafetyService?>()?.estimatedUsableKm,
                          marginKm: context.read<SettingsService?>()?.fuelProfile.marginKm ?? 0,
                          riderStopsSwitch: true, // 3.56: "Where riders stop" on the ride map (off by default)
                        )),
                    _ => null,
                  },
                  night: !AppTheme.isLight,
                  onToggleNight: _toggleNightMap,
                  onFitGroup: groupMap ? () => _fitGroup(convoy) : null,
                  showZoom: showZoom,
                  onZoomIn: () {
                    // Following: shift the speed zoom instead of fighting the camera.
                    if (_autoFollow) {
                      _navCam.nudgeZoom(1.0);
                      return;
                    }
                    try {
                      _mapController.move(_mapController.camera.center, (_mapController.camera.zoom + 1.0).clamp(3.0, 19.0));
                    } catch (_) {}
                  },
                  onZoomOut: () {
                    if (_autoFollow) {
                      _navCam.nudgeZoom(-1.0);
                      return;
                    }
                    try {
                      _mapController.move(_mapController.camera.center, (_mapController.camera.zoom - 1.0).clamp(3.0, 19.0));
                    } catch (_) {}
                  },
                  );
                  final mirror = controlsLeft && !side;
                  final beside = fit == CockpitColumnFit.chatBeside && chat != null;
                  final Widget built = !beside
                      ? column
                      : Row(
                          key: const ValueKey('cockpit_chat_beside'),
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: mirror ? [column, const SizedBox(width: Space.s8), chat] : [chat, const SizedBox(width: Space.s8), column],
                        );
                  // v3.62 QA (S2, s2_after_dialog.png): even the smallest fit can still reach up into the top cards. It
                  // never covers a critical alert (my SOS, another rider's SOS / crash): short of room the column steps
                  // aside (faded, no touches; the map still pans and pinch-zooms) until the alert is gone. Landscape
                  // keeps the alert beside the column instead (the critical slot's right inset).
                  // v3.62 QA: during a critical alert in portrait the top cards under the alert (the map pill "SOS: QA ·
                  // Tap to locate", the permission pill) move aside for the column; when the map pill would be left
                  // narrower than [_minPillW] between the SOS button and the column, the column steps aside instead.
                  final beside0 = fit == CockpitColumnFit.chatBeside && chat != null;
                  final pillRoom = w - leftInset - rightInset - 2 * Space.s12 - (sosSize + Space.s8) - ((beside0 ? kHudGlove * 2 + Space.s8 : kHudGlove) + Space.s8);
                  final critical = side || _criticalBottom.value <= 0
                      ? 0.0
                      : (pillRoom < _minPillW ? math.max(_criticalBottom.value, _topCardsBottom.value) : _criticalBottom.value);
                  final colH = switch (fit) {
                    CockpitColumnFit.full => zoomH,
                    CockpitColumnFit.noExtras => withoutExtras,
                    CockpitColumnFit.chatBeside => beside ? (withoutExtras - chatH).clamp(RideChatButton.size, double.infinity).toDouble() : withoutExtras,
                  };
                  if (critical > 0 && h - colBottom - colH < critical + Space.s8) {
                    _publishColumnRect(null);
                    return IgnorePointer(
                      key: const ValueKey('cockpit_column_yields_to_alert'),
                      child: ExcludeSemantics(child: Opacity(opacity: 0, child: built)),
                    );
                  }
                  // v3.62 QA: where the column is drawn, so floating cards on its side keep clear of it.
                  if (_chromeHidden) {
                    _publishColumnRect(null);
                  } else {
                    final colW = beside ? kHudGlove * 2 + Space.s8 : kHudGlove;
                    final left = mirror ? leftInset + Space.s12 : w - rightInset - Space.s12 - colW;
                    _publishColumnRect(Rect.fromLTWH(left, h - colBottom - colH, colW, colH));
                  }
                  return built;
                },
              ),
            ),

            // 7. Hold-to-SOS Button: always on top of the map and always tappable. In portrait it
            // rides just above the sheet's top edge; the sheet's largest size leaves room for it
            // under the top bar, so it never covers the sheet's content or leaves the screen.
            ValueListenableBuilder<double>(
              valueListenable: _sheetTop,
              builder: (_, top, sos) {
                // v3.60: SOS never hides; with the controls hidden it sits in the bottom corner of the map.
                final mirror = controlsLeft && !side;
                if (_chromeHidden) {
                  if (mirror) return Positioned(right: rightInset + Space.s12, bottom: bottomInset + Space.s12, child: sos!);
                  return Positioned(left: (side ? 0 : leftInset) + Space.s12, bottom: bottomInset + Space.s12, child: sos!);
                }
                if (side) {
                  return Positioned(
                    left: panelW + Space.s12,
                    bottom: bottomInset + Space.s12,
                    child: sos!,
                  );
                }
                return Positioned(
                  left: mirror ? null : leftInset + Space.s12,
                  right: mirror ? rightInset + Space.s12 : null,
                  bottom: _clampSafe(top + Space.s12, bottomInset + Space.s12, h - sosSize - topInset - Space.s8),
                  child: sos!,
                );
              },
              child: RideSosButton(onTriggered: () => _triggerSos(service, auth)),
            ),

            // 8. Draggable CoRoute Orbit Control FAB & In-Cockpit Quick Access HUD Popup (hidden in map-only view)
            if (!_chromeHidden) CorouteOrbitControl(
              sheetHeight: side ? null : _sheetTop,
              sheetExpansion: side ? null : _sheetExpansion,
              // Keeps the Orbit button clear of SOS (left) and the zoom / recenter stack (right).
              sheetClearance: Space.s12 + zoomH + Space.s8,
              // v3.62 QA (S2): in landscape the button keeps below a critical alert (it fades when there is no room).
              topCardsBottom: side ? _criticalBottom : _topCardsBottom,
              leftInset: side ? panelW : leftInset,
              // A solo ride (Community host) shows no Intercom or Group tiles.
              isSolo: convoy.isSoloRide,
              onIntercomTap: () async {
                final intercom = context.read<IntercomService?>();
                if (intercom != null) {
                  final on = await intercom.toggleMic();
                  if (!mounted) return;
                  if (on) {
                    _showHudToast('Voice mic: ON', Icons.mic_rounded, AppTheme.accentText);
                  } else {
                    _showHudToast('Voice mic: OFF', Icons.mic_off_rounded, AppTheme.sos);
                  }
                }
              },
              // Never a one-tap send: the hold screen asks for the 1.5 s hold first.
              onSosTap: () {
                if (!SosHoldScreen.isOpen) _openSosHold(service, auth);
              },
              onGroupTap: () => _popup<void>('group', () => showGroupSettings(context, convoyId: widget.convoyId)),
              onFuelTap: () => _popup<void>('fuel', () => showFuelSheet(context)),
              onRouteTap: _openEssentials,
              onGuardianTap: () {
                _popup<void>('guardian', () => showGuardianSheet(context, groupId: convoy.groupId));
              },
              onMoreTap: () {
                final settings = context.read<SettingsService?>();
                final intercom = context.read<IntercomService?>();
                _popup<void>('quick_settings', () => GloveQuickSettingsModal.show(
                  context,
                  settingsService: settings,
                  intercomService: intercom,
                  keepScreenOn: _keepScreenOn,
                  onToggleKeepScreenOn: _toggleKeepScreenOn,
                  groupId: convoy.groupId,
                  onOpenGuardian: () {
                    _popup<void>('guardian', () => showGuardianSheet(context, groupId: convoy.groupId));
                  },
                  onOpenFuel: () => _popup<void>('fuel', () => showFuelSheet(context)),
                  onLaunchOfflineNav: () => _launchOfflineNav(convoy, me, snap),
                  onSettingToggled: (name, isEnabled) => _showHudToast(
                    '$name: ${isEnabled ? "ON" : "OFF"}',
                    Icons.tune_rounded,
                    isEnabled ? AppTheme.accentText : AppTheme.muted,
                  ),
                ));
              },
            ),
            // 9. v3.58.2 Calm Alerts compact riding cards in the bottom quarter above speed bar (bypasses RideTapGate).
            // Voice Commands compact cards share the same slot ONLY when no Calm card is showing.
            if (!_aodOn)
              ..._buildBottomCardOverlay(
                convoy: convoy,
                me: me,
                uid: uid,
                service: service,
                safety: context.read<SafetyService?>(),
                voiceCommands: context.watch<VoiceCommandService?>(),
                nowMs: now,
                side: side,
                panelW: panelW,
                leftInset: leftInset,
                rightInset: rightInset,
                bottomInset: bottomInset,
                topInset: topInset,
                height: h,
              ),
          ],
        );
      }),
    );
    // Always the same tree shape, so the map and the sheet keep their state when the Ride AOD comes and goes.
    // Under the AOD the cockpit is not painted and its animations pause (less GPU work, a cooler phone).
    return Stack(
      fit: StackFit.expand,
      children: [
        TickerMode(enabled: !_aodOn, child: Offstage(offstage: _aodOn, child: cockpit)),
        if (_aodOn) Positioned.fill(child: _aodView(convoy, me, uid, snap, service, now, speedLimit)),
      ],
    );
  }

  /// The Ride AOD content: speed, next turn, the leader (or the group), time, battery and the SOS hint.
  Widget _aodView(ConvoyModel convoy, RiderModel me, String uid, RideSnapshot snap, ConvoyService service, int now, int limitKmh) {
    NextTurn? turn;
    try {
      final line = _guide.active;
      final along = line?.matched?.alongM;
      final steps = _guide.activeRoute?.steps ?? const [];
      if (line != null && along != null) turn = NextTurn.compute(steps: steps, line: line, alongM: along);
    } catch (_) {
      turn = null;
    }
    double? leaderM;
    double? leaderRel;
    String? group;
    if (!convoy.isSolo) {
      final lead = RideFacts.findLead(convoy);
      if (lead != null && lead.userId != uid && RideFacts.hasPosition(lead) && RideFacts.hasPosition(me)) {
        leaderM = GeoMath.haversine(me.lat, me.lng, lead.lat, lead.lng);
        final heading = LiveCockpitMapScreen.myHeading(me, null);
        leaderRel = GeoMath.bearing(me.lat, me.lng, lead.lat, lead.lng) - heading;
      }
      final riding = RideFacts.ridingCount(convoy.riders.values, nowMs: now);
      group = '$riding of ${convoy.riders.length} riding';
    }
    var battery = -1;
    var charging = false;
    try {
      battery = service.currentBatteryLevel;
      charging = service.isCharging;
    } catch (_) {}
    return RideAodView(
      speedKmh: me.speedKmh,
      limitKmh: limitKmh, // round 9: a limit changed mid-ride shows on the Ride AOD too
      turn: turn,
      leaderDistanceM: leaderM,
      leaderRelativeBearing: leaderRel,
      groupLine: group,
      batteryPercent: battery,
      charging: charging,
      onHoldSos: () {
        final auth = _auth;
        if (auth != null && !SosHoldScreen.isOpen) _openSosHold(service, auth);
      },
      onWake: () {
        _lastTouchMs = DateTime.now().millisecondsSinceEpoch;
        _syncWakelock();
      },
    );
  }

  Widget _ended(BuildContext context) {
    // 3.55: the place review question after the ride (places I stayed at and did not rate in the
    // cockpit; at most 2, skippable; admin switches placeReviews and reviewPrompt).
    final places = context.read<PlaceReviewService?>();
    final placesOn = context.featureOn('placeReviews') && context.featureOn('reviewPrompt');
    final ended = EmptyState(
      icon: Icons.flag_rounded,
      title: 'Ride ended',
      message: 'The ride is saved in your trips.',
      primaryLabel: widget.embedded ? null : 'Back',
      onPrimary: widget.embedded ? null : () => Navigator.of(context).maybePop(),
    );
    return Scaffold(
      backgroundColor: AppTheme.map,
      body: SafeArea(
        child: places == null || !placesOn
            ? ended
            : Column(children: [
                Expanded(child: ended),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: AfterRidePlaceReviews(service: places, enabled: placesOn),
                  ),
                ),
              ]),
      ),
    );
  }

  // ------------------------------------------------------------------ round 11 ride HUD

  /// Destination pill title: the next stop, the destination, or the ride's name.
  String _hudDestinationTitle(ConvoyModel convoy, RideSnapshot snap) {
    final next = snap.nextStop;
    if (next != null) return next.name.isEmpty ? StopKind.fromCategory(next.category).label : next.name;
    if (RideFacts.hasDestination(convoy)) return convoy.destinationName.isEmpty ? 'Destination' : convoy.destinationName;
    return convoy.name;
  }

  /// "12 km · 9:03 pm" (next stop or destination), null without a destination.
  String? _hudDestinationSubtitle(RideSnapshot snap) {
    final d = snap.nextStop != null ? snap.nextStopM : snap.remainingM;
    final parts = <String>[
      if (snap.nextStop != null) 'Next stop',
      if (d != null) formatDistanceRounded(d),
      if (snap.nextStop == null && snap.eta != null) _eta(snap.eta),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The turn card: the next turns on the line I follow (with the "then" line), a "follow the
  /// route" card when the route has no step ahead, or the road I am on without a route.
  HudTurnModel _hudTurnModel(ConvoyModel convoy, RideSnapshot snap) {
    final line = _guide.active;
    try {
      final along = line?.matched?.alongM;
      final steps = _guide.activeRoute?.steps ?? const [];
      if (line != null && along != null) {
        final turns = NextTurn.computeAhead(steps: steps, line: line, alongM: along, count: 2);
        if (turns.isNotEmpty) return HudTurnModel.fromTurns(turns);
      }
    } catch (_) {}
    final road = _guide.currentRoadName;
    if (line != null) {
      final next = snap.nextStop;
      final d = next != null ? snap.nextStopM : snap.remainingM;
      final where = next != null ? (next.name.isEmpty ? 'Next stop' : next.name) : (convoy.destinationName.isEmpty ? 'Destination' : convoy.destinationName);
      return HudTurnModel.follow(
        title: (road == null || road.trim().isEmpty) ? 'Follow the route' : 'Continue on ${road.trim()}',
        subtitle: d == null ? where : '$where in ${formatDistanceRounded(d)}',
      );
    }
    return HudTurnModel.free(
      title: HudTurnText.freeRideTitle(road),
      subtitle: convoy.isSoloRide ? 'Solo · no route' : 'No route · riding free',
    );
  }

  /// Destination pill: change destination, add a stop, share ETA, hand off to a navigation app.
  /// A sheet like any other: the locked-cockpit guard asks for the unlock first.
  Future<void> _openRouteOptions(ConvoyModel convoy, RiderModel me, RideSnapshot snap) {
    final lead = context.read<ConvoyService>().canEditRoute;
    final hasDest = RideFacts.hasDestination(convoy);
    return showAppSheet<void>(
      context,
      title: 'Route',
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        if (lead)
          ListTile(
            minTileHeight: 56,
            leading: const Icon(Icons.edit_location_alt_outlined),
            title: const Text('Change destination or stops'),
            subtitle: const Text('The whole group gets the new route'),
            onTap: () {
              Navigator.pop(ctx);
              _openStops(convoy);
            },
          ),
        ListTile(
          minTileHeight: 56,
          leading: const Icon(Icons.add_location_alt_outlined),
          title: const Text('Add a stop for me'),
          subtitle: const Text('Fuel, food and places along the way'),
          onTap: () {
            Navigator.pop(ctx);
            _openEssentials();
          },
        ),
        if (hasDest)
          ListTile(
            minTileHeight: 56,
            leading: const Icon(Icons.share_outlined),
            title: const Text('Share my ETA'),
            subtitle: _etaShareSubtitle(snap) == null ? null : Text(_etaShareSubtitle(snap)!),
            onTap: () {
              Navigator.pop(ctx);
              _shareEta(convoy, snap.remainingM, snap.eta);
            },
          ),
        if (hasDest || snap.nextStop != null)
          ListTile(
            minTileHeight: 56,
            leading: const Icon(Icons.navigation_outlined),
            title: const Text('Open in navigation app'),
            onTap: () {
              Navigator.pop(ctx);
              _launchOfflineNav(convoy, me, snap);
            },
          ),
        if (!lead && !hasDest)
          const ListTile(
            leading: Icon(Icons.info_outline_rounded),
            title: Text('No route on this ride'),
            subtitle: Text('The lead can set a destination'),
          ),
      ]),
    );
  }

  /// Night map from the control column: the dark ride palette and the soft dark tiles
  /// (the same override the battery saver uses).
  void _toggleNightMap() {
    final theme = _theme;
    final on = theme?.rideDarkOverride ?? false;
    _nightManual = !on;
    _syncRideDark();
    if (_nightManual != on) {
      _showHudToast(_nightManual ? 'Night map on' : 'Night map off', Icons.dark_mode_outlined, AppTheme.accentText);
    }
  }

  /// "Show all riders": the camera fits every rider with a position, clear of the HUD and sheet.
  void _fitGroup(ConvoyModel convoy) {
    final pts = <LatLng>[
      for (final r in convoy.riders.values)
        if (RideFacts.hasPosition(r)) LatLng(r.lat, r.lng),
    ];
    if (pts.length < 2) {
      _showHudToast('No other riders on the map yet', Icons.groups_outlined, AppTheme.accentText);
      return;
    }
    _setAutoFollow(false);
    try {
      final top = _navTopReserve + 160;
      final bottom = _navSide ? 24.0 : _sheetTop.value + 24;
      _mapController.fitCamera(CameraFit.coordinates(
        coordinates: pts,
        padding: EdgeInsets.fromLTRB(_navSide ? _navPanelW + 32 : 32, top, 88, bottom),
        maxZoom: 16,
      ));
    } catch (_) {}
  }

  /// Group pill text from the ladder (lead ahead / last behind / falling behind).
  (String, bool) _hudGroupPill(ConvoyModel convoy, RiderModel me, RideSnapshot snap, String? connection, int now) {
    if (convoy.isSolo || convoy.riders.length <= 1) return (HudGroupPill.text(riders: 1, solo: true, connection: connection), connection != null);
    double? leadAhead;
    double? lastBehind;
    final behind = <String>[];
    for (final r in snap.ladder) {
      if (r.tooFarBehind && !r.isMe) behind.add(r.rider.name);
      final f = r.fromMeM;
      if (f == null || r.isMe) continue;
      if (f > 0 && (leadAhead == null || f > leadAhead)) leadAhead = f;
      if (f < 0 && (lastBehind == null || -f > lastBehind)) lastBehind = -f;
    }
    final iAmLead = leadAhead == null && lastBehind != null;
    final text = HudGroupPill.text(
      riders: convoy.riders.length,
      riding: RideFacts.ridingCount(convoy.riders.values, nowMs: now),
      leadAheadM: leadAhead,
      lastBehindM: lastBehind,
      iAmLead: iAmLead,
      fallingBehind: behind,
      connection: connection,
    );
    return (text, HudGroupPill.warn(fallingBehind: behind, connection: connection));
  }

  String _eta(Duration? eta) {
    if (eta == null) return '-';
    final at = DateTime.now().add(eta);
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
  }

  /// Round 11 HUD collapsed sheet: speed dial with the limit ring, ETA, km left, hold-to-end;
  /// the group pill; the talk bar (group rides); the stopped details when standing still.
  Widget _sheetHeader(ConvoyModel convoy, RiderModel me, RideSnapshot snap, Duration? stoppedFor, int now,
      {bool guardianOn = true,
      bool controlsLeft = false,
      int meshPeersCount = 0,
      double bottomInset = 0.0,
      int limitKmh = 0,
      String? connection,
      ConvoyService? service,
      String uid = ''}) {
    void toggle() => _sheetKey.currentState?.toggle();
    final next = snap.nextStop;
    final (leftValue, leftUnit) = metricDistance(snap.remainingM);
    final (pillText, pillWarn) = _hudGroupPill(convoy, me, snap, connection, now);
    final hasDest = RideFacts.hasDestination(convoy);
    final rideStats = hasDest ? null : context.read<SafetyService?>()?.hudStats;
    return Padding(
      // Same side inset as the sheet body ([RideSheet.hPad]) so the stats, the talk bar and the
      // expanded content share one edge. The sheet itself adds the navigation bar inset.
      padding: EdgeInsets.fromLTRB(RideSheet.hPad, 0.0, RideSheet.hPad, Space.s8 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // v3.61 short sheet (owner, 15 Nov 2026): one row with speed, ETA, km left, riders and the
          // talk button (hold / hands-free / private) on the rider's side. End and leave stay in the
          // open sheet (RideLifecycleBar). The group pill shows only when something needs a look.
          HudCollapsedRow(
            speedKmh: me.speedKmh,
            limitKmh: limitKmh,
            hasFix: RideFacts.hasPosition(me),
            dialSize: 64,
            // No destination: moving time and km ridden (the ride's own numbers) instead of ETA / left.
            eta: hasDest ? (snap.eta == null ? '-' : _eta(snap.eta)) : HudFormat.clock(rideStats?.movingMs ?? 0),
            etaLabel: hasDest ? 'ETA' : 'Moving',
            leftValue: hasDest ? leftValue : HudFormat.km(rideStats?.distanceM ?? 0),
            leftUnit: hasDest ? leftUnit : 'km',
            leftLabel: hasDest ? 'Left' : 'Ridden',
            groupValue: convoy.isSolo || convoy.riders.length <= 1 ? null : '${RideFacts.ridingCount(convoy.riders.values, nowMs: now)}',
            groupWarn: pillWarn,
            onTap: toggle,
            controlsLeft: controlsLeft,
            talk: convoy.hasGroupFeatures && RideKindPolicy.showsIntercom(convoy.rideKind) ? CockpitTalkButton(convoy: convoy, me: me) : null,
          ),
          if (pillWarn) ...[
            const SizedBox(height: Space.s8),
            HudGroupPillView(text: pillText, warn: pillWarn, solo: convoy.isSolo, onTap: toggle),
          ],
          if (stoppedFor != null) ...[
            const SizedBox(height: Space.s8),
            StoppedDetails(
              stoppedFor: stoppedFor,
              place: RideFacts.hasPosition(me) ? '${me.lat.toStringAsFixed(5)}, ${me.lng.toStringAsFixed(5)}' : '',
              nearby: RideFacts.nearbyCount(convoy, me.userId),
              nearbyRadiusM: RideFacts.nearbyRadiusM,
              nextM: next != null ? snap.nextStopM : snap.remainingM,
              nextLabel: next != null ? 'Next stop' : 'Destination',
              reason: riderReasonText(me),
              onTellWhy: () => _popup<void>('status', () => RiderStatusSheet.show(context, userId: me.userId)),
              onTap: toggle,
              isSolo: convoy.isSoloRide,
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _sheetBody(
    ConvoyModel convoy,
    ConvoyService service,
    RiderModel me,
    String uid,
    RideSnapshot snap,
    Duration? stoppedFor,
    Map<String, Color> colors,
    Map<String, RiderStatus> statuses,
    bool lead,
    int now, {
    Map<String, String> offlinePlaces = const {},
    Set<String> possibleIncident = const {},
    int fuelRangeKm = 0,
    int riddenKm = 0,
    String? weatherLine,
    TilePrefetcher? prefetcher,
    int limitKmh = 0,
  }) {
    final paused = convoy.tripStatus == 'PAUSED';
    final (leftValue, leftUnit) = metricDistance(snap.remainingM);
    final safetyForStats = context.read<SafetyService?>();
    final bandEdges = SpeedBandProfile.forVehicle(me.vehicleKind);
    final chatQueued = service.outbox.where((o) => o.type == 'CHAT' && o.groupId == convoy.groupId).length;
    final hasDest = RideFacts.hasDestination(convoy);
    // "Dark in 40 min" during the last hour of daylight (null after dark or without a position).
    final darkLine = RideFacts.hasPosition(me) ? DarkCheck.rideLine(now: DateTime.fromMillisecondsSinceEpoch(now), lat: me.lat, lng: me.lng) : null;
    // Round 11 HUD half sheet: the stats repaint on their own (hudStatsRevision), never the cockpit.
    Widget stats(Widget Function(RideStatsAccumulator s) build) {
      final svc = safetyForStats;
      if (svc == null) return build(RideStatsAccumulator());
      return ValueListenableBuilder<int>(valueListenable: svc.hudStatsRevision, builder: (_, _, _) => build(svc.hudStats));
    }

    return [
      // 0. Round 11 HUD (half sheet): arc speedometer with the effective limit, ETA / left / max,
      // ride so far, distance by speed, over the limit.
      stats((s) => HudArcSpeedometer(
            key: const Key('hud_arc_speedometer'),
            speedKmh: me.speedKmh,
            limitKmh: limitKmh,
            peakKmh: s.peakKmh,
            hasFix: RideFacts.hasPosition(me),
          )),
      const SizedBox(height: Space.s8),
      stats((s) => HudEtaRow(eta: snap.eta == null ? '-' : _eta(snap.eta), leftValue: leftValue, leftUnit: leftUnit, maxKmh: s.peakKmh)),
      const SizedBox(height: Space.s16),
      stats((s) => HudRideSoFar(stats: s)),
      const SizedBox(height: Space.s12),
      stats((s) => HudSpeedBands(stats: s, edgesKmh: bandEdges, currentKmh: me.speedKmh)),
      const SizedBox(height: Space.s12),
      stats((s) => HudOverLimit(stats: s)),
      const SizedBox(height: Space.s24),

      // 1. Compact Ride Summary
      Semantics(
        header: true,
        child: Text(convoy.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
      ),
      if (paused)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Group ride paused', style: AppText.label.copyWith(color: StatusColors.warning, fontWeight: FontWeight.bold)),
        ),
      if (weatherLine != null) SheetLine(icon: Icons.umbrella_rounded, text: weatherLine),
      if (darkLine != null) SheetLine(icon: Icons.nights_stay_rounded, text: darkLine),
      if (stoppedFor != null)
        RidingMetrics(
          remainingM: snap.remainingM,
          eta: _eta(snap.eta),
          riding: RideFacts.ridingCount(convoy.riders.values, nowMs: now),
          total: convoy.riders.length,
          spreadM: snap.spreadM,
        ),
      const SizedBox(height: Space.s12),

      // 2. Glove Quick Actions Grid (Essential in-ride controls, >=56dp targets)
      Builder(
        builder: (ctx) {
          final safety = ctx.watch<SafetyService?>();
          final estimate = safety?.estimatedUsableKm;
          final expectedCat = safety?.fuelEconomy.fuelType == BikeFuelType.ev ? 'EV' : 'FUEL';
          final nearestFuel = _essentials?.upcoming.where((e) => e.category == expectedCat).firstOrNull;
          final rawAheadM = nearestFuel?.aheadM(_essentials?.progressM ?? 0);
          final fuelAheadM = nearestFuel != null
              ? ((rawAheadM != null && rawAheadM > 0)
                  ? rawAheadM
                  : (me.lat != 0 && me.lng != 0 ? GeoMath.haversine(me.lat, me.lng, nearestFuel.lat, nearestFuel.lng) : null))
              : null;
          // "CHECK" when the sensors are missing or crash detection is off (tap opens the phone check).
          final crashOn = ctx.select<SettingsService?, bool>((s) => s?.crashDetection ?? true);
          final isSafetyHealthy = crashOn && !(safety?.isSensorUnavailable ?? false);
          // Prefer the next station that sells this bike's fuel, from the map places on the phone.
          final ahead = safety?.fuelAhead?.stops;
          final matchedFuel = ahead?.where((s) => s.confirmed).firstOrNull ?? ahead?.firstOrNull;

          return GloveQuickActionGrid(
            convoy: convoy,
            me: me,
            onOpenIntercom: () => _popup<void>('intercom', () => IntercomOptions.show(context)),
            onOpenStops: () => _openStops(convoy),
            onTellWhy: () => _popup<void>('status', () => RiderStatusSheet.show(context, userId: me.userId)),
            stopReasonText: riderReasonText(me),
            // v3.64 (A1/A5/A6): unknown level -> the one-tap gauge; otherwise the nearby fuel sheet.
            onOpenFuel: () => safety != null && safety.needsFuelGaugeAvailable && safety.fuelEstimateConfidence == FuelConfidence.unknown
                // v3.62 QA: the inline gauge card (never a modal over the SOS button).
                ? setState(() => _fuelAsk = (title: null, ev: safety.fuelAhead?.type == BikeFuelType.ev))
                : _openNearbyFuelSheet(service, me),
            estimatedUsableKm: estimate,
            fuelLabel: fuelTileLabel(safety, ev: safety?.fuelAhead?.type == BikeFuelType.ev),
            nearestFuelName: matchedFuel?.poi.displayName ?? nearestFuel?.name,
            nearestFuelAheadM: matchedFuel != null ? matchedFuel.distanceKm * 1000 : fuelAheadM,
            onOpenMessages: () => _openChat(convoy, me),
            chatQueued: chatQueued,
            // "Safety health" opens the phone check (permissions, battery, alerts, sensors), not Settings.
            onOpenSafetyStatus: () => _popup<void>('safety', () => PreRidePhoneCheckScreen.open(context)),
            isSafetyHealthy: isSafetyHealthy,
            isSolo: convoy.isSolo,
            groupFeatures: convoy.hasGroupFeatures,
            showIntercom: RideKindPolicy.showsIntercom(convoy.rideKind),
          );
        },
      ),
      const SizedBox(height: Space.s12),

      // 3. Convoy Status & Compact Roster
      if (!convoy.isSolo) ...[
        RollCallCard(convoy: convoy, nowMs: now), // 3.55 start and arrival roll call
        CompactConvoyRoster(
          convoy: convoy,
          me: me,
          spreadM: snap.spreadM,
          colors: colors,
          statuses: statuses,
          nowMs: now,
          onTapRider: _openRider,
          onOpenManageRiders: () => _popup<void>('riders', () => RiderManagementSheet.show(
            context,
            convoy: convoy,
            me: me,
            onShareInvite: () => _shareInvite(convoy),
            onCopyCode: () => _copyCode(convoy),
          )),
          isLead: lead,
        ),
        const OfflineLinkCapabilityLine(), // Round 10: "4 of 6 phones support long range"
        const SizedBox(height: Space.s12),
      ],

      // Round 11 HUD (full sheet): the group in ride order: distance / time to me, role, status,
      // falling behind, battery, call (calls ask for the unlock while locked).
      if (!convoy.isSolo && snap.ladder.length > 1) ...[
        // v3.62 wave 7 (Ride_Pack): the pack head; the rows below are the same rows.
        if (_v362)
          RidePackHeadV362(riders: convoy.riders.length)
        else
          HudSectionTitle('Group', trailing: Text('${convoy.riders.length} riders', style: AppText.caption)),
        for (final rung in snap.ladder)
          if (!rung.isMe)
            HudRiderRow(
              key: ValueKey<String>('hud_rider_${rung.rider.userId}'),
              name: rung.rider.name,
              color: colors[rung.rider.userId] ?? AppTheme.primary,
              // v3.64 profiles everywhere: the rider's picture inside their map colour (red ring on an SOS); the row
              // still opens the rider card (call, talk, profile), so the picture itself is not a second tap target.
              leading: rung.rider.isGuest
                  ? null
                  : GroupRiderAvatar(
                      groupId: convoy.groupId, userId: rung.rider.userId, name: rung.rider.name, size: 32, tappable: false,
                      ringColor: statuses[rung.rider.userId] == RiderStatus.emergency ? AppTheme.sos : (colors[rung.rider.userId] ?? AppTheme.primary)),
              // v3.63: a rider in a browser (no app) shows a "Browser" badge.
              role: RideKindPolicy.showsGroupRoles(convoy.rideKind)
                  ? (RideFacts.findLead(convoy)?.userId == rung.rider.userId ? 'Lead' : (rung.rider.isSweeper ? 'Sweep' : (rung.rider.isGuest ? 'Browser' : null)))
                  : (rung.rider.isGuest ? 'Browser' : null),
              distanceText: HudGroupPill.riderGap(rung.fromMeM,
                  speedKmh: (rung.fromMeM ?? 0) > 0 ? me.speedKmh : rung.rider.speedKmh),
              // v3.63 privacy zones: a rider near a saved place has no shared position (never in an emergency).
              statusText: rung.tooFarBehind ? 'Falling behind' : (rung.rider.zoneHidden && statuses[rung.rider.userId] != RiderStatus.emergency ? 'Location hidden near a saved place' : statuses[rung.rider.userId]?.label),
              warn: rung.tooFarBehind || statuses[rung.rider.userId] == RiderStatus.emergency,
              battery: rung.rider.lastSeenEpochMs > 0 ? rung.rider.batteryLevel : null,
              onTap: () => _openRider(rung.rider),
              onCall: rung.rider.phone.trim().isEmpty
                  ? null
                  : () => LockedCockpit.run(context, CockpitAction.dialContact,
                      () => launchUrl(Uri(scheme: 'tel', path: rung.rider.phone.trim()))).ignore(),
            ),
        const SizedBox(height: Space.s12),
      ],

      // Round 11 HUD (full sheet): speed over the ride.
      stats((s) => HudTripChart(trace: s.speedTrace, stepMs: s.traceStep, limitKmh: limitKmh)),
      const SizedBox(height: Space.s12),

      // 4. Grouped Secondary Management
      SecondaryManagementGroup(
        convoy: convoy,
        isLead: lead,
        onOpenManageRiders: () => _popup<void>('riders', () => RiderManagementSheet.show(
          context,
          convoy: convoy,
          me: me,
          onShareInvite: () => _shareInvite(convoy),
          onCopyCode: () => _copyCode(convoy),
        )),
        onOpenAudioSettings: () => _popup<void>('intercom', () => IntercomOptions.show(context)),
        onOpenGroupSettings: () => _popup<void>('group', () => showGroupSettings(context, convoyId: convoy.groupId)),
        onOpenGuardian: () => _popup<void>('guardian', () => showGuardianSheet(context, groupId: convoy.groupId)),
        onOpenSafetyStatus: () => _popup<void>('safety', () => PreRidePhoneCheckScreen.open(context)),
        onOpenSettings: () => _popup<void>('settings', () => SettingsScreen.open(context)),
        onShareEta: hasDest ? () => _shareEta(convoy, snap.remainingM, snap.eta) : null,
        etaSubtitle: _etaShareSubtitle(snap),
        isSolo: convoy.isSolo,
        groupFeatures: convoy.hasGroupFeatures,
        showIntercom: RideKindPolicy.showsIntercom(convoy.rideKind),
      ),
      const SizedBox(height: Space.s8),
      // v3.63 trip planning lite: shared expenses of this ride (group rides; records only) and weather at the stops.
      if (!convoy.isSolo)
        DsListRow(
          key: const Key('sheet_expenses'),
          icon: Icons.receipt_long_rounded,
          label: 'Ride expenses',
          value: 'Split fuel, food, tolls',
          onTap: () => _popup<void>('expenses', () => ExpensesScreen.open(context, groupId: convoy.groupId, rideName: convoy.name)),
          divider: false,
        ),
      const RouteWeatherRideCard(), // v3.64 route weather ahead + gear advice for the group (#53)
      const StopWeatherList(),
      const SizedBox(height: Space.s16),

      if (RideKindPolicy.supportsOvernightHalt(convoy.rideKind) && lead) ...[
        OutlinedButton.icon(
          key: const Key('long_overnight_halt'),
          onPressed: () async {
            final next = !convoy.overnightHalt;
            final err = await service.toggleOvernightHalt(next);
            if (!mounted) return;
            _showHudToast(
              err ?? (next ? 'Overnight halt active — Day ${convoy.tripDay} paused' : 'Day ${convoy.tripDay + 1} resumed'),
              next ? Icons.nights_stay_rounded : Icons.wb_sunny_rounded,
              err == null ? AppTheme.accentText : AppTheme.sos,
            );
          },
          icon: Icon(convoy.overnightHalt ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded),
          label: Text(convoy.overnightHalt ? 'Resume Day ${convoy.tripDay + 1}' : 'Overnight halt (End Day ${convoy.tripDay})'),
        ),
        const SizedBox(height: Space.s12),
      ],

      // 5. Ride Lifecycle Controls
      RideLifecycleBar(
        isLead: lead,
        canEnd: service.canEndTrip,
        isPaused: paused,
        notStarted: convoy.notStarted,
        onTogglePause: () => service.updateTripState(paused || convoy.notStarted ? 'STARTED' : 'PAUSED'),
        onEndRide: () => _endRide(service),
        onLeaveRide: () => _leaveRide(service, uid),
      ),
    ];
  }

  /// "42 km left, about 4:35 PM" under "Share my ETA" (null when nothing is known yet).
  String? _etaShareSubtitle(RideSnapshot snap) {
    final left = snap.remainingM;
    final eta = snap.eta;
    final parts = <String>[
      if (left != null) '${formatDistanceRounded(left)} left',
      if (eta != null) 'about ${_eta(eta)}',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }

  Future<void> _openParkingNoteSheet(ConvoyService service, RiderModel me) async {
    final existing = service.activeConvoy?.parkingNotes[me.userId]?.note ?? '';
    final ctrl = TextEditingController(text: existing);
    const presets = ['Main gate', 'Basement B1', 'Street side', 'Food court side'];
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppTheme.card,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (ctx) => Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.viewInsetsOf(ctx).bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text("Share where you're parked", style: AppText.title.copyWith(fontSize: 18)),
              const SizedBox(height: 6),
              Text('Visible to riders arriving at the same place.', style: AppText.caption),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in presets)
                    ActionChip(
                      label: Text(p),
                      onPressed: () {
                        ctrl.text = p;
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('parking_note_field'),
                controller: ctrl,
                maxLength: 80,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Parking note', hintText: 'e.g. Gate 2 pillar B4', counterText: ''),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('parking_note_save'),
                onPressed: () async {
                  final note = ctrl.text.trim();
                  Navigator.of(ctx).pop();
                  final err = await service.postParkingNote(
                    note,
                    lat: me.lat != 0 ? me.lat : null,
                    lng: me.lng != 0 ? me.lng : null,
                  );
                  if (!mounted) return;
                  _showHudToast(
                    err ?? (note.isEmpty ? 'Parking note cleared' : 'Parking spot shared: $note'),
                    err == null ? Icons.local_parking_rounded : Icons.error_outline_rounded,
                    err == null ? AppTheme.accentText : AppTheme.sos,
                  );
                },
                icon: const Icon(Icons.local_parking_rounded),
                label: const Text('Save spot'),
              ),
            ],
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  void _openStops(ConvoyModel convoy) {
    _popup<void>('stops', () => showAppSheet<void>(
      context,
      title: 'Route and stops',
      isScrollControlled: true,
      builder: (ctx) => Consumer<ConvoyService>(
        builder: (_, svc, _) => RouteStopsPanel(convoy: svc.allConvoys[convoy.groupId] ?? convoy),
      ),
    ));
  }

  void _launchOfflineNav(ConvoyModel convoy, RiderModel me, RideSnapshot snap) {
    final next = snap.nextStop;
    final hasDest = RideFacts.hasDestination(convoy);

    final double destLat;
    final double destLng;
    final String label;

    if (next != null) {
      destLat = next.lat;
      destLng = next.lng;
      label = next.name.isEmpty ? 'Next stop' : next.name;
    } else if (hasDest) {
      destLat = convoy.destinationLat;
      destLng = convoy.destinationLng;
      label = convoy.destinationName.isEmpty ? 'Destination' : convoy.destinationName;
    } else {
      _showHudToast('No destination set for offline routing', Icons.navigation_outlined, AppTheme.warnText);
      return;
    }

    _showHudToast('Navigating to $label', Icons.navigation_rounded, AppTheme.accentText);
    // 3.55 hand-off to Google Maps / Mappls (Settings > Navigation app). The ride, intercom and
    // safety keep running in the background; the ride notification brings the rider back.
    navigateTo(
      destLat,
      destLng,
      label: label,
      startLat: RideFacts.hasPosition(me) ? me.lat : null,
      startLng: RideFacts.hasPosition(me) ? me.lng : null,
      twoWheeler: NavHandoff.isTwoWheeler(me.vehicleKind),
    ).then((ok) {
      if (!ok && mounted) _showHudToast('No navigation app found', Icons.navigation_outlined, AppTheme.warnText);
    });
  }

  Future<void> _showOfflineExplainer(BuildContext context, ConvoyModel convoy, ConvoyService service) {
    // v3.62 wave 7 (Ride_Offline): the same lines, word for word, in the new layout.
    if (rideV362OnNow(context)) {
      return showAppSheet<void>(
        context,
        isScrollControlled: true,
        builder: (ctx) => OfflineExplainerV362(
          title: 'Offline group status',
          sub: 'No internet. Your ride is kept on the phone.',
          stillTitle: 'STILL WORKING',
          still: const [
            'Speed, tunnel mode and offline maps',
            'Last known spots of your group',
            'Crash alerts and handlebar remote',
            'Messages and stop reasons: sent once when signal returns',
            'SOS: calls and texts work with phone signal',
          ],
          laterTitle: 'BACK WHEN SIGNAL RETURNS',
          later: const [
            'Live voice intercom',
            'Live spots of other riders',
            'New stops for the group (sent when signal returns)',
            'Ending the ride for the group (saved on the phone, sent later)',
          ],
          doneLabel: 'Understood',
          peers: service.p2pMeshPeerCount,
          onDone: () => Navigator.pop(ctx),
        ),
      );
    }
    return showAppSheet<void>(
      context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(Space.s16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.warnTint,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.warnBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 14, color: AppTheme.warnText),
                        const SizedBox(width: 4),
                        Text('OFFLINE MODE', style: AppText.overline.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const Spacer(),
                  IconButton(tooltip: 'Close', 
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: Space.s12),
              Text(
                // v3.60.0 review: sentence case and plain words in this sheet (no 'outbox', 'cloud push', 'sync').
                'Offline group status',
                style: AppText.title.copyWith(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: Space.s4),
              Text(
                'No internet. Your ride is kept on the phone.',
                style: AppText.caption.copyWith(color: AppTheme.text2, height: 1.3),
              ),
              const SizedBox(height: Space.s16),
              Text('STILL WORKING', style: AppText.overline.copyWith(color: AppTheme.accentText)),
              const SizedBox(height: Space.s8),
              _offlineBullet(Icons.check_circle_rounded, AppTheme.accentText, 'Speed, tunnel mode and offline maps'),
              _offlineBullet(Icons.check_circle_rounded, AppTheme.accentText, 'Last known spots of your group'),
              _offlineBullet(Icons.check_circle_rounded, AppTheme.accentText, 'Crash alerts and handlebar remote'),
              _offlineBullet(Icons.check_circle_rounded, AppTheme.accentText, 'Messages and stop reasons: sent once when signal returns'),
              _offlineBullet(Icons.check_circle_rounded, AppTheme.accentText, 'SOS: calls and texts work with phone signal'),
              const SizedBox(height: Space.s16),
              Text('BACK WHEN SIGNAL RETURNS', style: AppText.overline.copyWith(color: AppTheme.warnText)),
              const SizedBox(height: Space.s8),
              _offlineBullet(Icons.remove_circle_outline_rounded, AppTheme.warnText, 'Live voice intercom'),
              _offlineBullet(Icons.remove_circle_outline_rounded, AppTheme.warnText, 'Live spots of other riders'),
              _offlineBullet(Icons.remove_circle_outline_rounded, AppTheme.warnText, 'New stops for the group (sent when signal returns)'),
              _offlineBullet(Icons.remove_circle_outline_rounded, AppTheme.warnText, 'Ending the ride for the group (saved on the phone, sent later)'),
              const SizedBox(height: Space.s16),
              DsButton(
                label: 'Understood',
                onPressed: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _offlineBullet(IconData icon, Color color, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: Space.s8),
          Expanded(
            child: Text(text, style: AppText.caption.copyWith(color: AppTheme.accentText, height: 1.3)),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------- map

  Widget _map(
    ConvoyModel convoy,
    ConvoyService service,
    RiderModel me,
    String uid,
    List<LatLng> routePoints,
    Map<String, Color> colors,
    Map<String, RiderStatus> statuses,
    bool lowData,
    int now, {
    EmergencyGuidance? guidance,
    List<IncidentView> incidents = const [],
  }) {
    final navLine = [for (final (lat, lng) in guidance?.remainingLine ?? const <(double, double)>[]) LatLng(lat, lng)];
    // v3.64 B3: the bike plan once per build (it was worked out twice, once per rider layer).
    final bikes = _bikePlan(convoy, uid);
    return RepaintBoundary(
      child: FlutterMap(
        mapController: _mapController,
      options: MapOptions(
          minZoom: 3.0,
          maxZoom: 19.0,
          cameraConstraint: const CameraConstraint.containLatitude(),
        initialCenter: _initialCenter(me, convoy),
        initialZoom: (me.lat != 0 || me.lng != 0) ? 15.5 : 12,
        onPositionChanged: (pos, hasGesture) {
          _navCam.onCameraChanged(pos);
          // Any pan / pinch / twist by the rider pauses following; RECENTER resumes it.
          if (hasGesture && _autoFollow) _setAutoFollow(false);
        },
        onTap: (_, _) {
          if (_selectedRiderId != null) {
            setState(() => _selectedRiderId = null);
            return;
          }
          // v3.60: one tap hides every control, the next brings them back.
          _setChromeHidden(!_chromeHidden);
        },
        // Long-press anywhere: the lead sets a meeting point or adds a stop there, anyone else suggests a stop.
        onLongPress: (_, point) => _onLongPress(service, point),
      ),
      children: [
        // Tiles saved on the phone first (3.16 route map prefetch), then the network.
        // Data saver: no extra ring of tiles around the screen.
        // v3.64 B3: one tile layer (and one tile provider) while nothing it depends on changed; a new provider on
        // every rebuild made the tile layer reset its provider 1-2 times a second.
        _layerMemo.of('tiles', [lowData, AppTheme.isLight, TileCache.instance], () => appTileLayer(panBuffer: lowData ? 0 : 1)),
        // v3.64 ridden track: where I have been this ride, from my own fixes (thin, under the route).
        if (_trailFor(convoy.groupId) case final trail when trail.isNotEmpty)
          _layerMemo.of('trail', [trail, AppTheme.textSecondary], () => PolylineLayer(polylines: [
            for (final piece in trail)
              Polyline(points: piece, strokeWidth: 4, color: AppTheme.textSecondary.withOpacity(0.55)),
          ])),
        if (routePoints.length >= 2)
          _layerMemo.of('route', [
            routePoints, // identity-stable until the route or its trimmed part changes (_routeFor / _activeLine)
            _routeProvisional,
            _routeProvisional || (!_guide.hasPersonalRoute && (convoy.route?.approximate ?? false)),
            AppTheme.brand,
          ], () => PolylineLayer(polylines: [
            Polyline(
              points: routePoints,
              strokeWidth: _routeProvisional ? 4 : 6,
              // v3.64: a dashed guide while the real route is still on its way.
              pattern: _routeProvisional ? StrokePattern.dashed(segments: const [14, 10]) : const StrokePattern.solid(),
              color: _routeProvisional || (!_guide.hasPersonalRoute && (convoy.route?.approximate ?? false))
                  ? AppTheme.brand.withOpacity(0.5)
                  : AppTheme.brand.withOpacity(0.9),
            ),
          ])),
        // Map places: icons from zoom 12, names from zoom 14, decluttered, nearest first.
        if (_placesFor(lowData) case final places?)
          MapPlacesLayer(
            service: places,
            riderLat: RideFacts.hasPosition(me) ? me.lat : null,
            riderLng: RideFacts.hasPosition(me) ? me.lng : null,
            routeLine: (_guide.active?.isUsable ?? false) ? _guide.active!.points : convoy.routeLine,
            groupFuelStops: [
              for (final s in convoy.plannedStops)
                if (s.category == 'FUEL') (lat: s.lat, lng: s.lng, name: s.name),
            ],
          ),
        // 3.56 (round 6): "Where riders stop" on the ride map: off by default, switched on in the
        // "Places on map" sheet, never while an alert is open (the map belongs to the emergency).
        ValueListenableBuilder<bool>(
          valueListenable: RiderStopsLivePref.on,
          builder: (context, on, _) => MarkerLayer(
            rotate: true,
            markers: RiderStopsLivePref.show(switchedOn: on, alertOpen: convoy.activeAlerts.isNotEmpty) && SafetyService.hasInstance
                ? riderStopMarkers(SafetyService.instance.intel.learnedStops)
                : const <Marker>[],
          ),
        ),
        // v3.64 route weather (#53): small badges (icon + temperature) ahead on the route; hidden during an alert.
        RouteWeatherBadgeLayer(hidden: convoy.activeAlerts.isNotEmpty),
        if (_essentials != null && convoy.activeAlerts.isEmpty)
          // The next essentials on the route: medium discs with the category icon (3.55; were a small tag).
          _layerMemo.of('essentials', [
            // by value: the service hands out a fresh list each time
            _essentials!.upcoming.take(3).map((p) => '${p.lat},${p.lng},${p.name},${p.category}').join('|'),
            AppTheme.brand,
          ], () =>
          MarkerLayer(rotate: true, markers: [for (final p in _essentials!.upcoming.take(3)) Marker(
            point: LatLng(p.lat, p.lng), width: 44, height: 44,
            child: Tooltip(
              message: '${p.name}, ${essentialCategories[p.category] ?? 'place'} on your route',
              child: Semantics(
                button: true,
                label: '${p.name}, ${essentialCategories[p.category] ?? 'place'} on your route',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openEssentials,
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppTheme.brand,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [BoxShadow(color: AppScrims.shadow25, blurRadius: 4, offset: Offset(0, 1))],
                      ),
                      child: Icon(essentialIcon(p.category), size: 21, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          )])),
        // The way to an emergency I navigate to (red), above the group route.
        if (navLine.length >= 2)
          PolylineLayer(polylines: [
            Polyline(points: navLine, strokeWidth: 5, color: StatusColors.critical.withOpacity(0.85)),
          ]),
        _layerMemo.of('stops', [
          convoy.plannedStops,
          convoy.suggestedStops,
          _guide.personalFuelStop,
          RideFacts.hasDestination(convoy),
          convoy.destinationLat,
          convoy.destinationLng,
          convoy.destinationName,
          AppTheme.warnText,
          AppTheme.card,
          AppTheme.text,
          StatusColors.warning,
          StatusColors.critical,
          StatusColors.success,
        ], () => MarkerLayer(rotate: true, markers: [
          for (final s in convoy.plannedStops) _stopMarker(s),
          // My own fuel stop (3.55): marked from the moment I asked for it, until I reach or pass it.
          if (_guide.personalFuelStop != null)
            Marker(
              key: const ValueKey('personal_fuel_stop'),
              point: LatLng(_guide.personalFuelStop!.lat, _guide.personalFuelStop!.lng),
              width: 44,
              height: 44,
              child: Semantics(
                label: 'My fuel stop: ${_guide.personalFuelStop!.name}',
                child: Container(
                  decoration: BoxDecoration(
                    color: AppTheme.warnText,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [BoxShadow(color: AppScrims.shadow33, blurRadius: 5, offset: Offset(0, 2))],
                  ),
                  child: const Icon(Icons.local_gas_station_rounded, size: 22, color: Colors.white),
                ),
              ),
            ),
          for (final s in convoy.suggestedStops)
            Marker(
              point: LatLng(s.lat, s.lng),
              width: 32,
              height: 32,
              child: Semantics(
                label: 'Suggested stop, ${s.name}',
                child: Icon(Icons.add_location_rounded, color: StatusColors.warning, size: 28),
              ),
            ),
          if (RideFacts.hasDestination(convoy))
            Marker(
              point: LatLng(convoy.destinationLat, convoy.destinationLng),
              width: 40,
              height: 40,
              child: Semantics(
                label: 'Destination, ${convoy.destinationName}',
                child: Icon(Icons.sports_score_rounded, color: StatusColors.critical, size: 32),
              ),
            ),
        ])),
        // Other riders glide between their updates (far ones simplified in a big group)...
        SmoothMarkerLayer(
          markers: [
            // 3.55: one marker per bike; a seated pillion rides on their rider's marker.
            for (final e in bikes.values)
              if (e.markerId != uid) _riderMarker(convoy.riders[e.markerId]!, uid, colors, statuses, now, bike: e, showRoleChip: RideKindPolicy.showsGroupRoles(convoy.rideKind)),
          ],
          focus: _navCam.pose.value?.point ?? ((me.lat != 0 || me.lng != 0) ? LatLng(me.lat, me.lng) : null),
          clusterColor: AppTheme.brand,
          onClusterTap: (center, _) => _zoomToCluster(center),
        ),
        // ...and I am drawn on top, exactly where the navigation camera puts me.
        SmoothMarkerLayer(
          markers: [
            for (final e in bikes.values)
              if (e.markerId == uid) _riderMarker(convoy.riders[e.markerId]!, uid, colors, statuses, now, bike: e, showRoleChip: RideKindPolicy.showsGroupRoles(convoy.rideKind)),
          ],
          driverId: uid,
          driverPose: _navCam.pose,
        ),
        // Public rides nearby, road warnings ahead, a chat partner's shared location (below the safety markers).
        PublicRideMarkerLayer(onTapRide: (r) => _popup<void>('public_ride', () => showPublicRideSheet(context, r))),
        MarkerLayer(rotate: true, markers: _safetyMarkers(convoy, service, me, now, guidance: guidance, incidents: incidents)),
      ],
    ),
  );
}

  /// One rider for the smooth marker layers: the full marker (or the ghost
  /// when their signal dropped), a heading arrow while moving, and a small dot
  /// for when they are far away in a big group.
  /// 3.55 bike markers: which riders get a marker and who sits on which bike (pillions merged
  /// while the admin switch `pillionSeat` is on).
  Map<String, BikeMarkerEntry> _bikePlan(ConvoyModel convoy, String uid) => BikeMarkerPlan.of(
        convoy.riders,
        myUserId: uid,
        hasPosition: RideFacts.hasPosition,
        mergePillions: context.featureOn('pillionSeat'),
      );

  SmoothMarker _riderMarker(RiderModel r, String uid, Map<String, Color> colors, Map<String, RiderStatus> statuses, int now, {BikeMarkerEntry? bike, bool showRoleChip = true}) {
    final isMe = isMeRider(r, uid);
    if (!isMe) _ensureRiderPhotos(widget.convoyId);
    // The bike's look comes from its rider (on the pillion's own phone the pair sits at my position).
    final bikeRider = bike?.bikeRider ?? r;
    final pillion = bike?.pillion;
    final ghost = !isMe && GhostRiderMarker.isDropped(r, now);
    final status = statuses[r.userId] ?? RiderStatus.offline;
    final color = colors[r.userId];
    final selected = _selectedRiderId == r.userId;
    final moving = !ghost && !status.isStale && r.speedKmh >= 5.0;
    return SmoothMarker(
      id: r.userId,
      point: LatLng(r.lat, r.lng),
      // 3.56: the 3D bike itself points the way (no separate arrow); stopped bikes keep their heading.
      heading: _headingHold.update(r.userId, r.heading, moving || isMe ? r.speedKmh : 0),
      showHeading: false,
      headingRadius: isMe ? 31.0 : 25.0,
      headingColor: isMe ? AppTheme.brand : (color ?? AppTheme.brand),
      width: 144,
      height: 140,
      pinned: isMe || selected || ghost || r.role == 'LEAD' || r.statusReason.isNotEmpty,
      child: ghost
          ? GhostRiderMarker(
              rider: r,
              nowMs: now,
              isMe: false,
              onTap: () => _openRider(r),
            )
          : RiderMapMarker(
              rider: r,
              isMe: isMe,
              color: color,
              status: status,
              selected: selected,
              nowMs: now,
              bikeRider: bikeRider,
              pillion: pillion,
              onTap: () => _openRider(bikeRider),
              photoUrl: isMe ? null : _riderPhotos[bikeRider.userId],
              showRoleChip: showRoleChip,
            ),
      compactSize: 36,
      compact: (isMe || ghost)
          ? null
          : CompactBikeDot(
              vehicleKind: bikeRider.vehicleKind,
              vehicleColor: bikeRider.vehicleColor,
              color: color ?? AppTheme.brand,
              twoUp: pillion != null,
              semanticsLabel: '${bikeRider.name}${pillion == null ? '' : ' with pillion ${pillion.name}'}, ${riderMapSpeedLabel(r, status: status, nowMs: now)}',
              onTap: () => _openRider(bikeRider),
            ),
    );
  }

  /// Small safety markers: accidents reported ahead (amber), the point of an
  /// emergency (red, the last known position, never dropped while open), and
  /// a nearby responder while on the way (green). Never other groups' riders.
  List<Marker> _safetyMarkers(
    ConvoyModel convoy,
    ConvoyService service,
    RiderModel me,
    int now, {
    EmergencyGuidance? guidance,
    List<IncidentView> incidents = const [],
  }) {
    final out = <Marker>[];
    final myPos = RideFacts.hasPosition(me);
    final views = guidance?.hazards;
    if (views != null) {
      for (final v in views) {
        out.add(Marker(
          point: LatLng(v.hazard.lat, v.hazard.lng),
          width: HazardMarker.width,
          height: HazardMarker.height,
          child: HazardMarker(label: v.label, level: v.hazard.level),
        ));
      }
    } else {
      for (final h in service.hazards) {
        final d = h.aheadM ?? (myPos ? GeoMath.haversine(me.lat, me.lng, h.lat, h.lng) : null);
        out.add(Marker(
          point: LatLng(h.lat, h.lng),
          width: HazardMarker.width,
          height: HazardMarker.height,
          child: HazardMarker(label: hazardMarkerLabel(d), level: h.level),
        ));
      }
    }
    // FEAT-02: Map markers for collective road hazards
    for (final rh in service.roadHazards) {
      final d = myPos ? GeoMath.haversine(me.lat, me.lng, rh.lat, rh.lng) : null;
      // 3.55: saved reports along the route are drawn only near me (the map stays readable).
      if (rh.fromHistory && (d == null || d > 5000)) continue;
      out.add(Marker(
        point: LatLng(rh.lat, rh.lng),
        width: HazardMarker.width,
        height: HazardMarker.height,
        child: HazardMarker(
          // 3.55: "Pothole · 300 m", "Speed breaker", "Rough road".
          label: '${rh.classification.label}${d == null ? '' : ' · ${formatDistanceRounded(d)}'}',
          level: HazardLevel.active,
        ),
      ));
    }
    // My group's open emergencies: the point where it is, unless the rider's own marker is already there.
    for (final i in incidents) {
      if (i.isMe || !i.isAlert || !i.hasPosition) continue;
      final r = convoy.riders[i.subjectUserId];
      final drawn = r != null && RideFacts.hasPosition(r) && GeoMath.haversine(r.lat, r.lng, i.lat, i.lng) < 30;
      if (!drawn) {
        final age = i.positionAt > 0 ? now - i.positionAt : 0;
        out.add(Marker(
          point: LatLng(i.lat, i.lng),
          width: EmergencyPointMarker.width,
          height: EmergencyPointMarker.height,
          child: EmergencyPointMarker(label: i.firstName, detail: age >= 60000 ? formatAgo(Duration(milliseconds: age)) : null),
        ));
      }
      final resp = i.network?.activeResponder;
      final rLat = resp?.lat, rLng = resp?.lng;
      if (resp != null && rLat != null && rLng != null && (rLat != 0 || rLng != 0) &&
          (resp.status == ResponderStatus.accepted || resp.status == ResponderStatus.enRoute || resp.status == ResponderStatus.arriving)) {
        out.add(Marker(
          point: LatLng(rLat, rLng),
          width: ResponderMarker.width,
          height: ResponderMarker.height,
          child: ResponderMarker(name: resp.name),
        ));
      }
    }
    // Assistance requests to me: only the emergency point, no names.
    final seen = <String>{};
    final active = service.activeAssist;
    for (final a in [?active, ...service.assistRequests]) {
      if (!seen.add(a.incidentId) || assistStageOf(a) == AssistStage.closed) continue;
      if (a.lat == 0 && a.lng == 0) continue;
      final d = myPos ? GeoMath.haversine(me.lat, me.lng, a.lat, a.lng) : a.distanceM;
      out.add(Marker(
        point: LatLng(a.lat, a.lng),
        width: EmergencyPointMarker.width,
        height: EmergencyPointMarker.height,
        child: EmergencyPointMarker(label: 'Rider emergency', detail: formatDistanceRounded(d)),
      ));
    }
    return out;
  }

  Marker _stopMarker(StopPointModel s) {
    final kind = StopKind.fromCategory(s.category);
    final Color ring = s.isVisited ? StatusColors.success : StatusColors.warning;
    return Marker(
      point: LatLng(s.lat, s.lng),
      width: 40,
      height: 40,
      child: Semantics(
        label: '${kind.label} stop, ${s.name}${s.isVisited ? ', visited' : ''}',
        excludeSemantics: true,
        child: Container(
          margin: const EdgeInsets.all(Space.s4),
          decoration: BoxDecoration(
            color: AppTheme.card,
            shape: BoxShape.circle,
            border: Border.all(color: ring, width: 3),
            boxShadow: dsFloatingShadow(),
          ),
          child: Icon(s.isVisited ? Icons.check_rounded : kind.icon, size: 18, color: s.isVisited ? ring : AppTheme.text),
        ),
      ),
    );
  }
}

/// A rider on the map (canvas: a 44 dp avatar with a 3 px ring, "you" as a
/// solid teal 56 dp avatar, and a small solid label pill with the name and
/// speed). Uses the existing convoy updates; tapping opens the rider card.
class RiderMapMarker extends StatelessWidget {
  final RiderModel rider;
  final bool isMe;
  final Color? color;
  final RiderStatus status;
  final bool selected;
  final int nowMs;
  final VoidCallback onTap;

  /// 3.55 bike markers: the rider of the bike drawn (its type and colour; [rider] when null) and
  /// the pillion on it (two people on one marker; no separate dot for the pillion).
  final RiderModel? bikeRider;
  final RiderModel? pillion;

  /// v3.64 profiles everywhere: the bike rider's picture, a small circle in the name pill (never over the bike, so
  /// the SOS / stale / stopped cues on the bike stay visible). Null = name only.
  final String? photoUrl;

  /// v3.58: false hides LEAD/SWEEP labels (used on commute & destination rides).
  final bool showRoleChip;

  const RiderMapMarker({
    super.key,
    required this.rider,
    required this.isMe,
    required this.color,
    required this.status,
    required this.selected,
    required this.nowMs,
    required this.onTap,
    this.bikeRider,
    this.pillion,
    this.photoUrl,
    this.showRoleChip = true,
  });

  @override
  Widget build(BuildContext context) {
    final bike = bikeRider ?? rider;
    final mePillion = isMe && bike.userId != rider.userId;
    final first = StatusText.safetyNameOr(bike.name, '');
    final pillionFirst = pillion == null ? '' : (mePillion ? 'You' : StatusText.safetyNameOr(pillion!.name, ''));
    final isTunnel = rider.isTunnelCoasting;
    final isMesh = rider.isMeshPeer;
    final speedBadge = riderMapSpeedLabel(rider, status: status, nowMs: nowMs, smoother: RiderSpeedDisplay.shared);
    final isMoving = speedBadge.endsWith('km/h') && rider.speedKmh >= 5;
    final isLead = showRoleChip && rider.role == 'LEAD';
    final whoOne = isMe && !mePillion ? 'You' : (isLead ? 'LEAD · $first' : first);
    final who = pillion == null ? whoOne : '$whoOne + $pillionFirst';
    final label = isTunnel ? '$who · Tunnel' : (isMesh ? '$who · Nearby' : who);

    // Ring: the rider's colour while moving (teal for the lead), amber while not.
    final ring = !isMoving && !isMe
        ? AppTheme.warnText
        : (isTunnel ? AppTheme.accentText : (isLead ? AppTheme.accentText : (color ?? AppTheme.accentText)));
    // Pill: dark for me, teal for the lead, amber when not moving, the rider's colour otherwise.
    final pill = isMe
        ? AppTheme.text
        : (!isMoving ? AppTheme.warnText : (isLead ? AppTheme.brand : (color ?? AppTheme.brand)));
    final pillText = isMe && !AppTheme.isLight ? AppTheme.bg : Colors.white;
    final avatarSize = isMe ? 56.0 : 44.0;

    final reason = rider.statusReason.isEmpty ? '' : RiderStatusSheet.getStatusLabel(rider.statusReason);
    return Semantics(
      container: true,
      button: true,
      label: bikeMarkerLabel(
        riderName: bike.name,
        model: bike.vehicleModel,
        colour: bike.vehicleColor,
        pillionName: pillion?.name,
        speed: speedBadge,
        status: status.label,
        reason: reason,
        me: isMe,
        mePillion: mePillion,
      ),
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onTap,
        // The avatar sits on the rider's position (the marker box's centre); the pill hangs under it.
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // 3.55: the bike (its shape and colour, two people with a pillion) instead of a round avatar.
            BikeMarkerBadge(
              vehicleKind: bike.vehicleKind,
              vehicleColor: bike.vehicleColor,
              fallbackColor: color ?? AppTheme.brand,
              ring: isMe ? AppTheme.brand : ring,
              statusColor: status.color,
              height: isMe ? 46 : 40, // 3.56: 3D bike box 65 / 57 px (the halo stays above the label)
              twoUp: pillion != null,
              heading: rider.heading,
              cue: BikeMarkerCue.of(
                sos: status == RiderStatus.emergency,
                stale: status.isStale,
                warning: status == RiderStatus.lowGps || rider.statusReason.isNotEmpty,
                stopped: !isMoving && !isMe,
              ),
              me: isMe,
              selected: selected,
              roleLetter: showRoleChip ? (bike.role == 'LEAD' ? 'L' : (bike.role == 'SWEEPER' ? 'S' : '')) : '',
              roleColor: AppTheme.brand,
            ),
            Positioned(
              top: 70 + avatarSize / 2 + 4,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 120),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: pill, borderRadius: BorderRadius.circular(8)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (photoUrl != null) ...[
                          ExcludeSemantics(child: UserAvatar(label: first, avatarUrl: photoUrl, size: 16)),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(color: pillText, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.5, height: 1.2),
                          ),
                        ),
                      ]),
                      Text(
                        speedBadge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(color: pillText.withOpacity(0.85), fontSize: 10, fontWeight: FontWeight.w700, height: 1.2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Never present a disconnected or invalid reading as live speed.
///
/// v3.64 field fix ("speed unavailable, speed fluctuating"): low GPS accuracy and tunnel coasting show the last speed
/// as approximate ("~42 km/h") instead of "Speed unavailable"; with [smoother] (the map markers pass
/// [RiderSpeedDisplay.shared]) small changes of 2 km/h or less keep the number steady and below 3 km/h shows 0.
String riderMapSpeedLabel(RiderModel rider, {required RiderStatus status, required int nowMs, RiderSpeedDisplay? smoother}) {
  final age = nowMs - rider.lastSeenEpochMs;
  if (rider.lastSeenEpochMs <= 0 || age < 0 || age >= RideThresholds.staleAfter.inMilliseconds || status.isStale) {
    return 'Speed unavailable';
  }
  final shown = smoother != null
      ? smoother.kmh(rider.userId, rider.speedKmh, nowMs: nowMs)
      : (rider.speedKmh.isFinite && rider.speedKmh >= 0 ? rider.speedKmh.round() : null);
  if (shown == null) return 'Speed unavailable';
  if (rider.isTunnelCoasting || status == RiderStatus.lowGps) return '~$shown km/h';
  return '$shown km/h';
}

/// The ride's SOS button: hold for 1.5 s to send (a tap does nothing).
/// Screen readers hear "Send SOS to your convoy"; their long-press sends it.
class RideSosButton extends StatelessWidget {
  final VoidCallback onTriggered;
  const RideSosButton({super.key, required this.onTriggered});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: sosSemanticsLabel,
      hint: 'Press and hold to send',
      excludeSemantics: true,
      onLongPress: onTriggered,
      child: SOSButton(onTriggered: onTriggered, size: 68),
    );
  }
}

/// "Is this rider me?" by account id only (two riders may share a name).
bool isMeRider(RiderModel r, String myUserId) => myUserId.isNotEmpty && r.userId == myUserId;

/// Clips the top HUD only at its bottom edge (the sheet's top), leaving room for the cards'
/// shadows on the other three sides.
class _HudBottomClipper extends CustomClipper<Rect> {
  const _HudBottomClipper();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-64, -64, size.width + 64, size.height);

  @override
  bool shouldReclip(covariant _HudBottomClipper oldClipper) => false;
}

/// v3.60.0 review (P1): a zero-height marker that reports its screen y after each layout (only when it
/// moves by a pixel or more), so floating controls can stay clear of the cards above it.
/// v3.62 QA5: hands its own screen rect (after layout, null before the first one) to [builder]; rebuilt only when the
/// top or bottom moved by a pixel or more.
class _SelfRect extends StatefulWidget {
  const _SelfRect({required this.builder});
  final Widget Function(BuildContext context, Rect? self) builder;

  @override
  State<_SelfRect> createState() => _SelfRectState();
}

class _SelfRectState extends State<_SelfRect> {
  Rect? _rect;

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final r = box.localToGlobal(Offset.zero) & box.size;
    final old = _rect;
    if (old != null && (r.top - old.top).abs() < 1 && (r.bottom - old.bottom).abs() < 1) return;
    setState(() => _rect = r);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return widget.builder(context, _rect);
  }
}

class _EdgeReporter extends StatefulWidget {
  const _EdgeReporter({required this.onEdge});
  final ValueChanged<double> onEdge;

  @override
  State<_EdgeReporter> createState() => _EdgeReporterState();
}

class _EdgeReporterState extends State<_EdgeReporter> {
  double _last = -1;

  void _report() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final y = box.localToGlobal(Offset.zero).dy;
    if ((y - _last).abs() < 1) return;
    _last = y;
    widget.onEdge(y);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return const SizedBox(height: 0, width: double.infinity);
  }
}

/// v3.60.0 review (P2, D-2): how the right-hand control column fits between the top cards and the sheet.
enum CockpitColumnFit {
  /// Everything, chat on top.
  full,

  /// Without the quick toggles (turn voice, focus mode; both also in quick settings).
  noExtras,

  /// Without the quick toggles, and the chat button beside the column instead of on top.
  chatBeside;

  /// Pure choice from heights in logical pixels ([room] may be infinite when nothing is measured yet).
  static CockpitColumnFit choose({required double room, required double full, required double withoutExtras, required double chatH}) {
    if (full <= room) return CockpitColumnFit.full;
    if (withoutExtras <= room || chatH <= 0) return CockpitColumnFit.noExtras;
    return CockpitColumnFit.chatBeside;
  }
}

/// v3.62 safety audit (3): the cockpit's alert slots in drawing order (only the first is drawn in full).
/// [AlertArbiter.arrange] (priority, then [order]), then every [emergency] slot (my SOS, another rider's SOS / crash,
/// an assistance request) moved ahead, order kept: the overspeed "SLOW DOWN" card (SOS priority, order 960) used to
/// outrank another rider's SOS / crash (order 900) or a crash at group-safety priority, so "Crash detected: Ravi" was
/// hidden from a rider over the limit.
@visibleForTesting
List<T> arrangeCockpitSlots<T>(Iterable<T> slots,
    {required AlertPriority Function(T) priority, required int Function(T) order, required bool Function(T) emergency}) {
  final arranged = AlertArbiter.arrange<T>(slots, priority, newest: order);
  return [...arranged.where(emergency), ...arranged.where((s) => !emergency(s))];
}

/// v3.62 safety audit (4): a slot dropped because a fuel card / pill already says it. The known fuel prompts go while
/// their own card shows; any other slot that only mentions fuel ("fuel", "bunk") goes only when it is plain route
/// information or social. A critical card, an emergency (SOS / crash / assistance), a hazard or a group-safety card
/// (an OFFLINE "Last seen near HP Petrol Bunk", a safety broadcast, a rider named "Bunkar") always stays.
@visibleForTesting
bool cockpitDropsAsFuelDuplicate({
  required String key,
  required AlertTier tier,
  required AlertPriority priority,
  required String title,
  String? message,
  bool emergency = false,
  required bool fuelOfferCard,
  required bool refuelCard,
}) {
  if (key == SafetyConstants.promptFuel) return fuelOfferCard;
  if (key == SafetyConstants.promptRefuelCheck) return refuelCard;
  if (emergency || tier == AlertTier.critical) return false;
  if (priority != AlertPriority.routeInfo && priority != AlertPriority.social) return false;
  final m = message?.toLowerCase() ?? '';
  return key.toLowerCase().contains('fuel') || title.toLowerCase().contains('fuel') || m.contains('fuel') || m.contains('bunk');
}
