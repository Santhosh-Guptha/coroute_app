import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/home_v3_prefs.dart';
import '../../data/services/notification_inbox_store.dart';
import '../../data/services/trip_plans_service.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/home/home_layout_v362.dart';
import '../../domain/home/home_v3_stories.dart';
import '../../domain/ride/ride_ready.dart';
import '../../domain/trips/trip_plan.dart';
import '../home_trips_v362/home_v362_screen.dart' show tripTimeLabel;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../home_trips_v362/ride_key_sheet.dart';
import '../home_v3/home_v3_parts.dart' show V3Band, V3Hero, V3LaneMarks, V3RoundButton, V3SafetyLine;
import '../notifications/notification_center_screen.dart';
import '../ride_ready/ride_ready_screen.dart' show RideReadyGate;
import '../rider/rider_home_screen.dart';
import '../shell/coroute_nav_bar.dart';
import '../shell/quick_actions_sheet.dart';
import '../shell/shell_badges.dart';
import '../trips/trip_invitation_screen.dart';
import '../trips/trip_page_screen.dart';
import '../trips/trip_start_sheet.dart';
import '../trips/trip_widgets.dart';
import '../widgets/feature_switch.dart';

// v3.62 Ride hub (owner-approved 5 Dec 2026; canvases Ride_Bold, Ride_Bold_Dark, Ride_Calm, Ride_Calm_Dark). The
// centre Ride key opens this page instead of the "Where to, rider?" sheet (RideKeySheet) when `redesignV362` and
// `homeStoriesV3` are both on. The same rows and actions in the same order of importance: Emergency first and red,
// then Kick-start, Join with a code, Plan a trip, My trips, Suggest. Every action runs the sheet's own flow
// ([RideKeySheet.runAction]) on the shell's context after this page closes, exactly as the sheet did, so every gate
// (profile, phone check, Ready to ride, bike details) still runs. Emergency opens the same sheet at once, over this
// page. During a live ride the key opens the cockpit instead ([QuickActionsSheet.show]). Only real data: live rides
// to join, the ride-today card, invitations, the last ride saved on this phone (distance only), and the Ready to ride
// lines read with the start flow's own rules ([RideReadyGate.collect], [RideReadyPlan]); nothing is marked as seen.

/// The Ride hub replaces the Ride key sheet: both switches on (non-watching, for taps).
bool rideHubOnNow(BuildContext context) =>
    context.featureOnNow(FeatureFlagsService.redesignV362Flag) && context.featureOnNow(FeatureFlagsService.homeStoriesV3Flag);

class RideHubScreen extends StatefulWidget {
  const RideHubScreen({super.key, this.now});

  /// Tests: a fixed clock for the T-minus card.
  final DateTime? now;

  /// The Emergency card's words: the same title and sub-line as the sheet's Emergency row.
  static const String emergencyTitle = 'Emergency';
  static const String emergencySub = 'Call your contact or 112, share your location, Medical ID';

  /// Opens the hub from [context] (the shell). The chosen action runs on [context] once the hub is closed.
  static Future<void> open(BuildContext context, {DateTime? now}) async {
    final action = await Navigator.of(context).push<String>(MaterialPageRoute<String>(
      settings: const RouteSettings(name: '/ride/hub'),
      builder: (_) => RideHubScreen(now: now),
    ));
    if (action == null || !context.mounted) return;
    await runHubAction(context, action);
  }

  /// Runs a hub action on the shell's [context]: the sheet's own actions, a Kick-start choice (`kick:alone`,
  /// `kick:pack`, `kick:offline`), `joinLive:<tripId>`, `tripStart:<tripId>`, `ready` (the Kick-start flow, which
  /// opens Ready to ride when something is pending), `history` (ride history) and `tab:<slot>` (the bottom bar).
  static Future<void> runHubAction(BuildContext context, String action) async {
    final i = action.indexOf(':');
    final verb = i < 0 ? action : action.substring(0, i);
    final arg = i < 0 ? '' : action.substring(i + 1);
    switch (verb) {
      case 'kick' when arg.isNotEmpty:
        await RideKeySheet.runKickStart(context, arg);
      case 'ready':
        await RideKeySheet.runAction(context, 'kick');
      case 'joinLive':
        // The same call as Home's "Ride started" card (HomeTripsSection): join, then the cockpit opens.
        final r = await context.read<TripPlansService>().joinLive(arg);
        if (context.mounted) await handleTripResult(context, r);
      case 'tripStart':
        final svc = context.read<TripPlansService>();
        TripSummary? t;
        for (final x in [?svc.nextTrip, ...svc.upcoming]) {
          if (x.tripId == arg) {
            t = x;
            break;
          }
        }
        if (t != null) await TripStartSheet.show(context, t);
      case 'history':
        RiderHomeScreen.selectTab(context, HomeTab.trips);
      case 'tab':
        RiderHomeScreen.selectTab(context, switch (arg) {
          'explore' => HomeTab.explore,
          'community' => HomeTab.people,
          'chat' => HomeTab.chat,
          'profile' => HomeTab.profile,
          _ => HomeTab.ride,
        });
      default:
        await RideKeySheet.runAction(context, action);
    }
  }

