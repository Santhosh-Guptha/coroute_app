import 'package:flutter/material.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart';
import '../../core/ui/ui.dart';
import '../../core/widgets/devmonks_branding.dart';
import '../../domain/road_cred/rp_values.dart';
import '../onboarding/onboarding_screen.dart';
import '../onboarding/permissions_screen.dart';
import '../onboarding/welcome_screen.dart';
import '../rider/rider_home_screen.dart';
import '../road_cred/road_cred_widgets.dart' show rcSafetyLine, rcT;
import 'os_widgets_v362.dart';
import 'settings_v362_screens.dart';

/// v3.62 wave 6 signed-out and first-day screens (boards Start_Splash, Start_Welcome, Start_Points, Start_Ready),
/// shown only with `redesignV362` on. The switches are read from the saved copy until a sign-in fetches them, so a
/// fresh install shows the v3.58 screens until then.

/// Start_Splash: the mark, the name, the line, "Wheels up in a sec". Static, like the v3.58 splash (no animation,
/// no minimum time): [SplashScreen] still moves on as soon as the account is known.
class StartSplashV362 extends StatelessWidget {
  const StartSplashV362({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('start_splash_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Space.s24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CoRouteAppIcon(size: 88, semanticLabel: null),
                  const SizedBox(height: Space.s24),
                  const CoRouteWordmark(fontSize: 34),
                  const SizedBox(height: Space.s4),
                  Text(AppConstants.appTagline, textAlign: TextAlign.center, style: AppText.body.copyWith(color: AppTheme.textMuted)),
                  const SizedBox(height: Space.s16),
                  const OsLaneMarks(),
                  const SizedBox(height: Space.s8),
                  Text(osT('v362.start.splash.line'), style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
          const Padding(padding: EdgeInsets.only(bottom: Space.s24), child: DevMonksBadge()),
        ]),
      ),
    );
  }
}

/// One Start_Welcome slide.
class _Slide {
  const _Slide({required this.icon, required this.kicker, required this.title, required this.body, this.chips = const [], this.extra});
  final IconData icon;
  final String kicker;
  final String title;
  final String body;
  final List<(IconData, String)> chips;
  final String? extra;
}

/// Start_Welcome (three slides) and, with `roadCred` on, Start_Points as the fourth. Skip and the last slide's
/// "Get started" run the same [onGo] as the v3.58 Welcome (it marks onboarding done and opens sign-up or sign-in).
class StartWelcomeV362 extends StatefulWidget {
  const StartWelcomeV362({super.key, required this.onGo});

  /// `register: true` opens the create-account form, false sign-in.
  final void Function(bool register) onGo;

  @override
  State<StartWelcomeV362> createState() => _StartWelcomeV362State();
}

class _StartWelcomeV362State extends State<StartWelcomeV362> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  List<_Slide> get _slides => [
        _Slide(
          icon: Icons.health_and_safety_outlined,
          kicker: osT('v362.start.s1.kicker'),
          title: '${WelcomeScreen.headline1} ${WelcomeScreen.headline2}',
          body: WelcomeScreen.valueLine,
          extra: OnboardingScreen.pages[2].line, // "Hold SOS to alert your group and family."
        ),
        _Slide(
          icon: Icons.groups_outlined,
          kicker: osT('v362.start.s2.kicker'),
          title: osT('v362.start.s2.title'),
          body: '${OnboardingScreen.pages[0].line} ${OnboardingScreen.pages[1].line}',
          chips: [
            (Icons.headset_mic_outlined, osT('v362.start.s2.chip1')),
            (Icons.share_location_outlined, osT('v362.start.s2.chip2')),
            (Icons.shield_outlined, osT('v362.start.s2.chip3')),
          ],
        ),
        _Slide(
          icon: Icons.explore_outlined,
          kicker: osT('v362.start.s3.kicker'),
          title: osT('v362.start.s3.title'),
          body: osT('v362.start.s3.body'),
          chips: [
            (Icons.route_outlined, osT('v362.start.s3.chip1')),
            (Icons.local_gas_station_outlined, osT('v362.start.s3.chip2')),
            (Icons.groups_2_outlined, osT('v362.start.s3.chip3')),
          ],
        ),
      ];

  void _next(int count) {
    if (_page >= count - 1) {
      widget.onGo(true);
    } else {
      _pages.nextPage(duration: Motion.screen, curve: Motion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    final points = osCredOn(context);
    final count = _slides.length + (points ? 1 : 0);
    final last = _page >= count - 1;
    return Scaffold(
      key: const Key('start_welcome_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 520,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
              child: Row(children: [
                const CoRouteAppIcon(size: 32, semanticLabel: null),
                const SizedBox(width: 8),
                const Flexible(child: CoRouteWordmark(fontSize: 20)),
                const Spacer(),
                TextButton(
                  key: const Key('start_welcome_skip'),
                  onPressed: () => widget.onGo(true),
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  child: Text(osT('v362.start.skip')),
                ),
              ]),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  for (final s in _slides) _SlideBody(slide: s),
                  if (points) const _PointsSlide(),
                ],
              ),
            ),
            Semantics(
              label: osT('v362.start.slide', {'n': _page + 1, 'total': count}),
              excludeSemantics: true,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < count; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 22 : 7,
                    height: 7,
                    decoration: BoxDecoration(color: i == _page ? AppTheme.warning : AppTheme.border2, borderRadius: BorderRadius.circular(4)),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: DsButton(
                key: const Key('welcome_get_started'),
                label: last ? WelcomeScreen.getStarted : osT('v362.start.next'),
                icon: Icons.arrow_forward_rounded,
                onPressed: () => _next(count),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: DsButton(key: const Key('welcome_sign_in'), label: WelcomeScreen.haveAccount, tone: DsButtonTone.outline, fontSize: 15, onPressed: () => widget.onGo(false)),
            ),
            const OsCall112(buttonKey: Key('welcome_call_112')),
          ]),
        ),
      ),
    );
  }
}

