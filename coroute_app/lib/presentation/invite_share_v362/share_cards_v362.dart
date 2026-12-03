import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../core/theme/app_palette.dart';
import '../../core/ui/coroute_logo.dart';
import '../../domain/share/share_v362.dart';
import '../../domain/social/club_fields.dart';
import '../clubs_v362/club_widgets_v362.dart';
import '../share/share_card_renderers.dart';

/// v3.62 wave 4 share cards (boards Share_Templates, Share_FunTemplates, Share_ClubTemplates, Share_InviteTemplates,
/// Share_ClubStamp): every template drawn in Flutter at a fixed 540-wide canvas and scaled to the card size, so the
/// picture is the same on every phone and at every text size (the card ignores the phone's text scale: it is an
/// image). Captured with a RepaintBoundary and sent through ShareKitService.share, the existing path.
///
/// Rules drawn here: the route comes in already trimmed (500 m at both ends, private places cut out); no speed figure
/// anywhere; the meet-up point is a place name; clock time only when the rider turned it on (ride recaps); the CoRoute
/// mark is never stretched or recoloured (it can be hidden). Card artwork uses the brand and share-card palettes, the
/// same on a light or dark phone.
class StudioCard extends StatelessWidget {
  const StudioCard({
    super.key,
    required this.facts,
    required this.config,
    this.trail = const [],
    this.trailBreaks = const {},
    this.look,
    this.clubPhotoUrl,
    this.now,
  });

  final StudioFacts facts;
  final StudioConfig config;

  /// Already trimmed by TripCardPrivacy.sanitizeTrail.
  final List<LatLng> trail;
  final Set<int> trailBreaks;
  final ClubLook? look;
  final String? clubPhotoUrl;

  /// For the countdown (tests pass a fixed time).
  final DateTime? now;

  static const double baseW = 540;

  /// v3.62 wave 4: wide sizes (landscape 1.91:1) get a wider canvas instead of a shorter one, so every template
  /// keeps at least this much height and nothing overflows; the card is scaled to its size either way.
  static const double minH = 540;