  /// The Ready to ride strip's words (pure; tests call it). [items]: [RideReadyPlan.items].
  static ({bool fine, String status, String detail}) readyLine(List<ReadyItem> items) {
    final safety = [for (final i in items) if (i.level != ReadyLevel.optional) i];
    final optional = [for (final i in items) if (i.level == ReadyLevel.optional && i.id != ReadyItemId.tripNote) i];
    if (safety.isEmpty) {
      return (
        fine: true,
        status: 'All safety checks are fine.',
        detail: optional.isEmpty ? 'Nothing pending.' : '${optional.length} optional: ${optional.map((i) => i.title).join(' · ')}',
      );
    }
    return (
      fine: false,
      status: safety.length == 1 ? '1 safety item to check' : '${safety.length} safety items to check',
      detail: [for (final i in safety) i.title, if (optional.isNotEmpty) '${optional.length} optional'].join(' · '),
    );
  }

  /// "Sun 1 Dec · 212 km · View the summary" (distance only: never speed).
  static String lastRideLine(TripHistoryModel t) {
    final at = DateTime.fromMillisecondsSinceEpoch(t.endTimeEpochMs > 0 ? t.endTimeEpochMs : t.startTimeEpochMs);
    final km = t.totalDistanceKm;
    return [DateFormat('EEE d MMM').format(at), if (km >= 1) '${NumberFormat.decimalPattern('en_IN').format(km.round())} km', 'View the summary'].join(' · ');
  }

  @override
  State<RideHubScreen> createState() => _RideHubScreenState();
}

