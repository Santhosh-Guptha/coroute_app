import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/garage_service.dart';
import '../../data/services/intercom_service.dart';
import '../../data/services/notification_inbox_store.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/explore/destinations.dart';
import '../../domain/home/home_layout_v362.dart';
import '../../domain/home/home_miles.dart';
import '../../domain/home/home_v3_stories.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/trips/trip_plan.dart';
import '../account/edit_profile_screen.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../explore/explore_screen.dart' show DestinationImage;
import '../garage/complete_bike_sheet.dart' show BikeDetailsOncePrompt;
import '../garage/garage_screen.dart';
import '../home/ride_start_view.dart';
import '../home_trips_v362/home_v362_screen.dart' show tripTimeLabel;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../notifications/notification_center_screen.dart';
import '../rider/rider_home_screen.dart';
import '../road_cred/rew_hub_screen.dart';
import '../social/user_avatar.dart';
import '../trips/trip_page_screen.dart';
import '../trips/trip_start_sheet.dart';
import '../trips/trip_widgets.dart';
import '../widgets/feature_switch.dart';

// v3.62 Home v3 building blocks (owner, 5 Dec 2026: Home = "B2 · Bold hero"; canvases Home_v3_B2*, Home_v3_B*,
// Home_v3_B1*). Shared by the Bold (B2) and Calm (B1) layouts: [onHero] draws a block on the gradient hero (white
// text), otherwise on the page. Colours come from theme tokens and the brand colours only (light and dark); every
// control has a TalkBack label and a 48 dp target. Motion is short, runs once and is off with reduce motion.

/// True when the rider asked for less motion (or a test turned it off).
bool v3NoMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Emergency gets its own full-width row: very large text, or text x1.3 on a narrow phone (Home_v3_B_LargeText).
bool v3WideEmergency(BuildContext context) {
  final s = MediaQuery.textScalerOf(context).scale(1);
  return s >= 1.6 || (s >= 1.3 && MediaQuery.sizeOf(context).width < 400);
}

/// The hero gradient (Home_v3_B2: deep teal to the brand teal with an amber glow at the bottom right), from the brand
/// colours, darker in the dark theme.
class V3Hero {
  V3Hero._();
  static Color top() => Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, AppTheme.isLight ? 0.28 : 0.16)!;
  static LinearGradient gradient() => AppTheme.isLight
      ? LinearGradient(
          begin: const Alignment(-0.6, -1),
          end: const Alignment(0.6, 1),
          colors: [top(), Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.72)!, CoRouteBrand.teal, Color.lerp(CoRouteBrand.teal, CoRouteBrand.amber, 0.55)!],
          stops: const [0, 0.4, 0.68, 1],
        )
      : LinearGradient(
          begin: const Alignment(-0.6, -1),
          end: const Alignment(0.6, 1),
          colors: [top(), Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.36)!, Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.5)!, Color.lerp(CoRouteBrand.ink, CoRouteBrand.amber, 0.42)!],
          stops: const [0, 0.42, 0.7, 1],
        );
  static const Color onHero = Colors.white;
  static Color onHeroSoft() => Colors.white.withValues(alpha: 0.8);
  static Color glass() => Colors.white.withValues(alpha: 0.12);
  static Color glassBorder() => Colors.white.withValues(alpha: 0.28);
}

/// The lane marks behind the hero (a wide soft road and a dashed amber centre line). They drift for 2 s, then stop.
class V3LaneMarks extends StatelessWidget {
  const V3LaneMarks({super.key});
  @override
  Widget build(BuildContext context) {
    final still = v3NoMotion(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: still ? 1 : 0, end: 1),
          duration: const Duration(seconds: 2),
          curve: Curves.easeOut,
          builder: (_, t, _) => CustomPaint(painter: _LanePainter(shift: (1 - t) * 19)),
        ),
      ),
    );
  }
}

class _LanePainter extends CustomPainter {
  _LanePainter({required this.shift});
  final double shift;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(w * 0.7, h)
      ..cubicTo(w * 0.75, h * 0.7, w * 0.84, h * 0.55, w, h * 0.45);
    canvas.drawPath(path, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 44
      ..color = Colors.white.withValues(alpha: 0.1));
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = CoRouteBrand.amber.withValues(alpha: 0.8);
    for (final m in path.computeMetrics()) {
      var d = -shift;
      while (d < m.length) {
        final a = d.clamp(0, m.length).toDouble(), b = (d + 10).clamp(0, m.length).toDouble();
        if (b > a) canvas.drawPath(m.extractPath(a, b), dash);
        d += 19;
      }
    }
  }

  @override
  bool shouldRepaint(_LanePainter old) => old.shift != shift;
}