  @override
  Widget build(BuildContext context) {
    final aspect = config.size.aspect;
    final h = baseW / aspect < minH ? minH : baseW / aspect;
    final w = h * aspect < baseW ? baseW : h * aspect;
    final k = _K(this, w, h);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: Semantics(
        label: 'Share card preview: ${config.template.label}',
        image: true,
        excludeSemantics: true,
        child: AspectRatio(
          aspectRatio: config.size.aspect,
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: w,
              height: h,
              child: ClipRect(
                child: DefaultTextStyle(
                  style: TextStyle(color: k.fg, fontFamily: k.fontFamily, fontSize: 22, height: 1.15),
                  child: Stack(children: [
                    Positioned.fill(child: _body(k)),
                    for (final (i, s) in _stickerTexts().indexed) _sticker(k, s, i),
                    if (config.stampOn && facts.hasClub && !_stampIsHero) _stamp(k),
                    // "Add join link and QR" (Share_SizeExport): invites only, so friends can tap or scan in.
                    if (config.addJoinLink && facts.link.isNotEmpty && config.template != StudioTemplate.qrJoin)
                      Positioned(
                        right: 18,
                        top: 18,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(10)),
                          child: QrCodeWidget(data: facts.link, size: 96),
                        ),
                      ),
                    if (config.showMark) Positioned(right: 18, bottom: 14, child: _Mark(color: k.fg)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _stampIsHero => config.template == StudioTemplate.clubStampPoster || config.template == StudioTemplate.clubRideInvite;

  List<String> _stickerTexts() => [for (final s in config.stickers) ?s.textFor(facts)];

  Widget _sticker(_K k, String text, int i) {
    final top = i.isEven;
    return Positioned(
      left: 18.0 + (i ~/ 2) * 8,
      top: top ? 70.0 + i * 26 : null,
      bottom: top ? null : 60.0 + i * 26,
      child: Transform.rotate(
        angle: (i.isEven ? -4 : 3) * math.pi / 180,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: CoRouteBrand.amber, borderRadius: BorderRadius.circular(16)),
          child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
        ),
      ),
    );
  }

  Widget _stamp(_K k) {
    final s = k.w * config.stampSize / 100;
    final pad = 16.0;
    final pos = switch (config.stampCorner) {
      StampCorner.topLeft => Offset(pad, pad),
      StampCorner.topRight => Offset(k.w - s - pad, pad),
      StampCorner.centre => Offset((k.w - s) / 2, (k.h - s) / 2),
      StampCorner.bottomLeft => Offset(pad, k.h - s - pad - 30),
      StampCorner.bottomRight => Offset(k.w - s - pad, k.h - s - pad - 30),
    };
    return Positioned(left: pos.dx, top: pos.dy, child: _stampWidget(k, s, config.stampTilt));
  }

  Widget _stampWidget(_K k, double size, double tilt) =>
      ExcludeSemantics(child: ClubStamp(name: facts.clubName, photoUrl: clubPhotoUrl, size: size, tilt: tilt, look: look, ink: k.ink));

  Widget _body(_K k) => switch (config.template) {
        StudioTemplate.classicPhoto => _classicPhoto(k),
        StudioTemplate.mapOnly => _mapOnly(k),
        StudioTemplate.statsStrip => _statsStrip(k),
        StudioTemplate.routePoster => _routePoster(k),
        StudioTemplate.minimal => _minimal(k),
        StudioTemplate.polaroid => _polaroid(k),
        StudioTemplate.groupPhoto => _groupPhoto(k),
        StudioTemplate.nightRide => _nightRide(k),
        StudioTemplate.boardingPass => _boardingPass(k),
        StudioTemplate.filmStrip => _filmStrip(k),
        StudioTemplate.odometer => _odometer(k),
        StudioTemplate.roadSign => _roadSign(k),
        StudioTemplate.stickerBomb => _stickerBomb(k),
        StudioTemplate.clubStampPoster => _clubStampPoster(k),
        StudioTemplate.coverHero => _coverHero(k),
        StudioTemplate.rulesTeaser => _rulesTeaser(k),
        StudioTemplate.qrJoin => _qrJoin(k),
        StudioTemplate.nextRidePoster => _nextRidePoster(k),
        StudioTemplate.welcomeMembers => _welcome(k),
        StudioTemplate.monthlyRecap => _monthlyRecap(k),
        StudioTemplate.dateBadge => _dateBadge(k),
        StudioTemplate.routeMapInvite => _routeMapInvite(k),
        StudioTemplate.joinWithCode => _joinWithCode(k),
        StudioTemplate.countdown => _countdown(k),
        StudioTemplate.meetupPoint => _meetup(k),
        StudioTemplate.clubRideInvite => _clubRideInvite(k),
      };

  // ---------------------------------------------------------------- shared pieces

  String get _title => config.title.isEmpty ? 'Miles conquered' : config.title;

  /// "SUN 1 DEC · DECCAN RIDERS CLUB" from the Text tab's switches.
  String _meta({bool upper = true}) {
    final d = facts.date;
    final parts = [
      if (config.showDate && d != null) _day(d, withTime: config.clockTime),
      if (config.showPlace && facts.routeLine.isNotEmpty) facts.routeLine,
      if (config.showRiders && facts.riders >= 2) 'Pack of ${facts.riders}',
      if (config.showClub && facts.hasClub) facts.clubName,
    ];
    final s = parts.join(' · ');
    return upper ? s.toUpperCase() : s;
  }

  List<(String, String)> _stats() => [
        for (final s in config.stats)
          if (facts.statValue(s).isNotEmpty) (facts.statValue(s), config.riderWords ? s.riderWord : s.label),
      ];

  TextAlign get _align => switch (config.align) {
        StudioAlign.left => TextAlign.left,
        StudioAlign.centre => TextAlign.center,
        StudioAlign.right => TextAlign.right,
      };

  CrossAxisAlignment get _cross => switch (config.align) {
        StudioAlign.left => CrossAxisAlignment.start,
        StudioAlign.centre => CrossAxisAlignment.center,
        StudioAlign.right => CrossAxisAlignment.end,
      };

  double get _titleSize => 34.0 + config.textSize * 6;

  Widget _titleText(_K k, {double? size, Color? color, int lines = 2}) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: switch (config.align) { StudioAlign.left => Alignment.centerLeft, StudioAlign.centre => Alignment.center, StudioAlign.right => Alignment.centerRight },
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: k.w - 48),
          child: Text(_title, maxLines: lines, textAlign: _align, style: k.titleStyle(size ?? _titleSize, color: color)),
        ),
      );

  Widget _small(String text, _K k, {double size = 18, Color? color, FontWeight weight = FontWeight.w700, double spacing = 0.5}) =>
      Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: _align, style: TextStyle(fontSize: size, fontWeight: weight, color: color ?? k.fg, letterSpacing: spacing));