class _SlideBody extends StatelessWidget {
  const _SlideBody({required this.slide});
  final _Slide slide;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The art: a road with lane marks on the brand colour and the slide's icon.
        Container(
          height: 150,
          decoration: BoxDecoration(color: AppTheme.brand, borderRadius: Radii.xlAll),
          child: Stack(children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 26,
              child: Center(child: OsLaneMarks(color: AppTheme.warning)),
            ),
            Center(child: Icon(slide.icon, size: 64, color: Colors.white)),
          ]),
        ),
        const SizedBox(height: Space.s16),
        Text(slide.kicker.toUpperCase(), style: AppText.overline.copyWith(color: AppTheme.warnText, letterSpacing: 0.8)),
        const SizedBox(height: 4),
        Semantics(header: true, child: Text(slide.title, style: AppText.headline.copyWith(fontSize: 30, height: 1.15))),
        const SizedBox(height: Space.s8),
        Text(slide.body, style: AppText.body.copyWith(color: AppTheme.textMuted, fontSize: 16)),
        if (slide.extra != null) ...[
          const SizedBox(height: Space.s12),
          DsCard(
            tinted: true,
            child: Row(children: [
              Icon(Icons.sos_rounded, color: AppTheme.sos),
              const SizedBox(width: 10),
              Expanded(child: Text(slide.extra!, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
            ]),
          ),
        ],
        if (slide.chips.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final (i, t) in slide.chips) InfoPill(icon: i, text: t)]),
        ],
      ]),
    );
  }
}

/// Start_Points ("Miles in the bank"), only with `roadCred` on. The values are the gateway's (the offline copy of
/// `POINTS`; the rider is not signed in yet), not the board's; the board's "Smooth, steady riding" is left out (no
/// such reason exists: speed and riding style never earn points).
class _PointsSlide extends StatelessWidget {
  const _PointsSlide();

  static final List<RpWay> ways = RpValues.ways.take(4).toList();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: const Key('start_points_v362'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OsHero(kicker: osT('v362.start.points.kicker'), title: osT('v362.start.points.title'), sub: osT('v362.start.points.body'), icon: Icons.military_tech_rounded),
        OsSection(title: osT('v362.start.points.earn'), children: [
          for (final w in ways)
            OsRow(icon: Icons.add_road_rounded, title: w.title, sub: w.sub, trailing: OsChip('${w.amount} RP', tone: OsChipTone.needed)),
        ]),
        const SizedBox(height: Space.s12),
        Semantics(header: true, child: DsSectionHeader(osT('v362.start.points.unlocks'))),
        const SizedBox(height: Space.s8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          InfoPill(icon: Icons.style_outlined, text: osT('v362.start.points.u1')),
          InfoPill(icon: Icons.approval_outlined, text: osT('v362.start.points.u2')),
          InfoPill(icon: Icons.speed_outlined, text: osT('v362.start.points.u3')),
        ]),
        const SizedBox(height: Space.s12),
        Text('${rcT('v362.rc.fair.speed')} $rcSafetyLine', style: AppText.caption),
      ]),
    );
  }
}

/// Start_Ready ("Ready to roll"): shown once after a new account signs in (the create-account form signed in at once,
/// or a first Google sign-in finished its safety details), never for admins. The next steps open the existing
/// permissions screen and the look picker; "Go to Home" replaces this screen with Home, as the sign-in screen did.
/// No Road points or patch here: `setup_step` has no caller on the gateway yet.
class StartReadyScreen extends StatelessWidget {
  const StartReadyScreen({super.key, this.name = ''});
  final String name;

  void _home(BuildContext context) => Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => const RiderHomeScreen()));

  @override
  Widget build(BuildContext context) {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _home(context);
      },
      child: Scaffold(
        key: const Key('start_ready_v362'),
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: ContentWidth(
            maxWidth: 560,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), children: [
                  OsHero(
                    kicker: osT('v362.start.ready.kicker'),
                    title: first.isEmpty ? osT('v362.start.ready.titleNoName') : osT('v362.start.ready.title', {'name': first}),
                    sub: osT('v362.start.ready.sub'),
                    icon: Icons.sports_motorsports_outlined,
                  ),
                  OsSection(title: osT('v362.start.ready.next'), children: [
                    OsRow(
                      key: const Key('start_ready_gear'),
                      icon: Icons.verified_user_outlined,
                      title: osT('v362.start.ready.gear'),
                      sub: osT('v362.start.ready.gearSub'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PermissionsScreen())),
                    ),
                    OsRow(
                      key: const Key('start_ready_paint'),
                      icon: Icons.palette_outlined,
                      title: osT('v362.start.ready.paint'),
                      sub: osT('v362.start.ready.paintSub'),
                      onTap: () => StartThemeScreen.open(context),
                    ),
                  ]),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: DsButton(key: const Key('start_ready_home'), label: osT('v362.start.ready.home'), icon: Icons.home_rounded, onPressed: () => _home(context)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