// ---------------------------------------------------------------------------------------------- header

/// Greeting, name, the bell, Emergency and the avatar: the row that stays pinned at the top while Home scrolls, so
/// Emergency is always one tap away. Emergency has its own full-width row at large text.
class V3Header extends StatelessWidget {
  const V3Header({super.key, required this.mode, required this.onHero, required this.now});
  final HomeMode mode;
  final bool onHero;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final full = (auth.currentUserName ?? '').trim();
    final first = full.isEmpty ? 'Rider' : full.split(RegExp(r'\s+')).first;
    final social = context.watch<FriendsService?>();
    final photosOn = context.featureOn(FriendsService.photosFlag);
    final greet = switch (mode) {
      HomeMode.rideActive => htT('v362.home.greet.active'),
      HomeMode.rideToday => htT('v362.home.greet.today'),
      HomeMode.newRider => htT('v362.home.greet.new'),
      HomeMode.normal => htT('v362.home.greet', {'part': RideStartView.greetingFor(now.hour)}),
    };
    final fg = onHero ? V3Hero.onHero : AppTheme.accentText;
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(greet, key: const Key('home_greeting'), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: onHero ? V3Hero.onHeroSoft() : null, fontWeight: FontWeight.w600)),
      Semantics(header: true, child: Text(first, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 26, fontWeight: FontWeight.w800, color: fg))),
    ]);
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
            key: const Key('home_alerts'),
            icon: Icons.notifications_none_rounded,
            label: notificationBellLabel(c.unread, c.rideAlerts),
            onHero: onHero,
            onTap: () => NotificationCenterScreen.open(context),
          ),
        );
      },
    );
    final avatar = Semantics(
      button: true,
      label: 'Profile and settings',
      excludeSemantics: true,
      onTap: () => RiderHomeScreen.selectTab(context, HomeTab.profile),
      child: Pressable(
        key: const Key('home_avatar'),
        onTap: () => RiderHomeScreen.selectTab(context, HomeTab.profile),
        child: UserAvatar(label: full.isEmpty ? 'Rider' : full, avatarUrl: photosOn ? social?.profile?.avatarUrl : null, size: 48, filled: true),
      ),
    );
    if (v3WideEmergency(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: name), bell, const SizedBox(width: 8), avatar]),
        const SizedBox(height: 8),
        const HtEmergencyButton(wide: true),
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: name),
      const SizedBox(width: 6),
      bell,
      const SizedBox(width: 6),
      const HtEmergencyButton(),
      const SizedBox(width: 6),
      avatar,
    ]);
  }
}

/// A 48 dp round icon button, glass on the hero, a card circle on the page.
class V3RoundButton extends StatelessWidget {
  const V3RoundButton({super.key, required this.icon, required this.label, required this.onTap, this.onHero = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool onHero;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: onHero ? V3Hero.glass() : AppTheme.card,
          shape: CircleBorder(side: BorderSide(color: onHero ? V3Hero.glassBorder() : AppTheme.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 22, color: onHero ? V3Hero.onHero : AppTheme.text)),
          ),
        ),
      );
}

/// "Find settings, safety, trips..." (Find anything), glass on the hero.
class V3SearchRow extends StatelessWidget {
  const V3SearchRow({super.key, required this.onHero, required this.onTap});
  final bool onHero;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Find settings, safety, trips',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          key: const Key('home_v3_search'),
          color: onHero ? V3Hero.glass() : AppTheme.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: onHero ? V3Hero.glassBorder() : AppTheme.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  Icon(Icons.search_rounded, color: onHero ? V3Hero.onHero : AppTheme.text2),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Find settings, safety, trips...', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(color: onHero ? V3Hero.onHeroSoft() : AppTheme.text2))),
                ]),
              ),
            ),
          ),
        ),
      );
}

// ---------------------------------------------------------------------------------------------- ride now

/// The safety line, word for word as on every Home board: "Crash detection on · Contact set · SOS works without
/// data". A gap shows amber (an amber box on the hero). Never hidden, in every Home state.
class V3SafetyLine extends StatelessWidget {
  const V3SafetyLine({super.key, required this.onHero});
  final bool onHero;