  Widget _statRow(_K k, {Color? color, double valueSize = 38}) {
    final st = _stats();
    if (st.isEmpty) return const SizedBox.shrink();
    return Row(children: [
      for (final (v, l) in st)
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(v, style: TextStyle(fontSize: valueSize, fontWeight: FontWeight.w800, color: color ?? k.fg))),
            Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: (color ?? k.fg).withValues(alpha: 0.8))),
          ]),
        ),
    ]);
  }

  Widget _photo(_K k, {double? width, double? height}) => _CardPhoto(config: config, width: width, height: height);

  Widget _shade(_K k) => Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [CoRouteBrand.ink.withValues(alpha: config.shade / 250), CoRouteBrand.ink.withValues(alpha: config.shade / 100 * (config.photoBehindText / 100))],
          ),
        ),
      );

  Widget _route(_K k, {Color? line}) => trail.length < 2
      ? CustomPaint(painter: _SoftRoadPainter(color: (line ?? k.accent).withValues(alpha: 0.7)))
      : TrimmedRouteSketch(points: trail, breaks: trailBreaks, lineColor: line ?? k.accent, highlightColor: k.fg.withValues(alpha: 0.6), dotColor: CoRouteBrand.amber, strokeWidth: 7);

  Widget _pad(Widget child) => Padding(padding: const EdgeInsets.fromLTRB(24, 24, 24, 44), child: child);

  /// Places the title where the Text tab puts it (top / middle / bottom; over photo = middle on photo cards).
  Widget _positioned(Widget head, Widget rest) => switch (config.titlePosition) {
        TitlePosition.top => Column(crossAxisAlignment: _cross, children: [head, const Spacer(), rest]),
        TitlePosition.middle || TitlePosition.overPhoto => Column(crossAxisAlignment: _cross, children: [const Spacer(), head, const Spacer(), rest]),
        TitlePosition.bottom => Column(crossAxisAlignment: _cross, children: [const Spacer(), head, const SizedBox(height: 12), rest]),
      };

  // ---------------------------------------------------------------- Share_Templates

  Widget _classicPhoto(_K k) => Stack(fit: StackFit.expand, children: [
        _photo(k),
        _shade(k),
        _pad(_positioned(
          Column(crossAxisAlignment: _cross, mainAxisSize: MainAxisSize.min, children: [
            if (_meta().isNotEmpty) _small(_meta(), k, size: 16, color: CoRouteBrand.paper),
            _titleText(k, color: CoRouteBrand.paper),
            if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, color: CoRouteBrand.paper, weight: FontWeight.w600),
          ]),
          _statRow(k, color: CoRouteBrand.paper),
        )),
      ]);

  Widget _mapOnly(_K k) => Container(
        color: k.bg,
        child: Stack(fit: StackFit.expand, children: [
          Padding(padding: const EdgeInsets.fromLTRB(40, 90, 40, 120), child: _route(k)),
          _pad(Column(crossAxisAlignment: _cross, children: [
            _titleText(k, size: 40),
            if (_meta().isNotEmpty) _small(_meta(), k, size: 16),
            const Spacer(),
            _small([facts.distanceText, facts.rideTimeText].where((s) => s.isNotEmpty).join(' · '), k, size: 22),
          ])),
        ]),
      );

  Widget _statsStrip(_K k) => Container(
        color: k.bg,
        child: Column(children: [
          Expanded(flex: 3, child: Stack(fit: StackFit.expand, children: [_photo(k), _shade(k), _pad(Align(alignment: Alignment.bottomLeft, child: _titleText(k, color: CoRouteBrand.paper)))])),
          Expanded(flex: 2, child: Padding(padding: const EdgeInsets.fromLTRB(24, 16, 24, 40), child: Center(child: _statRow(k)))),
        ]),
      );

  Widget _routePoster(_K k) => Container(
        color: k.accent,
        child: Stack(fit: StackFit.expand, children: [
          Padding(padding: const EdgeInsets.fromLTRB(60, 120, 60, 140), child: _route(k, line: k.bgOnAccent)),
          _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _small(_meta(), k, size: 16, color: k.bgOnAccent),
            FittedBox(fit: BoxFit.scaleDown, child: Text(facts.to.isEmpty ? _title.toUpperCase() : facts.to.toUpperCase(), style: k.titleStyle(76, color: k.bgOnAccent))),
            const Spacer(),
            _small([facts.distanceText, if (facts.riders >= 2) 'Pack of ${facts.riders}'].where((s) => s.isNotEmpty).join('  '), k, size: 26, color: k.bgOnAccent),
          ])),
        ]),
      );

  Widget _minimal(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: _cross, children: [
          if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, weight: FontWeight.w600) else _small(_title, k, size: 20),
          const Spacer(),
          FittedBox(fit: BoxFit.scaleDown, child: Text(facts.distanceText.isEmpty ? '${facts.riders}' : facts.distanceText, style: k.titleStyle(110))),
          if (facts.routeLine.isNotEmpty && config.showPlace) _small(facts.routeLine, k, size: 20),
          const Spacer(),
        ])),
      );

  Widget _polaroid(_K k) => Container(
        color: k.bg,
        padding: const EdgeInsets.fromLTRB(40, 40, 40, 50),
        child: Transform.rotate(
          angle: -2 * math.pi / 180,
          child: Container(
            color: CoRouteBrand.paper,
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _photo(k)),
              const SizedBox(height: 10),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_title, style: const TextStyle(fontSize: 30, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, color: CoRouteBrand.ink))),
              if (config.caption.isNotEmpty) Text(config.caption, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontStyle: FontStyle.italic, color: CoRouteBrand.ink)),
            ]),
          ),
        ),
      );

  Widget _groupPhoto(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: _cross, children: [
          _titleText(k, size: 42),
          const SizedBox(height: 12),
          Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(18), child: _photo(k))),
          const SizedBox(height: 12),
          // v3.62 wave 4: the stamp sits beside the line (not above it) so landscape cards keep room for the photo.
          Row(children: [
            Expanded(child: _small(_meta(upper: false), k, size: 18)),
            if (facts.hasClub && config.stampOn) _stampWidget(k, 90, config.stampTilt),
          ]),
        ])),
      );

  Widget _nightRide(_K k) => Container(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [ShareCardPalette.journeyStoryTop, CoRouteBrand.ink])),
        child: Stack(fit: StackFit.expand, children: [
          Padding(padding: const EdgeInsets.fromLTRB(50, 140, 50, 140), child: _route(k, line: CoRouteBrand.amber)),
          _pad(Column(crossAxisAlignment: _cross, children: [
            _small('NIGHT RIDE', k, size: 18, color: CoRouteBrand.amber, spacing: 3),
            _titleText(k, color: CoRouteBrand.paper),
            const Spacer(),
            if (facts.distanceText.isNotEmpty) Text(facts.distanceText, style: k.titleStyle(64, color: CoRouteBrand.paper)),
            _small('after dark', k, size: 20, color: CoRouteBrand.paper),
          ])),
        ]),
      );

  // ---------------------------------------------------------------- Share_FunTemplates

  static String _code3(String place) {
    final letters = place.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
    return letters.length >= 3 ? letters.substring(0, 3) : letters;
  }

  Widget _boardingPass(_K k) => Container(
        color: k.bg,
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 48),
        child: Container(
          decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(22)),
          padding: const EdgeInsets.all(22),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: CoRouteBrand.ink),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(facts.riders >= 2 ? 'RIDING PASS · PACK OF ${facts.riders}' : 'RIDING PASS', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 2, color: CoRouteBrand.teal)),
              const Spacer(),
              Row(children: [
                Expanded(child: _passEnd(facts.from)),
                const Icon(Icons.two_wheeler_rounded, size: 44, color: CoRouteBrand.amber),
                Expanded(child: _passEnd(facts.to, right: true)),
              ]),
              const Spacer(),
              const Divider(color: ShareCardPalette.lightRule, thickness: 2),
              Wrap(spacing: 28, runSpacing: 8, children: [
                if (config.clockTime && facts.date != null) _passField('Wheels up', _time(facts.date!)),
                if (facts.distanceText.isNotEmpty) _passField('Miles', facts.distanceText),
                if (facts.stops > 0) _passField('Chai stops', '${facts.stops}'),
              ]),
            ]),
          ),
        ),
      );

  Widget _passEnd(String place, {bool right = false}) => Column(crossAxisAlignment: right ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        FittedBox(fit: BoxFit.scaleDown, child: Text(_code3(place).isEmpty ? '---' : _code3(place), style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w800, color: CoRouteBrand.ink))),
        Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: CoRouteBrand.ink)),
      ]);

  Widget _passField(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(fontSize: 14, color: ShareCardPalette.ridgeDeep)),
        Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
      ]);

  Widget _filmStrip(_K k) => Container(
        color: CoRouteBrand.ink,
        padding: const EdgeInsets.fromLTRB(26, 26, 26, 48),
        child: Column(children: [
          for (var i = 0; i < 3; i++) ...[
            Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: CoRouteBrand.paper, width: 4)), child: _photo(k))),
            const SizedBox(height: 10),
          ],
          FittedBox(fit: BoxFit.scaleDown, child: Text(_title, style: k.titleStyle(34, color: CoRouteBrand.paper))),
          _small([facts.distanceText, if (facts.riders >= 2) 'Pack of ${facts.riders}'].where((s) => s.isNotEmpty).join(' · '), k, size: 18, color: CoRouteBrand.paper),
        ]),
      );

  Widget _odometer(_K k) {
    final tenths = (facts.distanceKm * 10).round().clamp(0, 99999);
    final digits = tenths.toString().padLeft(5, '0').split('');
    return Container(
      color: CoRouteBrand.ink,
      child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
        _small('MILES CONQUERED', k, size: 18, color: CoRouteBrand.amber, spacing: 3),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, d) in digits.indexed)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(color: i == digits.length - 1 ? CoRouteBrand.amber : ShareCardPalette.asphalt, borderRadius: BorderRadius.circular(10)),
                child: Text(d, style: TextStyle(fontSize: 72, fontWeight: FontWeight.w800, color: i == digits.length - 1 ? CoRouteBrand.ink : CoRouteBrand.paper)),
              ),
          ]),
        ),
        _small('km · tenths in amber', k, size: 16, color: CoRouteBrand.paper),
        const Spacer(),
        if (facts.rideTimeText.isNotEmpty) _small('${facts.rideTimeText} in the saddle', k, size: 22, color: CoRouteBrand.paper),
      ])),
    );
  }

  Widget _roadSign(_K k) => Container(
        color: k.bg,
        child: _pad(Column(children: [
          // v3.62 wave 4: the sign scales down on short (landscape) cards instead of overflowing.
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.all(50),
                  child: Transform.rotate(
                    angle: math.pi / 4,
                    child: Container(
                      width: 230,
                      height: 230,
                      decoration: BoxDecoration(color: CoRouteBrand.amber, border: Border.all(color: CoRouteBrand.ink, width: 10), borderRadius: BorderRadius.circular(18)),
                      alignment: Alignment.center,
                      child: Transform.rotate(
                        angle: -math.pi / 4,
                        child: const Text('TWISTIES\nAHEAD', textAlign: TextAlign.center, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: CoRouteBrand.ink)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(10), border: Border.all(color: CoRouteBrand.ink, width: 4)),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text([facts.to.toUpperCase(), facts.distanceText].where((s) => s.isNotEmpty).join(' '), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
            ),
          ),
        ])),
      );

  Widget _stickerBomb(_K k) => Stack(fit: StackFit.expand, children: [
        _photo(k),
        _shade(k),
        _pad(Wrap(spacing: 10, runSpacing: 14, children: [
          for (final s in StudioSticker.availableFor(facts))
            if (!config.stickers.contains(s))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: CoRouteBrand.amber, width: 3)),
                child: Text(s.textFor(facts)!, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
              ),
          if (config.caption.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(color: CoRouteBrand.amber, borderRadius: BorderRadius.circular(18)),
              child: Text(config.caption, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
            ),
        ])),
      ]);

  Widget _clubStampPoster(_K k) => Container(
        color: k.bg,
        child: _pad(Column(children: [
          _small(['CLUB RIDE', if (facts.date != null) _day(facts.date!).toUpperCase()].join(' · '), k, size: 16, spacing: 2),
          const Spacer(),
          _stampWidget(k, math.min(k.w, k.h) * 0.48, config.stampTilt),
          const Spacer(),
          FittedBox(fit: BoxFit.scaleDown, child: Text(facts.riders >= 2 ? 'Pack of ${facts.riders}\nrolled out' : _title, textAlign: TextAlign.center, style: k.titleStyle(48))),
          _small([facts.routeLine, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
        ])),
      );

  // ---------------------------------------------------------------- Share_ClubTemplates

  String get _clubName => facts.clubName.isEmpty ? facts.title : facts.clubName;

  Widget _codeLine(_K k, String lead, {Color? color}) => facts.hasCode ? _small('$lead ${facts.code}', k, size: 24, color: color ?? k.fg, weight: FontWeight.w800) : const SizedBox.shrink();

  Widget _coverHero(_K k) => Stack(fit: StackFit.expand, children: [
        if (config.photoPath != null) _photo(k) else Container(decoration: BoxDecoration(gradient: LinearGradient(colors: [k.bg, k.accent], begin: Alignment.topLeft, end: Alignment.bottomRight))),
        _shade(k),
        _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Spacer(),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_clubName, style: k.titleStyle(56, color: CoRouteBrand.paper))),
          _small([if (facts.city.isNotEmpty) facts.city, if (facts.members > 0) '${facts.members} riders'].join(' · '), k, size: 20, color: CoRouteBrand.paper),
          const SizedBox(height: 10),
          _codeLine(k, 'Join the pack:', color: CoRouteBrand.amber),
        ])),
      ]);

  Widget _rulesTeaser(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small(_clubName, k, size: 18, color: k.accent),
          Text('The pack code', style: k.titleStyle(46)),
          const SizedBox(height: 10),
          for (final (i, r) in facts.rules.take(4).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((i + 1).toString().padLeft(2, '0'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: k.accent)),
                const SizedBox(width: 12),
                Expanded(child: Text(StudioText.clean(r, 80), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600))),
              ]),
            ),
          const Spacer(),
          _codeLine(k, 'Ride with us:'),
        ])),
      );

  Widget _qrJoin(_K k) => Container(
        color: CoRouteBrand.paper,
        child: _pad(Column(children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(_clubName, style: k.titleStyle(40, color: CoRouteBrand.ink))),
          _small('Scan to join the pack', k, size: 20, color: CoRouteBrand.ink),
          const Spacer(),
          QrCodeWidget(data: facts.link.isNotEmpty ? facts.link : facts.code, size: math.min(k.w, k.h) * 0.5),
          const Spacer(),
          _small('or type the code', k, size: 16, color: CoRouteBrand.ink),
          Text(facts.code, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 6, color: CoRouteBrand.ink)),
        ])),
      );

  Widget _nextRidePoster(_K k) {
    final d = facts.date;
    return Container(
      color: k.bg,
      child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _small('NEXT CLUB RIDE', k, size: 16, color: k.accent, spacing: 2),
        if (d != null) Text(_weekday(d).substring(0, 3).toUpperCase(), style: k.titleStyle(40)),
        if (d != null) FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('${d.day} ${_month(d).toUpperCase()}', style: k.titleStyle(80))),
        const Spacer(),
        if (d != null) _small('Wheels up ${_time(d)}', k, size: 24),
        if (facts.hasRoute) _small([facts.routeLine, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 20),
        if (facts.riderLimit > 0) _small('${facts.going} of ${facts.riderLimit} seats taken', k, size: 20),
        _codeLine(k, 'Code'),
      ])),
    );
  }

  Widget _welcome(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Welcome to the pack!', style: k.titleStyle(44)),
          _small('${facts.newMembers.length} new ${facts.newMembers.length == 1 ? 'rider' : 'riders'} joined ${_clubName.isEmpty ? '' : _clubName}', k, size: 20),
          const Spacer(),
          Wrap(spacing: 14, runSpacing: 14, children: [
            for (final n in facts.newMembers.take(5))
              Column(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 32, backgroundColor: k.accent, child: Text(_initials(n), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: k.bgOnAccent))),
                const SizedBox(height: 4),
                Text(n.split(' ').first, style: const TextStyle(fontSize: 18)),
              ]),
            if (facts.newMembers.length > 5) Text('+${facts.newMembers.length - 5}\nmore', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          ]),
          const Spacer(),
        ])),
      );

  Widget _monthlyRecap(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small(_clubName, k, size: 18, color: k.accent),
          Text('Monthly wrap', style: k.titleStyle(44)),
          const Spacer(),
          _statRow(k),
        ])),
      );

  // ---------------------------------------------------------------- Share_InviteTemplates

  Widget _dateBadge(_K k) {
    final d = facts.date;
    return Container(
      color: k.bg,
      child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (d != null)
          Container(
            width: 150,
            decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(18)),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Container(color: CoRouteBrand.amber, width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 6), alignment: Alignment.center, child: Text(_month(d).toUpperCase(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: CoRouteBrand.ink))),
              Text(d.day.toString().padLeft(2, '0'), style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
              Text(_weekday(d), style: const TextStyle(fontSize: 18, color: CoRouteBrand.ink)),
              const SizedBox(height: 8),
            ]),
          ),
        const Spacer(),
        Text("You're riding with us", style: k.titleStyle(48)),
        if (facts.hasRoute) _small(facts.routeLine, k, size: 22),
        if (d != null) _small('Wheels up ${_time(d)}', k, size: 22),
        const SizedBox(height: 8),
        _codeLine(k, "I'm in: code", color: k.accent),
      ])),
    );
  }

  Widget _routeMapInvite(_K k) => Container(
        color: k.bg,
        child: Stack(fit: StackFit.expand, children: [
          Padding(padding: const EdgeInsets.fromLTRB(40, 60, 40, 200), child: _route(k)),
          _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Spacer(),
            _titleText(k, size: 44),
            _small([if (facts.date != null) _day(facts.date!), facts.distanceText, if (facts.stops > 0) '${facts.stops} ${facts.stops == 1 ? 'chai stop' : 'chai stops'}'].where((s) => s.isNotEmpty).join(' · '), k, size: 20),
            if (facts.hasCode) _small('Tap to see the route · ${facts.code}', k, size: 18, color: k.accent),
          ])),
        ]),
      );

  Widget _joinWithCode(_K k) => Container(
        color: k.bg,
        child: _pad(Column(children: [
          _small('JOIN THE PACK', k, size: 18, color: k.accent, spacing: 3),
          _small('Open CoRoute, tap Join, type', k, size: 20),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final ch in facts.code.split(''))
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: 70,
                  height: 92,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(12)),
                  child: Text(ch, style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
                ),
            ]),
          ),
          const Spacer(),
          _titleText(k, size: 36),
          _small([if (facts.date != null) _day(facts.date!), facts.to].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
        ])),
      );

  Widget _countdown(_K k) {
    // v3.62 wave 4: the studio offers Countdown only with a ride date; without one the card shows 00 rather than failing.
    final d = facts.date ?? (now ?? DateTime.now());
    final left = d.difference(now ?? DateTime.now());
    final l = left.isNegative ? Duration.zero : left;
    Widget box(int n, String unit) => Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(14)),
            child: Text(n.toString().padLeft(2, '0'), style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w800, color: CoRouteBrand.ink)),
          ),
          Text(unit, style: const TextStyle(fontSize: 18)),
        ]);
    return Container(
      color: k.bg,
      child: _pad(Column(children: [
        _small('ENGINES START IN', k, size: 18, color: k.accent, spacing: 3),
        const Spacer(),
        FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [box(l.inDays, 'days'), const SizedBox(width: 14), box(l.inHours % 24, 'hours'), const SizedBox(width: 14), box(l.inMinutes % 60, 'min')])),
        const Spacer(),
        _titleText(k, size: 34),
        _small([_day(d), facts.to, if (facts.going > 0) '${facts.going} going'].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
        _codeLine(k, 'Code', color: k.accent),
      ])),
    );
  }

  Widget _meetup(_K k) => Container(
        color: k.bg,
        child: _pad(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small('MEET-UP POINT', k, size: 18, color: k.accent, spacing: 3),
          Icon(Icons.place_rounded, size: 70, color: CoRouteBrand.amber),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: k.w - 48), child: Text(facts.meetAt, maxLines: 3, style: k.titleStyle(44)))),
          const Spacer(),
          if (facts.date != null) _small('Be there ${_time(facts.date!)}.', k, size: 22),
          if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, weight: FontWeight.w600),
          _codeLine(k, 'Code', color: k.accent),
        ])),
      );

  Widget _clubRideInvite(_K k) => Container(
        color: k.bg,
        child: _pad(Column(children: [
          _small("CLUB RIDE · YOU'RE INVITED", k, size: 16, color: k.accent, spacing: 2),
          const Spacer(),
          _stampWidget(k, math.min(k.w, k.h) * 0.44, config.stampTilt),
          const Spacer(),
          _titleText(k, size: 40),
          _small([if (facts.date != null) _day(facts.date!), facts.to, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
          _codeLine(k, 'Join the pack: code', color: k.accent),
        ])),
      );

  // ---------------------------------------------------------------- dates

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static String _month(DateTime d) => _months[d.month - 1];
  static String _weekday(DateTime d) => _days[d.weekday - 1];
  static String _time(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'pm' : 'am'}';
  }

  static String _day(DateTime d, {bool withTime = false}) => '${_weekday(d).substring(0, 3)} ${d.day} ${_month(d)}${withTime ? ' · ${_time(d)}' : ''}';

  static String _initials(String name) {
    final p = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (p.isEmpty) return '?';
    return (p.length == 1 ? p.first.substring(0, math.min(2, p.first.length)) : '${p.first[0]}${p.last[0]}').toUpperCase();
  }
}