class _RideHubScreenState extends State<RideHubScreen> {
  Timer? _tick;
  final _scroll = ScrollController();
  List<ReadyItem>? _ready;
  bool _closing = false;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    AppLayoutStore.shared.useRider(context.read<AuthService?>()?.currentUserId).ignore();
    // The T-minus card moves with the clock.
    if (widget.now == null) {
      _tick = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _readReady();
      context.read<TripPlansService?>()?.refresh().ignore();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// The start flow's own checks, read once to show the strip (display only: nothing is marked or skipped).
  Future<void> _readReady() async {
    try {
      final facts = await RideReadyGate.collect(context);
      if (mounted) setState(() => _ready = RideReadyPlan.items(facts));
    } catch (_) {
      // Not shown when the checks cannot be read; Start still runs them.
    }
  }

  void _pick(String action) {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(action);
  }

  /// A ride started from somewhere else (a link, an invitation): the hub goes, the cockpit shows.
  void _closeForRide() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final r = ModalRoute.of(context);
      if (r != null && r.isActive) Navigator.of(context).removeRoute(r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final rideOn = context.watch<ConvoyService?>()?.activeGroupId != null;
    if (rideOn) _closeForRide();
    return ListenableBuilder(
      listenable: AppLayoutStore.shared,
      builder: (context, _) {
        final bold = AppLayoutStore.shared.layout == AppLayout.bold;
        return Scaffold(
          key: Key(bold ? 'ride_hub_bold' : 'ride_hub_calm'),
          backgroundColor: AppTheme.bg,
          body: bold ? _boldBody(context) : SafeArea(bottom: false, child: _calmBody(context)),
          bottomNavigationBar: CoRouteNavBar(
            selected: null,
            onSelect: (s) => _pick('tab:${s.name}'),
            // Already here: the Ride key brings the hub back to its top (Emergency).
            onPlus: () {
              if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
            },
            badges: {
              NavSlot.home: ShellBadges.alerts(context),
              NavSlot.community: ShellBadges.community(context),
              NavSlot.chat: ShellBadges.chat(context),
            },
            badgeLabels: const {
              NavSlot.home: 'alerts need attention',
              NavSlot.community: 'requests waiting',
              NavSlot.chat: 'unread messages',
            },
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------------------------------------ shared parts

  Widget _header({required bool onHero}) {
    final title = htT('v362.rk.title');
    final bell = ListenableBuilder(
      listenable: NotificationInboxStore.shared,
      builder: (context, _) {
        final c = notificationBellCounts(context);
        final n = c.unread + c.rideAlerts;
        return Badge(
          isLabelVisible: n > 0,
          backgroundColor: c.rideAlerts > 0 ? AppTheme.sos : null,
          label: Text(n > 9 ? '9+' : '$n'),
          child: V3RoundButton(
            key: const Key('hub_alerts'),
            icon: Icons.notifications_none_rounded,
            label: notificationBellLabel(c.unread, c.rideAlerts),
            onHero: onHero,
            onTap: () => NotificationCenterScreen.open(context),
          ),
        );
      },
    );
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(title, key: const Key('hub_title'), style: AppText.headline.copyWith(fontSize: onHero ? 32 : 26, height: 1.1, fontWeight: FontWeight.w800, color: onHero ? V3Hero.onHero : AppTheme.accentText)),
        ),
      ),
      const SizedBox(width: 8),
      bell,
      const SizedBox(width: 8),
      V3RoundButton(key: const Key('hub_profile'), icon: Icons.person_outline_rounded, label: 'Profile and settings', onHero: onHero, onTap: () => _pick('tab:profile')),
    ]);
  }

  /// The title row, Emergency and the safety line. At very large text Emergency and the safety line move above the
  /// title so they stay above the fold on a small phone (TalkBack reads Emergency first either way).
  List<Widget> _top({required bool onHero}) {
    final header = Semantics(container: true, sortKey: const OrdinalSortKey(1), child: _header(onHero: onHero));
    final safety = Semantics(container: true, sortKey: const OrdinalSortKey(2), child: V3SafetyLine(onHero: onHero));
    if (MediaQuery.textScalerOf(context).scale(1) >= 1.6) return [_emergency(), const SizedBox(height: 10), safety, const SizedBox(height: 12), header];
    return [header, const SizedBox(height: 12), _emergency(), const SizedBox(height: 10), safety];
  }

  /// Emergency: first and red, the sheet's words, the same Emergency sheet (opened at once, over the hub).
  Widget _emergency() {
    void open() => HtEmergencyButton.open(context);
    return Semantics(
      container: true,
      sortKey: const OrdinalSortKey(0),
      button: true,
      label: '${RideHubScreen.emergencyTitle}. ${RideHubScreen.emergencySub}',
      excludeSemantics: true,
      onTap: open,
      child: Material(
        key: const Key('hub_emergency'),
        color: AppTheme.sos,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 1.5), borderRadius: BorderRadius.circular(6)),
                  child: const Text('SOS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(RideHubScreen.emergencyTitle, style: AppText.title.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                    Text(RideHubScreen.emergencySub, style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// A list row (icon, title, sub-line, chevron, badge): one TalkBack node "Title. Sub-line".
  Widget _row(String key, IconData icon, String title, String sub, VoidCallback onTap, {int badge = 0, bool divider = true}) => Semantics(
        button: true,
        label: badge > 0 ? '$title. $sub. $badge waiting' : '$title. $sub',
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          key: Key(key),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
            child: Row(children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppTheme.tint, borderRadius: Radii.mdAll),
                child: Icon(icon, color: AppTheme.accentText, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w700)),
                  Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
                ]),
              ),
              if (badge > 0) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: CoRouteBrand.amber, borderRadius: BorderRadius.circular(12)),
                  child: Text(badge > 9 ? '9+' : '$badge', style: const TextStyle(color: CoRouteBrand.ink, fontWeight: FontWeight.w800, fontSize: 12)),
                ),
                const SizedBox(width: 4),
              ],
              Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
            ]),
          ),
        ),
      );

  Widget _group(List<Widget> rows) => Container(
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.border)),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
      );

  Widget _title(String text, {String? sub, Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(text, style: AppText.title.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
              if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          // Loose: "See all (4)" wraps at large text instead of pushing past the edge.
          if (trailing != null) Flexible(child: trailing),
        ]),
      );

  /// The live ride card: the same words and calls as Home's "Ride started" card.
  Widget _liveCard(TripSummary t, {required bool bold}) {
    final host = t.hostFirstName.isEmpty ? 'The host' : t.hostFirstName;
    Future<void> late() async {
      final eta = await askLateEta(context);
      if (eta == null || !mounted) return;
      final r = await context.read<TripPlansService>().late(t.tripId, eta);
      if (mounted) await handleTripResult(context, r, okMessage: 'The group knows you are about $eta min away.');
    }

    Future<void> cant() async {
      final r = await context.read<TripPlansService>().rsvp(t.tripId, TripRsvp.declined);
      if (mounted) await handleTripResult(context, r, okMessage: '$host was told.');
    }

    return Semantics(
      container: true,
      label: 'Live now: $host started ${t.name}',
      child: Container(
        key: Key('hub_live_${t.tripId}'),
        // Bold: a red edge on the left (a uniform border keeps the rounded corners); Calm: a teal outline.
        padding: EdgeInsets.fromLTRB(bold ? 18 : 14, 14, 14, 14),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: bold ? AppTheme.border : AppTheme.primary),
          boxShadow: bold ? dsFloatingShadow() : null,
          gradient: bold ? LinearGradient(colors: [AppTheme.sos, AppTheme.sos, AppTheme.card, AppTheme.card], stops: const [0, 0.012, 0.012, 1]) : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: StatusColors.critical, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Text('LIVE', style: AppText.caption.copyWith(color: StatusColors.critical, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 6),
          Text('$host started ${t.name}', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          DsButton(key: Key('hub_live_join_${t.tripId}'), label: 'Join ride', icon: Icons.two_wheeler_rounded, onPressed: () => _pick('joinLive:${t.tripId}')),
          const SizedBox(height: 8),
          _twoButtons(
            OutlinedButton(key: Key('hub_live_late_${t.tripId}'), onPressed: late, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Running late', textAlign: TextAlign.center)),
            OutlinedButton(key: Key('hub_live_cant_${t.tripId}'), onPressed: cant, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text("Can't come", textAlign: TextAlign.center)),
          ),
          const SizedBox(height: 6),
          Text('Your cockpit opens when you tap Join ride. Location sharing and crash detection start then.', style: AppText.caption.copyWith(color: AppTheme.text2)),
        ]),
      ),
    );
  }

  /// An icon and a label that wraps at large text (a button's own icon row would overflow at x2.0).
  Widget _iconLabel(IconData icon, String label, {double size = 24}) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: size),
        const SizedBox(width: 8),
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ]);

  /// Two buttons side by side, stacked on a narrow card or at large text.
  Widget _twoButtons(Widget a, Widget b) => LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(1) >= 1.3) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 8), b]);
        }
        return Row(children: [Expanded(child: a), const SizedBox(width: 8), Expanded(child: b)]);
      });

  /// The ride-today card (T-minus and the late chips; the host gets Start ride), as on Home.
  Widget? _todayCard(TripSummary? next, {required bool bold}) {
    final at = next?.scheduledAt;
    if (next == null || at == null || next.status == TripStatus.live) return null;
    final mode = HomeModes.pick(rideActive: false, nextTripAt: at, rides: 1, hasTrips: true, now: _now);
    if (mode != HomeMode.rideToday) return null;
    final meet = next.meetingPointName.isNotEmpty ? next.meetingPointName : next.startName;
    final c = next.counts;
    final tm = HomeModes.tMinus(at, _now);
    Future<void> late(int eta) async {
      final r = await context.read<TripPlansService>().late(next.tripId, eta);
      if (mounted) await handleTripResult(context, r, okMessage: 'The group knows you are about $eta min away.');
    }

    Future<void> cant() async {
      final r = await context.read<TripPlansService>().rsvp(next.tripId, TripRsvp.declined);
      if (mounted) await handleTripResult(context, r, okMessage: '${next.hostFirstName.isEmpty ? 'The host' : next.hostFirstName} was told.');
    }

    final big = AppText.headline.copyWith(fontSize: bold ? 44 : 28, height: 1.05, fontWeight: FontWeight.w800, color: AppTheme.accentText);
    return DsCard(
      key: const Key('hub_today'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          container: true,
          label: 'Ride today: ${next.name}. Starts in $tm',
          child: InkWell(
            onTap: () => TripPageScreen.open(context, next.tripId),
            borderRadius: BorderRadius.circular(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(htT('v362.home.today.tminus').toUpperCase(), style: AppText.overline.copyWith(color: AppTheme.accentText, letterSpacing: 1.1)),
              Text(tm, key: const Key('hub_tminus'), style: big),
              if (bold) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: (1 - DateTime.fromMillisecondsSinceEpoch(at).difference(_now).inMinutes / (12 * 60)).clamp(0.0, 1.0),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  color: CoRouteBrand.amber,
                  backgroundColor: AppTheme.tint,
                ),
              ],
              const SizedBox(height: 8),
              Text(next.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              Text(['Meet ${tripTimeLabel(at)}', if (meet.isNotEmpty) meet].join(' · '), style: AppText.label),
              Text('Pack check: ${c.going} in, ${c.maybe} maybe', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ),
        Divider(height: 24, color: AppTheme.border),
        if (next.isHostish)
          _twoButtons(
            DsButton(key: const Key('hub_today_start'), label: 'Start ride', icon: Icons.play_arrow_rounded, height: 48, onPressed: () => _pick('tripStart:${next.tripId}')),
            OutlinedButton(key: const Key('hub_today_open'), onPressed: () => TripPageScreen.open(context, next.tripId), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Open trip')),
          )
        else ...[
          Text("I'm late", style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          Text(htT('v362.home.today.lateSub'), style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ActionChip(key: const Key('hub_late_10'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('10 min late'), onPressed: () => late(10)),
            ActionChip(key: const Key('hub_late_30'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('30 min late'), onPressed: () => late(30)),
            ActionChip(key: const Key('hub_cant_make_it'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text("Can't make it"), onPressed: cant),
          ]),
        ],
      ]),
    );
  }

  /// "Ready to ride": what Start would list, read without opening the screen. Tap = the Kick-start flow (which opens
  /// Ready to ride only when something is pending).
  Widget? _readyStrip() {
    final items = _ready;
    if (items == null) return null;
    final line = RideHubScreen.readyLine(items);
    final color = line.fine ? AppTheme.success : AppTheme.warnText;
    return DsCard(
      key: const Key('hub_ready'),
      onTap: () => _pick('ready'),
      semanticsLabel: 'Ready to ride. ${line.status} ${line.detail}',
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        Icon(line.fine ? Icons.verified_user_outlined : Icons.error_outline_rounded, color: color, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Ready to ride', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(line.status, key: const Key('hub_ready_status'), style: AppText.label.copyWith(color: color, fontWeight: FontWeight.w700)),
            Text(line.detail, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        ),
        Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
      ]),
    );
  }

  Widget _inviteCard(TripSummary t) => DsCard(
        key: Key('hub_invite_${t.tripId}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${t.hostFirstName.isEmpty ? 'A rider' : t.hostFirstName} invited you', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          Text('${t.name} · ${TripPlanRules.whenLabel(t.scheduledAt)}', style: AppText.label),
          const SizedBox(height: 10),
          _twoButtons(
            DsButton(key: Key('hub_invite_see_${t.tripId}'), label: 'See invitation', height: 48, onPressed: () => TripInvitationScreen.open(context, tripId: t.tripId)),
            OutlinedButton(
              key: Key('hub_invite_no_${t.tripId}'),
              onPressed: () async {
                final r = await context.read<TripPlansService>().rsvp(t.tripId, TripRsvp.declined);
                if (mounted) await handleTripResult(context, r);
              },
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: const Text('Not this time', textAlign: TextAlign.center),
            ),
          ),
        ]),
      );

  TripHistoryModel? _lastRide() {
    final all = context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[];
    TripHistoryModel? best;
    for (final t in all) {
      if (best == null || t.endTimeEpochMs > best.endTimeEpochMs) best = t;
    }
    return best;
  }

  Widget _lastRideRow(TripHistoryModel t, {bool divider = false}) => _row(
        'hub_last_ride',
        Icons.history_rounded,
        'Ride saved · ${t.tripName.isEmpty ? (t.destinationName.isEmpty ? 'Your ride' : t.destinationName) : t.tripName}',
        RideHubScreen.lastRideLine(t),
        () => _pick('history'),
        divider: divider,
      );

  ({int badge, String sub}) _tripsInfo() {
    final invites = context.watch<TripPlansService?>()?.invitations.length ?? 0;
    final olderPlan = context.watch<ConvoyService?>()?.legacyPlannedRoom != null;
    return (badge: invites + (olderPlan ? 1 : 0), sub: QuickActionsSheet.tripsSubtitle(invites, olderPlan: olderPlan));
  }

  Widget _tripsRow({bool divider = true}) {
    final i = _tripsInfo();
    return _row('hub_trips', Icons.event_note_rounded, 'My trips', i.sub, () => _pick('trips'), badge: i.badge, divider: divider);
  }

  Widget _suggestRow({bool divider = false}) =>
      _row('hub_suggest', Icons.add_location_alt_outlined, 'Suggest a place or ride', 'Tell us a destination riders should know', () => _pick('suggest'), divider: divider);

  // ------------------------------------------------------------------------------------------------ Bold

  Widget _boldBody(BuildContext context) {
    final svc = context.watch<TripPlansService?>();
    final live = svc?.liveToJoin ?? const <TripSummary>[];
    final invites = (svc?.invitations ?? const <TripSummary>[]).take(2).toList();
    final today = _todayCard(svc?.nextTrip, bold: true);
    final ready = _readyStrip();
    final last = _lastRide();
    final top = MediaQuery.paddingOf(context).top;
    final firstLive = live.isEmpty ? null : live.first;
    // The live card's lower part (below the hero edge); the card is always taller.
    const overlap = 140.0;

    ButtonStyle glass() => OutlinedButton.styleFrom(
          minimumSize: const Size(48, 52),
          foregroundColor: V3Hero.onHero,
          backgroundColor: V3Hero.glass(),
          side: BorderSide(color: V3Hero.glassBorder()),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        );

    final hero = Padding(
      padding: EdgeInsets.fromLTRB(16, top + 12, 16, firstLive == null ? 20 : 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ..._top(onHero: true),
        const SizedBox(height: 14),
        Semantics(
          container: true,
          sortKey: const OrdinalSortKey(3),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              button: true,
              label: '${htT('v362.home.kick')}. ${htT('v362.rk.kickSub')}',
              excludeSemantics: true,
              onTap: () => _pick('kick'),
              child: FilledButton(
                key: const Key('hub_kick'),
                onPressed: () => _pick('kick'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.7),
                  minimumSize: const Size(48, 60),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: AppText.title.copyWith(fontWeight: FontWeight.w800, fontSize: 20),
                ),
                child: _iconLabel(Icons.two_wheeler_rounded, htT('v362.home.kick')),
              ),
            ),
            const SizedBox(height: 10),
            _twoButtons(
              OutlinedButton(key: const Key('hub_join'), onPressed: () => _pick('join'), style: glass(), child: _iconLabel(Icons.key_rounded, htT('v362.home.join'), size: 18)),
              OutlinedButton(key: const Key('hub_plan'), onPressed: () => _pick('plan'), style: glass(), child: _iconLabel(Icons.event_rounded, htT('v362.home.plan'), size: 18)),
            ),
          ]),
        ),
      ]),
    );

    final heroStack = Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        // With a live ride the gradient ends behind the live card, which overlaps the hero edge.
        bottom: firstLive == null ? 0 : overlap,
        child: Container(
          decoration: BoxDecoration(gradient: V3Hero.gradient(), borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28))),
          clipBehavior: Clip.antiAlias,
          child: const V3LaneMarks(),
        ),
      ),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        hero,
        if (firstLive != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _liveCard(firstLive, bold: true)),
      ]),
    ]);

    final kickTiles = <(String, IconData, String, String)>[
      ('alone', Icons.person_rounded, 'Lone wolf ride', 'Just you, crash detection on'),
      ('pack', Icons.groups_rounded, 'Pack ride', 'Get a code to share with friends'),
      ('offline', Icons.signal_cellular_off_rounded, 'Ride solo without internet', 'Phone safety only, no data'),
    ];
    Widget tile((String, IconData, String, String) k) => _KickTile(keyName: 'hub_kick_${k.$1}', icon: k.$2, title: k.$3, sub: k.$4, night: k.$1 == 'offline', onTap: () => _pick('kick:${k.$1}'));

    final total = (svc?.upcoming.length ?? 0) + (svc?.drafts.length ?? 0);
    final trips = _tripsInfo();
    return ContentWidth(
      maxWidth: 760,
      child: ListView(key: const Key('ride_hub_list'), controller: _scroll, padding: EdgeInsets.zero, children: [
        heroStack,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final t in live.skip(1)) ...[_liveCard(t, bold: true), const SizedBox(height: 12)],
            if (today != null) ...[const SizedBox(height: 16), today],
            if (ready != null) ...[_title('Before you roll', sub: 'Start opens Ready to ride only when something is pending'), ready],
            _title(htT('v362.home.kick'), sub: htT('v362.rk.kickSub')),
            LayoutBuilder(builder: (context, c) {
              final one = c.maxWidth < 330 || MediaQuery.textScalerOf(context).scale(1) >= 1.3;
              if (one) return Column(children: [for (final k in kickTiles) Padding(padding: const EdgeInsets.only(bottom: 10), child: tile(k))]);
              return Column(children: [
                IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: tile(kickTiles[0])), const SizedBox(width: 10), Expanded(child: tile(kickTiles[1]))])),
                const SizedBox(height: 10),
                tile(kickTiles[2]),
              ]);
            }),
            _title(
              'My trips',
              sub: trips.sub,
              trailing: TextButton(
                key: const Key('hub_trips_all'),
                onPressed: () => _pick('trips'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(total > 0 ? 'See all ($total)' : 'See all'),
              ),
            ),
            for (final t in invites) ...[_inviteCard(t), const SizedBox(height: 12)],
            _group([
              if (invites.isEmpty) _tripsRow(),
              if (last != null) _lastRideRow(last, divider: true),
              _suggestRow(),
            ]),
          ]),
        ),
      ]),
    );
  }

  // ------------------------------------------------------------------------------------------------ Calm

  Widget _calmBody(BuildContext context) {
    final svc = context.watch<TripPlansService?>();
    final live = svc?.liveToJoin ?? const <TripSummary>[];
    final invites = (svc?.invitations ?? const <TripSummary>[]).take(2).toList();
    final today = _todayCard(svc?.nextTrip, bold: false);
    final ready = _readyStrip();
    final last = _lastRide();
    return ContentWidth(
      maxWidth: 760,
      child: ListView(key: const Key('ride_hub_list'), controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        // One list item, so TalkBack's sort keys order the title, Emergency and the safety line among themselves.
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _top(onHero: false)),
        const SizedBox(height: 12),
        const V3Band('Start'),
        _group([
          _row('hub_kick', Icons.two_wheeler_rounded, htT('v362.home.kick'), htT('v362.rk.kickSub'), () => _pick('kick')),
          _row('hub_join', Icons.key_rounded, htT('v362.home.join'), 'From the rider who started the ride', () => _pick('join')),
          _row('hub_plan', Icons.event_rounded, htT('v362.home.plan'), htT('v362.rk.planSub'), () => _pick('plan'), divider: false),
        ]),
        if (live.isNotEmpty || today != null) ...[
          const SizedBox(height: 12),
          const V3Band('Now'),
          for (final t in live) ...[_liveCard(t, bold: false), const SizedBox(height: 12)],
          ?today,
        ],
        if (ready != null) ...[const SizedBox(height: 12), const V3Band('Before you ride'), ready],
        const SizedBox(height: 12),
        const V3Band('Coming up'),
        for (final t in invites) ...[_inviteCard(t), const SizedBox(height: 12)],
        _group([_tripsRow(), _suggestRow()]),
        if (last != null) ...[const SizedBox(height: 12), const V3Band('Last ride'), _group([_lastRideRow(last)])],
      ]),
    );
  }
}

/// A Kick-start picture tile (Bold): gradient art from the brand colours, the sheet's title and sub-line.
class _KickTile extends StatelessWidget {
  const _KickTile({required this.keyName, required this.icon, required this.title, required this.sub, required this.onTap, this.night = false});
  final String keyName;
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;
  final bool night;

  @override
  Widget build(BuildContext context) {
    final g = night
        ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [CoRouteBrand.ink, Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.35)!])
        : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(CoRouteBrand.amber, CoRouteBrand.teal, 0.35)!, Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.45)!, CoRouteBrand.ink]);
    return Semantics(
      button: true,
      label: '$title. $sub',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        key: Key(keyName),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(gradient: g),
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 112),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(10)),
                    child: Icon(icon, color: Colors.white, size: 20),
                  ),
                  const SizedBox(height: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: AppText.title.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                    Text(sub, style: AppText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