  static List<String> partsFor({required bool crashOn, required bool contact, required bool hasSafety}) => [
        crashOn ? 'Crash detection on' : 'Crash detection off',
        contact ? 'Contact set' : 'No emergency contact',
        if (hasSafety) 'SOS works without data',
      ];

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final settings = context.watch<SettingsService?>();
    final safety = context.watch<SafetyService?>();
    final crashOn = settings?.crashDetection ?? true;
    final contact = (auth.emergencyContact ?? '').trim().length >= 7;
    final ready = crashOn && contact;
    final text = partsFor(crashOn: crashOn, contact: contact, hasSafety: safety != null).join(' · ');
    final color = onHero ? (ready ? V3Hero.onHeroSoft() : AppTheme.warnText) : (ready ? AppTheme.text2 : AppTheme.warnText);
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(ready ? Icons.verified_user_outlined : Icons.error_outline_rounded, size: 18, color: onHero && ready ? AppTheme.success.withValues(alpha: 1) : (ready ? AppTheme.success : AppTheme.warnText)),
      const SizedBox(width: 6),
      Expanded(child: Text(text, key: const Key('home_safety_line'), style: AppText.label.copyWith(color: color, fontWeight: FontWeight.w600))),
    ]);
    if (onHero && !ready) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.warnBorder)),
        child: row,
      );
    }
    return row;
  }
}

/// Kick-start a ride, Join with a code, Plan a trip (same keys and actions as the v3.62 Home). The two small buttons
/// stack on a narrow card or at large text.
class V3RideButtons extends StatelessWidget {
  const V3RideButtons({super.key, required this.onHero});
  final bool onHero;
  @override
  Widget build(BuildContext context) {
    final kick = onHero
        ? FilledButton.icon(
            key: const Key('home_kick_start'),
            onPressed: () => RideStartView.startRide(context),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.7),
              minimumSize: const Size(48, 56),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              textStyle: AppText.title.copyWith(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            icon: const Icon(Icons.two_wheeler_rounded),
            label: Text(htT('v362.home.kick'), textAlign: TextAlign.center),
          )
        : DsButton(key: const Key('home_kick_start'), label: htT('v362.home.kick'), icon: Icons.two_wheeler_rounded, height: 52, onPressed: () => RideStartView.startRide(context));
    ButtonStyle outline() => OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: onHero ? V3Hero.onHero : null,
          backgroundColor: onHero ? V3Hero.glass() : null,
          side: onHero ? BorderSide(color: V3Hero.glassBorder()) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        );
    final join = OutlinedButton(key: const Key('home_join_code'), onPressed: () => showJoinRideSheet(context), style: outline(), child: Text(htT('v362.home.join'), textAlign: TextAlign.center));
    final plan = OutlinedButton(key: const Key('home_plan_trip'), onPressed: () => RideStartView.startRide(context), style: outline(), child: Text(htT('v362.home.plan'), textAlign: TextAlign.center));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      kick,
      const SizedBox(height: 10),
      LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(1) >= 1.3) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [join, const SizedBox(height: 8), plan]);
        }
        return Row(children: [Expanded(child: join), const SizedBox(width: 8), Expanded(child: plan)]);
      }),
    ]);
  }
}

/// The ride block of every Home state: "The road is calling" (normal), the ride-ready check (new rider), the T-minus
/// card with the late chips (ride today) or "Back to ride" (ride on). The safety line is in every state.
class V3RideBlock extends StatelessWidget {
  const V3RideBlock({super.key, required this.mode, required this.onHero, required this.onMenu, required this.now, this.nearbyOk = true});
  final HomeMode mode;
  final bool onHero;
  final VoidCallback onMenu;
  final DateTime now;
  final bool nearbyOk;

  TextStyle _title(BuildContext context) => AppText.headline.copyWith(fontSize: onHero ? 30 : 22, height: 1.1, fontWeight: FontWeight.w800, color: onHero ? V3Hero.onHero : null);