/// Colours and fonts of one card, from the Colours and Text tabs.
class _K {
  _K(StudioCard card, this.w, this.h) : c = card.config {
    final look = card.look;
    final (b, a) = switch (c.template == StudioTemplate.nightRide ? CardColour.night : c.colour) {
      CardColour.teal => (CoRouteBrand.teal, CoRouteBrand.amber),
      CardColour.amber => (ShareCardPalette.skyAmber, ShareCardPalette.ridgeDeep),
      CardColour.night => (ShareCardPalette.journeyStoryTop, CoRouteBrand.amber),
      CardColour.white => (CoRouteBrand.paper, CoRouteBrand.teal),
      CardColour.black => (CoRouteBrand.ink, CoRouteBrand.amber),
      CardColour.club => (
          switch (look?.accent) {
            ClubAccent.sunrise => ShareCardPalette.skyAmber,
            ClubAccent.monsoon => ShareCardPalette.waterTeal,
            ClubAccent.night => ShareCardPalette.journeyStoryTop,
            null => CoRouteBrand.teal,
          },
          _inkOf(look?.ink),
        ),
    };
    bg = b;
    accent = a;
    ink = _inkOf(look?.ink);
    final lightBg = b.computeLuminance() > 0.45;
    fg = switch (c.tone) {
      TextTone.auto => lightBg ? CoRouteBrand.ink : CoRouteBrand.paper,
      TextTone.light => CoRouteBrand.paper,
      TextTone.dark => CoRouteBrand.ink,
    };
    bgOnAccent = a.computeLuminance() > 0.45 ? CoRouteBrand.ink : CoRouteBrand.paper;
  }

  final StudioConfig c;
  final double w;
  final double h;
  late final Color bg;
  late final Color fg;
  late final Color accent;
  late final Color ink;
  late final Color bgOnAccent;

  /// The club stamp ink (Share_ClubStamp "Ink"): the club's look, fixed colours on the card.
  static Color _inkOf(ClubInk? i) => switch (i) {
        ClubInk.rust => AppPalette.light.danger,
        ClubInk.gold => CoRouteBrand.amber,
        ClubInk.teal || null => CoRouteBrand.teal,
      };

  String? get fontFamily => switch (c.font) {
        StudioFont.classic => 'serif',
        StudioFont.condensed => 'sans-serif-condensed',
        StudioFont.rounded || StudioFont.bold => null,
      };

  TextStyle titleStyle(double size, {Color? color}) => TextStyle(
        fontSize: size,
        height: 1.05,
        fontWeight: c.font == StudioFont.classic ? FontWeight.w700 : FontWeight.w900,
        letterSpacing: c.font == StudioFont.condensed ? -1 : 0,
        fontFamily: fontFamily,
        color: color ?? fg,
      );
}

/// The photo with the Photo tab's framing and filter; an illustrated ghat road when there is no photo.
class _CardPhoto extends StatelessWidget {
  const _CardPhoto({required this.config, this.width, this.height});
  final StudioConfig config;
  final double? width;
  final double? height;