  @override
  Widget build(BuildContext context) {
    final next = context.watch<TripPlansService?>()?.nextTrip;
    final children = switch (mode) {
      HomeMode.rideToday when next != null => _today(context, next),
      HomeMode.rideActive => _active(context, next),
      HomeMode.newRider => _newRider(context),
      _ => _normal(context),
    };
    return Semantics(
      container: true,
      label: 'Ride now and next steps',
      child: Column(key: const Key('home_ride_now'), crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }

  Widget _titleRow(BuildContext context, String title) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Semantics(header: true, child: Text(title, style: _title(context)))),
        IconButton(
          key: const Key('home_ride_now_menu'),
          tooltip: 'Ride now card options',
          onPressed: onMenu,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(Icons.more_vert_rounded, color: onHero ? V3Hero.onHero : AppTheme.text2),
        ),
      ]);

  List<Widget> _normal(BuildContext context) => [
        _titleRow(context, htT('v362.home.rideNow.title')),
        const SizedBox(height: 6),
        V3SafetyLine(onHero: onHero),
        const SizedBox(height: 14),
        V3RideButtons(onHero: onHero),
      ];

  List<Widget> _newRider(BuildContext context) {
    final auth = context.watch<AuthService>();
    final contact = (auth.emergencyContact ?? '').trim().length >= 7;
    final bike = GarageService.shared.bikesNotifier.value.isNotEmpty;
    final steps = <(String, String, bool, VoidCallback)>[
      ('perm', 'Allow safety permissions', nearbyOk, () => PreRidePhoneCheckScreen.open(context)),
      ('contact', 'Add emergency & guardian contact', contact, () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EditProfileScreen()))),
      ('bike', 'Add your bike in Garage', bike, () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GarageScreen()))),
    ];
    final done = steps.where((s) => s.$3).length;
    final fg = onHero ? V3Hero.onHero : AppTheme.text;
    return [
      KeyedSubtree(key: const Key('home_road_ready'), child: _titleRow(context, 'Ride-ready check')),
      Text('Get road-ready · $done of ${steps.length} done', style: AppText.label.copyWith(color: onHero ? V3Hero.onHeroSoft() : null, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: done / steps.length, minHeight: 6, borderRadius: BorderRadius.circular(3), color: CoRouteBrand.amber, backgroundColor: onHero ? V3Hero.glass() : AppTheme.tint),
      const SizedBox(height: 4),
      for (final s in steps)
        if (!s.$3)
          InkWell(
            key: Key('home_ready_${s.$1}'),
            onTap: s.$4,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                Icon(Icons.radio_button_unchecked_rounded, size: 18, color: fg),
                const SizedBox(width: 8),
                Expanded(child: Text(s.$2, style: AppText.body.copyWith(color: fg, fontWeight: FontWeight.w600))),
                Icon(Icons.chevron_right_rounded, color: fg),
              ]),
            ),
          ),
      const SizedBox(height: 6),
      V3SafetyLine(onHero: onHero),
      const SizedBox(height: 14),
      V3RideButtons(onHero: onHero),
    ];
  }

  List<Widget> _active(BuildContext context, TripSummary? next) {
    final name = next?.status == TripStatus.live ? next!.name : '';
    return [
      KeyedSubtree(key: const Key('home_ride_active'), child: Text(name.isEmpty ? 'Ride live' : 'Ride live · $name', style: _title(context))),
      const SizedBox(height: 8),
      V3SafetyLine(onHero: onHero),
      const SizedBox(height: 12),
      DsButton(key: const Key('home_back_to_ride'), label: 'Back to ride', icon: Icons.map_rounded, height: 48, onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.ride)),
    ];
  }

  List<Widget> _today(BuildContext context, TripSummary trip) {
    final at = trip.scheduledAt;
    final meet = trip.meetingPointName.isNotEmpty ? trip.meetingPointName : trip.startName;
    final c = trip.counts;
    final soft = onHero ? V3Hero.onHeroSoft() : null;
    final fg = onHero ? V3Hero.onHero : null;
    Future<void> late(int eta) async {
      final r = await context.read<TripPlansService>().late(trip.tripId, eta);
      if (context.mounted) await handleTripResult(context, r, okMessage: 'The group knows you are about $eta min away.');
    }

    Future<void> cant() async {
      final r = await context.read<TripPlansService>().rsvp(trip.tripId, TripRsvp.declined);
      if (context.mounted) await handleTripResult(context, r, okMessage: '${trip.hostFirstName.isEmpty ? 'The host' : trip.hostFirstName} was told.');
    }

    return [
      Semantics(
        container: true,
        label: 'Ride today: ${trip.name}',
        child: InkWell(
          key: const Key('home_ride_today'),
          onTap: () => TripPageScreen.open(context, trip.tripId),
          borderRadius: BorderRadius.circular(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(htT('v362.home.today.tminus'), style: AppText.overline.copyWith(color: onHero ? CoRouteBrand.amber : AppTheme.accentText)),
            if (at != null) Text(HomeModes.tMinus(at, now), key: const Key('home_tminus'), style: _title(context)),
            const SizedBox(height: 4),
            Text(trip.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: fg)),
            if (at != null || meet.isNotEmpty) Text([if (at != null) 'Meet ${tripTimeLabel(at)}', if (meet.isNotEmpty) meet].join(' · '), style: AppText.label.copyWith(color: soft)),
            Text('Pack check: ${c.going} in, ${c.maybe} maybe', style: AppText.caption.copyWith(color: soft)),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      V3SafetyLine(onHero: onHero),
      const SizedBox(height: 12),
      if (trip.isHostish)
        DsButton(key: const Key('home_today_start'), label: 'Start ride', icon: Icons.play_arrow_rounded, height: 48, onPressed: () => TripStartSheet.show(context, trip))
      else ...[
        Text("I'm late", style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: fg)),
        Text(htT('v362.home.today.lateSub'), style: AppText.caption.copyWith(color: soft)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          ActionChip(key: const Key('home_late_10'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('10 min late'), onPressed: () => late(10)),
          ActionChip(key: const Key('home_late_30'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text('30 min late'), onPressed: () => late(30)),
          ActionChip(key: const Key('home_cant_make_it'), materialTapTargetSize: MaterialTapTargetSize.padded, label: const Text("Can't make it"), onPressed: cant),
        ]),
      ],
    ];
  }
}

// ---------------------------------------------------------------------------------------------- stories

/// The ring of one story: dashed amber while not opened (like lane marks; it turns once as it appears), plain when
/// seen, red for a ride that waits on the rider.
class V3StoryRing extends StatelessWidget {
  const V3StoryRing({super.key, required this.story, required this.seen, this.size = 64});
  final HomeStory story;
  final bool seen;
  final double size;

  static IconData iconOf(HomeStory s) => switch (s.kind) {
        StoryKind.liveRide => Icons.play_arrow_rounded,
        StoryKind.tripInvite => Icons.mail_outline_rounded,
        StoryKind.rideInvite => Icons.two_wheeler_rounded,
        StoryKind.clubRide => Icons.flag_outlined,
        StoryKind.crewPoll => Icons.bar_chart_rounded,
        StoryKind.award => Icons.shield_outlined,
        StoryKind.friendRide => Icons.place_outlined,
        StoryKind.patch => Icons.military_tech_outlined,
        StoryKind.starter => switch (s.targetId) {
            'crew' => Icons.groups_outlined,
            'join' => Icons.vpn_key_outlined,
            _ => Icons.military_tech_outlined,
          },
      };

  @override
  Widget build(BuildContext context) {
    final fresh = story.hasSeenState && !seen;
    final color = story.urgent ? AppTheme.sos : (fresh || story.kind == StoryKind.starter ? CoRouteBrand.amber : AppTheme.border2);
    final inner = story.kind == StoryKind.friendRide
        ? UserAvatar(label: story.title, avatarUrl: story.avatarUrl, size: size - 12)
        : Container(
            width: size - 12,
            height: size - 12,
            decoration: BoxDecoration(shape: BoxShape.circle, color: AppTheme.tint),
            child: Icon(iconOf(story), color: AppTheme.accentText, size: size * 0.4),
          );
    final ring = CustomPaint(
      size: Size.square(size),
      painter: _RingPainter(color: color, dashed: fresh && !story.urgent || story.kind == StoryKind.starter, width: story.urgent ? 3.5 : 3),
    );
    final turning = fresh && !v3NoMotion(context);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        if (turning)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (_, t, child) => Transform.rotate(angle: t * 2 * math.pi, child: child),
            child: ring,
          )
        else
          ring,
        inner,
        if (story.isNew)
          Positioned(
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: AppTheme.text, borderRadius: BorderRadius.circular(8)),
              child: Text('new', style: AppText.caption.copyWith(color: AppTheme.bg, fontWeight: FontWeight.w800, fontSize: 10)),
            ),
          ),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.dashed, required this.width});
  final Color color;
  final bool dashed;
  final double width;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = color;
    final r = Rect.fromLTWH(width / 2, width / 2, size.width - width, size.height - width);
    if (!dashed) {
      canvas.drawOval(r, p);
      return;
    }
    const n = 14;
    const sweep = 2 * math.pi / n;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(r, i * sweep, sweep * 0.6, false, p);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.dashed != dashed || old.width != width;
}