  static List<double> _matrix(PhotoFilter f, double brightness, double contrast) {
    final c = 1 + contrast / 100;
    final b = brightness * 2.55 + 128 * (1 - c);
    final base = switch (f) {
      PhotoFilter.none => [1.0, 0, 0, 0, 1, 0, 0, 0, 1],
      PhotoFilter.warm => [1.1, 0, 0, 0, 1.0, 0, 0, 0, 0.85],
      PhotoFilter.mono => [0.33, 0.33, 0.33, 0.33, 0.33, 0.33, 0.33, 0.33, 0.33],
      PhotoFilter.vivid => [1.25, -0.1, -0.1, -0.1, 1.25, -0.1, -0.1, -0.1, 1.25],
      PhotoFilter.fade => [0.85, 0.05, 0.05, 0.05, 0.85, 0.05, 0.05, 0.05, 0.85],
      PhotoFilter.dusk => [1.0, 0.05, 0, 0, 0.85, 0.05, 0.1, 0, 1.05],
    };
    final m = <double>[];
    for (var r = 0; r < 3; r++) {
      m.addAll([base[r * 3] * c, base[r * 3 + 1] * c, base[r * 3 + 2] * c, 0, b + (f == PhotoFilter.fade ? 20 : 0)]);
    }
    m.addAll([0, 0, 0, 1, 0]);
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final path = config.photoPath;
    if (path == null) return SizedBox(width: width, height: height, child: CustomPaint(painter: _HillsPainter()));
    Widget img = Image.file(File(path), fit: config.fill ? BoxFit.cover : BoxFit.contain, alignment: Alignment(config.photoX, config.photoY), width: width, height: height, errorBuilder: (_, _, _) => CustomPaint(painter: _HillsPainter()));
    img = ColorFiltered(colorFilter: ColorFilter.matrix(_matrix(config.filter, config.brightness, config.contrast)), child: img);
    if (config.blur > 0) img = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: config.blur / 2, sigmaY: config.blur / 2), child: img);
    if (config.flip) img = Transform.flip(flipX: true, child: img);
    if (config.quarterTurns != 0) img = RotatedBox(quarterTurns: config.quarterTurns, child: img);
    return ClipRect(child: Transform.scale(scale: config.photoZoom, alignment: Alignment(config.photoX, config.photoY), child: img));
  }
}