/// The row of rings ("Pack stories", one list for TalkBack). Each ring is one button: "Meena: invited you, not
/// opened yet". Rings grow at large text and the row scrolls sideways.
class V3StoryRow extends StatelessWidget {
  const V3StoryRow({super.key, required this.stories, required this.seen, required this.onTap});
  final List<HomeStory> stories;
  final Set<String> seen;
  final void Function(int index) onTap;

  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final ring = big ? 84.0 : 64.0;
    final itemW = big ? 104.0 : 80.0;
    return Semantics(
      container: true,
      label: 'Pack stories, ${stories.length} ${stories.length == 1 ? 'item' : 'items'}',
      child: SingleChildScrollView(
        key: const Key('home_stories_row'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < stories.length; i++)
            Semantics(
              button: true,
              label: HomeStories.semanticsOf(stories[i], seen: seen.contains(stories[i].id)),
              excludeSemantics: true,
              onTap: () => onTap(i),
              child: InkWell(
                key: Key('home_story_${stories[i].id}'),
                onTap: () => onTap(i),
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: itemW,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      V3StoryRing(story: stories[i], seen: seen.contains(stories[i].id), size: ring),
                      const SizedBox(height: 4),
                      Text(stories[i].title, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
                      Text(stories[i].caption, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppText.caption.copyWith(fontSize: 11)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------- level

/// The level dial (B2): verified km on the outer ring, the other rules of the next level inside, one ring per real
/// rule. The Calm layout ([bars]) shows the same rules as bars. Opens the Road cred hub. Nothing when Road cred is off.
class V3LevelCard extends StatelessWidget {
  const V3LevelCard({super.key, this.bars = false});
  final bool bars;

  static Color ringColor(int i) => i == 0 ? CoRouteBrand.amber : (i == 1 ? AppTheme.accentText : AppTheme.text2);

  @override
  Widget build(BuildContext context) {
    final s = htCred(context);
    if (s == null) return const SizedBox.shrink();
    final dial = LevelDial.from(s.level);
    final title = dial.isTop ? '${dial.name} · top level' : 'Road to ${dial.nextName}';
    final still = v3NoMotion(context);
    Widget legend(int i, DialRing r) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 5), child: Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: ringColor(i)))),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                Text(r.value, style: AppText.caption),
              ]),
            ),
          ]),
        );
    final body = TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        if (bars) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.shield_outlined, color: CoRouteBrand.amber),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
              Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
            ]),
            Text(dial.isTop ? 'You are ${dial.name}.' : 'You are ${dial.name}. ${dial.rings.length > 1 ? 'Every line fills to level up.' : 'The line fills to level up.'}', style: AppText.caption),
            const SizedBox(height: 8),
            for (var i = 0; i < dial.rings.length; i++) ...[
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
                Text(dial.rings[i].label, style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text)),
                Text(dial.rings[i].value, style: AppText.label),
              ]),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: dial.rings[i].fraction * t, minHeight: 8, borderRadius: BorderRadius.circular(4), color: ringColor(i), backgroundColor: AppTheme.tint),
              const SizedBox(height: 8),
            ],
          ]);
        }
        final dialW = MediaQuery.textScalerOf(context).scale(1) >= 1.3 ? 132.0 : 116.0;
        final painter = SizedBox(
          width: dialW,
          height: dialW,
          child: CustomPaint(
            painter: _DialPainter(fractions: dial.isTop ? const [1.0] : [for (final r in dial.rings) r.fraction * t], track: AppTheme.tint),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(26),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Lv ${dial.n}', style: AppText.headline.copyWith(fontWeight: FontWeight.w800)),
                    Text(dial.name, style: AppText.caption.copyWith(fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            ),
          ),
        );
        final info = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (dial.isTop) Text('Every rule of the top level is met.', style: AppText.caption),
          for (var i = 0; i < dial.rings.length; i++) legend(i, dial.rings[i]),
        ]);
        return LayoutBuilder(builder: (context, c) {
          if (c.maxWidth < 300) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Center(child: painter), const SizedBox(height: 12), info]);
          return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [painter, const SizedBox(width: 16), Expanded(child: info)]);
        });
      },
    );
    return Semantics(
      button: true,
      label: '${dial.semantics}. Open Road cred',
      excludeSemantics: true,
      onTap: () => RewHubScreen.open(context),
      child: DsCard(key: const Key('home_v3_level'), onTap: () => RewHubScreen.open(context), child: body),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({required this.fractions, required this.track});
  final List<double> fractions;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0, gap = 5.0;
    for (var i = 0; i < fractions.length; i++) {
      final inset = stroke / 2 + i * (stroke + gap);
      final r = Rect.fromLTWH(inset, inset, size.width - 2 * inset, size.height - 2 * inset);
      if (r.width <= 0) break;
      final base = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track;
      canvas.drawOval(r, base);
      final f = fractions[i].clamp(0.0, 1.0);
      if (f <= 0) continue;
      canvas.drawArc(r, -math.pi / 2, 2 * math.pi * f, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = V3LevelCard.ringColor(i));
    }
  }

  @override
  bool shouldRepaint(_DialPainter old) => old.track != track || old.fractions.length != fractions.length || [for (var i = 0; i < fractions.length; i++) old.fractions[i] != fractions[i]].any((x) => x);
}

// ---------------------------------------------------------------------------------------------- rides near you

/// "Rides near you": a swipe carousel of picture cards (photo when there is one, the category art when not); it snaps
/// card by card. The card opens the ride idea; "Plan a ride here" is its own button.
class V3RidesNear extends StatefulWidget {
  const V3RidesNear({super.key, required this.ranked, required this.photo, this.headers, required this.onOpen, required this.onPlan, required this.onAll, this.onMenu});
  final List<RankedDestination> ranked;
  final String? Function(Destination) photo;
  final Map<String, String>? headers;
  final void Function(RankedDestination) onOpen;
  final void Function(RankedDestination) onPlan;
  final VoidCallback onAll;
  final VoidCallback? onMenu;

  @override
  State<V3RidesNear> createState() => _V3RidesNearState();
}

class _V3RidesNearState extends State<V3RidesNear> {
  final PageController _pc = PageController(viewportFraction: 0.74);
  int _page = 0;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.ranked.take(6).toList();
    final sc = MediaQuery.textScalerOf(context);
    final height = 108 + sc.scale(16) * 1.35 * 2 + sc.scale(13) * 1.4 + 48 + 40;
    return Column(key: const Key('home_card_ridesNear'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(header: true, child: Text(htT('v362.home.near.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
            Text('Ride ideas from Explore', style: AppText.caption),
          ]),
        ),
        TextButton(key: const Key('home_near_all'), onPressed: widget.onAll, style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('See all')),
        if (widget.onMenu != null)
          IconButton(tooltip: 'Rides near you options', onPressed: widget.onMenu, constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: Icon(Icons.more_vert_rounded, color: AppTheme.text2)),
      ]),
      const SizedBox(height: 8),
      Semantics(
        container: true,
        label: 'Rides near you',
        child: SizedBox(
          height: height,
          child: PageView.builder(
            controller: _pc,
            padEnds: false,
            itemCount: items.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => Padding(padding: const EdgeInsets.only(right: 12), child: _card(context, items[i])),
          ),
        ),
      ),
      if (items.length > 1) ...[
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < items.length; i++)
              AnimatedContainer(
                duration: v3NoMotion(context) ? Duration.zero : const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _page ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(color: i == _page ? AppTheme.accentText : AppTheme.border2, borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ),
      ],
    ]);
  }

  Widget _card(BuildContext context, RankedDestination r) {
    final d = r.destination;
    final km = r.roadKm == null ? '' : ExploreRanking.nearKmLabel(r.roadKm);
    final sub = d.category.label;
    return Container(
      key: Key('home_near_${d.id}'),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppTheme.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          label: '${d.name}${km.isEmpty ? '' : ', $km'}, $sub. Open ride idea',
          excludeSemantics: true,
          onTap: () => widget.onOpen(r),
          child: InkWell(
            onTap: () => widget.onOpen(r),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 108,
                child: Stack(children: [
                  Positioned.fill(child: LayoutBuilder(builder: (_, b) => DestinationImage(destination: d, photoUrl: widget.photo(d), headers: widget.headers, width: b.maxWidth, height: b.maxHeight, borderRadius: BorderRadius.zero))),
                  if (km.isNotEmpty)
                    Positioned(
                      left: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: CoRouteBrand.ink.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(10)),
                        child: Text(km, style: AppText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w800, fontSize: 16)),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                ]),
              ),
            ]),
          ),
        ),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: FilledButton.tonal(
            key: Key('home_near_plan_${d.id}'),
            onPressed: () => widget.onPlan(r),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            child: const Text('Plan a ride here', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------- miles, bike

/// "Miles in the bank": km and rides (the same totals as the profile header) and the weekly riding streak. Distance
/// and rides only: no speed, no ranking.
class V3MilesCard extends StatelessWidget {
  const V3MilesCard({super.key, required this.miles, this.streakWeeks = 0, this.onMenu});
  final HomeMiles miles;
  final int streakWeeks;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final rides = miles.rides == 1 ? '1 ride' : '${miles.rides} rides';
    final km = fmtThousands(miles.km);
    final streak = streakWeeks > 0 ? '$streakWeeks-week riding streak' : '';
    final label = miles.hasAny ? 'Your miles: $km km, $rides${streakWeeks > 0 ? ', a $streakWeeks week riding streak' : ''}' : 'Your miles: no rides yet';
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: DsCard(
        key: const Key('home_card_stats'),
        child: !miles.hasAny
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Miles in the bank: 0 km', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text('Your first ride starts the odometer.', style: AppText.caption),
              ])
            : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Miles in the bank', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
                    Text.rich(
                      key: const Key('home_stats_km'),
                      TextSpan(children: [
                        TextSpan(text: km, style: AppText.headline.copyWith(fontSize: 30, fontWeight: FontWeight.w800)),
                        TextSpan(text: ' km', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    Text([rides, if (streak.isNotEmpty) streak].join(' · '), key: const Key('home_stats_rides'), style: AppText.caption),
                  ]),
                ),
                if (streakWeeks > 0) ...[
                  const SizedBox(width: 8),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (var i = 0; i < 8; i++)
                      Container(
                        width: 10,
                        height: 22,
                        margin: const EdgeInsets.only(left: 3),
                        decoration: BoxDecoration(color: i >= 8 - streakWeeks.clamp(0, 8) ? AppTheme.accentText : AppTheme.tint, borderRadius: BorderRadius.circular(3)),
                      ),
                  ]),
                ],
              ]),
      ),
    );
  }
}