class _HillsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // v3.62 wave 4: a zero-size paint (a tile while it lays out) draws nothing; the old `x += width / 8` never
    // advanced at width 0 and hung the frame.
    if (size.isEmpty) return;
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [ShareCardPalette.skyAmber, ShareCardPalette.sunCream]).createShader(r));
    void hill(double top, Color c) {
      final p = Path()..moveTo(0, size.height);
      for (var i = 0; i <= 8; i++) {
        final x = size.width * i / 8;
        p.lineTo(x, size.height * top + math.sin(i / 8 * math.pi * 2 + top * 9) * size.height * 0.06);
      }
      p
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(p, Paint()..color = c);
    }

    hill(0.55, ShareCardPalette.ridgeMist);
    hill(0.68, ShareCardPalette.ridgeMid);
    hill(0.82, ShareCardPalette.ridgeDeep);
  }

  @override
  bool shouldRepaint(_HillsPainter oldDelegate) => false;
}

/// A soft road line when there is no route (an invite before the route is drawn): never a position.
class _SoftRoadPainter extends CustomPainter {
  _SoftRoadPainter({required this.color});
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(size.width * 0.1, size.height * 0.85)
      ..cubicTo(size.width * 0.5, size.height * 0.9, size.width * 0.2, size.height * 0.3, size.width * 0.9, size.height * 0.15);
    canvas.drawPath(p, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_SoftRoadPainter old) => old.color != color;
}

/// The CoRoute mark: never stretched or recoloured beyond the card's text colour.
class _Mark extends StatelessWidget {
  const _Mark({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.two_wheeler_rounded, size: 20, color: color),
        const SizedBox(width: 4),
        Text('CoRoute', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
      ]);
}