/// The bike as chips: usable range, crash detection, helmet intercom, and Garage (same readings as BikeStatusCard).
class V3BikeCard extends StatelessWidget {
  const V3BikeCard({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService?>();
    final safety = context.watch<SafetyService?>();
    final intercom = context.watch<IntercomService?>();
    final estimate = safety?.estimatedUsableKm;
    final profile = settings?.fuelProfile;
    final range = estimate != null ? '${estimate.floor()} km' : (profile != null && profile.valid ? '${profile.rangeKm.floor()} km full' : 'not set');
    final crashOn = settings?.crashDetection ?? true;
    final talk = intercom != null && intercom.isVoiceOn;
    void garage() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GarageScreen()));
    return ValueListenableBuilder(
      valueListenable: GarageService.shared.activeBikeNotifier,
      builder: (context, bike, _) {
        final name = bike == null ? 'Your bike' : (bike.name.isNotEmpty ? bike.name : [bike.make, bike.model].where((s) => s.isNotEmpty).join(' '));
        Widget chip(IconData i, String text, {bool warn = false}) => Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: warn ? AppTheme.warnTint : AppTheme.tint, borderRadius: BorderRadius.circular(20), border: warn ? Border.all(color: AppTheme.warnBorder) : null),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(i, size: 16, color: warn ? AppTheme.warnText : AppTheme.accentText),
                const SizedBox(width: 6),
                Flexible(child: Text(text, style: AppText.label.copyWith(color: warn ? AppTheme.warnText : AppTheme.text, fontWeight: FontWeight.w700))),
              ]),
            );
        return Semantics(
          container: true,
          label: 'Bike status: usable range $range, crash detection ${crashOn ? 'on' : 'off'}, helmet intercom ${talk ? 'on' : 'off'}',
          child: DsCard(
            key: const Key('home_card_bike'),
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const BikeDetailsOncePrompt(),
              Row(children: [
                Icon(Icons.two_wheeler_rounded, color: AppTheme.accentText),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: Text(name.isEmpty ? 'Your bike' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                Flexible(
                  flex: 2,
                  child: TextButton(
                    key: const Key('home_bike_garage'),
                    onPressed: garage,
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: Text(bike == null ? 'Add your bike' : 'Garage', maxLines: 2, textAlign: TextAlign.end),
                  ),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  chip(Icons.local_gas_station_outlined, 'Range $range'),
                  chip(Icons.verified_user_outlined, 'Crash detection ${crashOn ? 'On' : 'Off'}', warn: !crashOn),
                  chip(Icons.headset_mic_outlined, 'Intercom ${talk ? 'On' : 'Off'}'),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// The small capital section label of the Calm layout ("COMING UP", "YOUR ROAD", "GO SOMEWHERE").
class V3Band extends StatelessWidget {
  const V3Band(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Semantics(header: true, child: Text(text.toUpperCase(), style: AppText.overline.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.w800))),
      );
}
