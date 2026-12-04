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
                  key: const Key('studio_card_text'),
                  style: TextStyle(color: k.fg, fontFamily: k.fontFamily, fontSize: 22, height: 1.15),
                  child: Stack(children: [
                    Positioned.fill(child: _body(k)),
                    for (final (i, s) in _stickerTexts().indexed) _sticker(k, s, i),
                    if (_overlayStamp) _stamp(k),
                    // "Add join link and QR" (Share_SizeExport): invites only, so friends can tap or scan in.
                    if (_joinQr)
                      Positioned(
                        right: 18,
                        top: 18,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: CoRouteBrand.paper, borderRadius: BorderRadius.circular(10)),
                          child: QrCodeWidget(data: facts.link, size: 96),
                        ),
                      ),
                    // v3.62 templates v2: the real wordmark, small, in a colour that reads on this template's ground.
                    if (config.showMark) Positioned(right: 20, bottom: _markBottom(k), child: _Mark(key: const Key('studio_card_mark'), color: _markColor(k))),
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

  /// v3.62 templates v2: Group photo draws the stamp in its own line, so it is not drawn twice.
  /// The QR join card keeps its QR big enough to scan from print, so the stamp stays off it too.
  bool get _overlayStamp => config.stampOn && facts.hasClub && !_stampIsHero && config.template != StudioTemplate.groupPhoto && config.template != StudioTemplate.qrJoin;

  bool get _joinQr => config.addJoinLink && facts.link.isNotEmpty && config.template != StudioTemplate.qrJoin;

  // v3.62 templates v2: from the card's short side, so a 16:9 card does not get a stamp twice as big as a 1:1 one.
  double _stampPx(_K k) => math.min(k.w, k.h) * config.stampSize / 100;

  /// v3.62 templates v2: the text area of every template keeps clear of the stamp's corner and of the CoRoute mark,
  /// so the stamp never covers a stat, a title or a code (audit: it covered them on 14 of 26 templates).
  EdgeInsets _safe(_K k) {
    final up = _markBottom(k) - 16;
    var top = 24.0, bottom = (config.showMark ? 52.0 : 32.0) + up;
    if (_overlayStamp) {
      final reserve = _stampPx(k) + 16 + 10;
      switch (config.stampCorner) {
        case StampCorner.topLeft || StampCorner.topRight:
          top = math.max(top, reserve);
        case StampCorner.bottomLeft || StampCorner.bottomRight:
          bottom = math.max(bottom, reserve + (config.showMark ? 34 : 0) + up);
        case StampCorner.centre:
          break;
      }
    }
    if (_joinQr) top = math.max(top, 18 + 108 + 12);
    // v3.62 templates v2: Story and WhatsApp status keep Instagram's safe zone (profile row on top, reply bar at the
    // bottom), as the export sheet promises, so neither covers the title or the stats.
    if (config.size.tall) {
      top = math.max(top, k.h * 0.10);
      bottom = math.max(bottom, k.h * 0.12);
    }
    return EdgeInsets.fromLTRB(28, top, 28, bottom);
  }

  /// v3.62 templates v2: on Story sizes the mark (and a bottom stamp above it) sit above Instagram's reply bar.
  double _markBottom(_K k) => config.size.tall ? k.h * 0.06 : 16;

  /// The mark's colour: the colour the words use on this template's ground.
  Color _markColor(_K k) => switch (config.template) {
        StudioTemplate.classicPhoto || StudioTemplate.stickerBomb || StudioTemplate.coverHero || StudioTemplate.nightRide || StudioTemplate.odometer || StudioTemplate.filmStrip => CoRouteBrand.paper,
        StudioTemplate.qrJoin => CoRouteBrand.ink,
        StudioTemplate.routePoster => k.bgOnAccent,
        _ => k.fg,
      };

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
    final s = _stampPx(k);
    final pad = 16.0;
    // v3.62 templates v2: a bottom stamp sits just above the CoRoute mark, inside the space _safe keeps free.
    final lift = (config.showMark ? 34.0 : 0.0) + _markBottom(k) - 16;
    final pos = switch (config.stampCorner) {
      StampCorner.topLeft => Offset(pad, pad),
      StampCorner.topRight => Offset(k.w - s - pad, pad),
      StampCorner.centre => Offset((k.w - s) / 2, (k.h - s) / 2),
      StampCorner.bottomLeft => Offset(pad, k.h - s - pad - lift),
      StampCorner.bottomRight => Offset(k.w - s - pad, k.h - s - pad - lift),
    };
    return Positioned(left: pos.dx, top: pos.dy, child: _stampWidget(k, s, config.stampTilt));
  }

  Widget _stampWidget(_K k, double size, double tilt) =>
      ExcludeSemantics(child: ClubStamp(name: facts.clubName, photoUrl: clubPhotoUrl, size: size, tilt: tilt, look: look, ink: k.ink));

  Widget _body(_K k) => switch (config.template) {
        StudioTemplate.routeCard => _routeCard(k),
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

  /// v3.62 templates v2: the small capitals line over a title is the date only ("SUN 29 NOV · 6:10 AM"); the
  /// places, pack and club go on [_placeLine] in normal case, so the eyebrow never wraps into a wall of capitals.
  String _eyebrow() {
    final d = facts.date;
    return config.showDate && d != null ? _day(d, withTime: config.clockTime).toUpperCase() : '';
  }

  /// "Gachibowli → Ananthagiri Hills · Pack of 6 · Deccan Riders Club" (the Text tab's switches).
  String _placeLine({bool withClub = true}) => [
        if (config.showPlace && facts.routeLine.isNotEmpty) facts.routeLine,
        if (config.showRiders && facts.riders >= 2) 'Pack of ${facts.riders}',
        if (withClub && config.showClub && facts.hasClub) facts.clubName,
      ].join(' · ');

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
          constraints: BoxConstraints(maxWidth: k.w - 56),
          // v3.62 templates v2: a long title ends with "…" instead of being cut mid-word.
          child: Text(_title, maxLines: lines, overflow: TextOverflow.ellipsis, textAlign: _align, style: k.titleStyle(size ?? _titleSize, color: color)),
        ),
      );

  Widget _small(String text, _K k, {double size = 18, Color? color, FontWeight weight = FontWeight.w700, double spacing = 0.5, int lines = 2}) =>
      Text(text, maxLines: lines, overflow: TextOverflow.ellipsis, textAlign: _align, style: TextStyle(fontSize: size, fontWeight: weight, color: color ?? k.fg, letterSpacing: spacing, height: 1.2));

  /// v3.62 templates v2: stats as tiles with a gap and a thin rule between them (the audit found "182 km5 h 00 3"
  /// run together); four stats go two by two so each value keeps its size.
  Widget _statRow(_K k, {Color? color, double valueSize = 40, List<(String, String)>? stats}) {
    final st = stats ?? _stats();
    if (st.isEmpty) return const SizedBox.shrink();
    final c = color ?? k.fg;
    Widget tile((String, String) s) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(s.$1, maxLines: 1, style: TextStyle(fontSize: valueSize, height: 1.05, fontWeight: FontWeight.w800, color: c, letterSpacing: -0.5))),
          const SizedBox(height: 4),
          Text(s.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.withValues(alpha: 0.78))),
        ]);
    Widget row(Iterable<(String, String)> items) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, s) in items.indexed) ...[
            if (i > 0) Container(width: 1.5, height: valueSize + 18, margin: const EdgeInsets.symmetric(horizontal: 16), color: c.withValues(alpha: 0.28)),
            Expanded(child: tile(s)),
          ],
        ]);
    if (st.length <= 3) return row(st);
    return Column(mainAxisSize: MainAxisSize.min, children: [row(st.take(2)), const SizedBox(height: 16), row(st.skip(2).take(2))]);
  }

  Widget _photo(_K k, {double? width, double? height, StudioConfig? framing}) => _CardPhoto(config: framing ?? config, width: width, height: height);

  /// v3.62 templates v2: a scrim at both ends (top for a top title, bottom for the stats) with the middle of the
  /// photo left clear; the audit found white titles on a bright sky with a 24 % shade.
  Widget _shade(_K k) {
    final s = config.shade / 100;
    final top = s * 0.75;
    final bottom = s * (0.7 + 0.3 * config.photoBehindText / 100);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.34, 0.5, 1],
          colors: [
            CoRouteBrand.ink.withValues(alpha: top),
            CoRouteBrand.ink.withValues(alpha: top * 0.15),
            CoRouteBrand.ink.withValues(alpha: bottom * 0.2),
            CoRouteBrand.ink.withValues(alpha: bottom),
          ],
        ),
      ),
    );
  }

  // v3.62 templates v2: the sketch fills its band (inside a column it took zero width and drew a dash).
  Widget _route(_K k, {Color? line}) => SizedBox.expand(
        child: trail.length < 2
            ? CustomPaint(painter: _SoftRoadPainter(color: (line ?? k.accent).withValues(alpha: 0.7)))
            : TrimmedRouteSketch(points: trail, breaks: trailBreaks, lineColor: line ?? k.accent, highlightColor: k.fg.withValues(alpha: 0.6), dotColor: CoRouteBrand.amber, strokeWidth: 7),
      );

  Widget _pad(_K k, Widget child) => Padding(padding: _safe(k), child: child);

  /// Places the title where the Text tab puts it (top / middle / bottom; over photo = middle on photo cards).
  Widget _positioned(Widget head, Widget rest) => switch (config.titlePosition) {
        TitlePosition.top => Column(crossAxisAlignment: _cross, children: [head, const Spacer(), rest]),
        TitlePosition.middle || TitlePosition.overPhoto => Column(crossAxisAlignment: _cross, children: [const Spacer(), head, const Spacer(), rest]),
        TitlePosition.bottom => Column(crossAxisAlignment: _cross, children: [const Spacer(), head, const SizedBox(height: 12), rest]),
      };

  // ---------------------------------------------------------------- Share_Templates (v2: board Share_Templates_v2)

  /// The card height the text area keeps after the safe margins, for sizing hero numbers so a 1:1 card with a
  /// stamp still fits.
  double _bodyH(_K k) => k.h - _safe(k).vertical;

  /// "182" and "km" for the hero number; empty when the ride has no distance.
  (String, String) get _kmHero {
    final km = facts.distanceKm;
    if (km <= 0) return ('', '');
    return (km >= 100 ? '${km.round()}' : km.toStringAsFixed(km >= 10 ? 0 : 1), 'km');
  }

  Widget _bigKm(_K k, {required double size, Color? color, Alignment alignment = Alignment.centerLeft}) {
    final (n, unit) = _kmHero;
    if (n.isEmpty) return const SizedBox.shrink();
    final c = color ?? k.fg;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: n, style: k.titleStyle(size, color: c).copyWith(height: 0.95, letterSpacing: -size * 0.03)),
          TextSpan(text: ' $unit', style: k.titleStyle(size * 0.34, color: c.withValues(alpha: 0.85))),
        ]),
        maxLines: 1,
      ),
    );
  }

  /// The route card's small stats: ride time, climb (when known), then the rider's other picks. Never a speed.
  List<(String, String)> _routeCardStats() {
    final out = <(String, String)>[
      // v3.62 templates v2: follows the Stats tab (distance is the hero; climb shows when the ride recorded it).
      if (config.stats.contains(StudioStat.rideTime) && facts.rideTimeText.isNotEmpty) (facts.rideTimeText, config.riderWords ? StudioStat.rideTime.riderWord : StudioStat.rideTime.label),
      if (facts.climbText.isNotEmpty) (facts.climbText, 'Climbed'),
      for (final s in config.stats)
        if (s != StudioStat.distance && s != StudioStat.rideTime && facts.statValue(s).isNotEmpty) (facts.statValue(s), config.riderWords ? s.riderWord : s.label),
    ];
    return out.take(3).toList();
  }

  /// v3.62 templates v2 Route card: the route line is the hero, then the big distance, time / climb / one more,
  /// and the date, places and club. Clean on its own colour; looks finished without a photo.
  Widget _routeCard(_K k) {
    final kmSize = (_bodyH(k) * 0.3).clamp(64.0, 150.0);
    final eyebrow = _eyebrow();
    final place = _placeLine();
    return Container(
      color: k.bg,
      child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (eyebrow.isNotEmpty) _small(eyebrow, k, size: 16, color: k.accentText, spacing: 2, lines: 1),
        const SizedBox(height: 4),
        _titleText(k, size: math.min(_titleSize, 44), lines: 1),
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: _route(k))),
        _bigKm(k, size: kmSize),
        const SizedBox(height: 12),
        _statRow(k, valueSize: 30, stats: _routeCardStats()),
        if (place.isNotEmpty) ...[const SizedBox(height: 14), _small(place, k, size: 17, weight: FontWeight.w600, color: k.fg.withValues(alpha: 0.82), lines: 1)],
      ])),
    );
  }

  Widget _classicPhoto(_K k) => Stack(fit: StackFit.expand, children: [
        _photo(k),
        _shade(k),
        _pad(k, _positioned(
          Column(crossAxisAlignment: _cross, mainAxisSize: MainAxisSize.min, children: [
            if (_eyebrow().isNotEmpty) _small(_eyebrow(), k, size: 16, color: CoRouteBrand.paper, spacing: 2, lines: 1),
            _titleText(k, color: CoRouteBrand.paper),
            if (_placeLine().isNotEmpty) _small(_placeLine(), k, size: 18, color: CoRouteBrand.paper, weight: FontWeight.w600, lines: 1),
            if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, color: CoRouteBrand.paper, weight: FontWeight.w600),
          ]),
          _statRow(k, color: CoRouteBrand.paper),
        )),
      ]);

  Widget _mapOnly(_K k) {
    final line = [_eyebrow(), _placeLine(withClub: false)].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      color: k.bg,
      child: _pad(k, Column(crossAxisAlignment: _cross, children: [
        _titleText(k, size: math.min(_titleSize, 44)),
        if (line.isNotEmpty) _small(line, k, size: 16, color: k.fg.withValues(alpha: 0.85), lines: 1),
        // v3.62 templates v2: the route has its own band between the title and the stats (it ran under the title).
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: _route(k))),
        _statRow(k, valueSize: 34),
      ])),
    );
  }

  Widget _statsStrip(_K k) => Container(
        color: k.bg,
        child: Column(children: [
          Expanded(
            flex: 3,
            child: Stack(fit: StackFit.expand, children: [
              _photo(k),
              _shade(k),
              Padding(padding: const EdgeInsets.fromLTRB(28, 24, 28, 20), child: Align(alignment: Alignment.bottomLeft, child: _titleText(k, color: CoRouteBrand.paper))),
            ]),
          ),
          Expanded(
            flex: 2,
            child: Padding(
              // v3.62 templates v2: the stats band keeps clear of a bottom stamp sideways, not upwards, so 1:1 cards
              // keep room for the stats.
              padding: EdgeInsets.fromLTRB(
                _overlayStamp && config.stampCorner == StampCorner.bottomLeft ? _stampPx(k) + 28 : 28,
                16,
                _overlayStamp && config.stampCorner == StampCorner.bottomRight ? _stampPx(k) + 28 : 28,
                math.max((config.showMark ? 52.0 : 32.0) + _markBottom(k) - 16, config.size.tall ? k.h * 0.12 : 0),
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (_eyebrow().isNotEmpty) _small(_eyebrow(), k, size: 15, color: k.accentText, spacing: 2, lines: 1),
                const SizedBox(height: 8),
                Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topLeft, child: SizedBox(width: k.w - 56 - (_overlayStamp && (config.stampCorner == StampCorner.bottomLeft || config.stampCorner == StampCorner.bottomRight) ? _stampPx(k) : 0), child: _statRow(k, valueSize: 34)))),
              ]),
            ),
          ),
        ]),
      );

  Widget _routePoster(_K k) => Container(
        color: k.accent,
        child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_eyebrow().isNotEmpty) _small(_eyebrow(), k, size: 16, color: k.bgOnAccent, spacing: 2, lines: 1),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(facts.to.isEmpty ? _title.toUpperCase() : facts.to.toUpperCase(), maxLines: 1, style: k.titleStyle(76, color: k.bgOnAccent))),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12), child: _route(k, line: k.bgOnAccent))),
          _small([facts.distanceText, if (facts.riders >= 2) 'Pack of ${facts.riders}'].where((s) => s.isNotEmpty).join(' · '), k, size: 26, color: k.bgOnAccent, lines: 1),
        ])),
      );

  /// v3.62 templates v2 Minimal: text only. One number (the distance), the ride time, the places and the date.
  Widget _minimal(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(crossAxisAlignment: _cross, children: [
          if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, weight: FontWeight.w600) else _small(_title, k, size: 20),
          const Spacer(),
          if (_kmHero.$1.isNotEmpty)
            _bigKm(k, size: (_bodyH(k) * 0.32).clamp(72.0, 150.0), alignment: switch (config.align) { StudioAlign.left => Alignment.centerLeft, StudioAlign.centre => Alignment.center, StudioAlign.right => Alignment.centerRight })
          else
            _titleText(k, size: 64),
          if (facts.rideTimeText.isNotEmpty) _small('${facts.rideTimeText} in the saddle', k, size: 22, weight: FontWeight.w600, lines: 1),
          if (facts.routeLine.isNotEmpty && config.showPlace) _small(facts.routeLine, k, size: 20, color: k.fg.withValues(alpha: 0.8), lines: 1),
          const Spacer(),
          if (_eyebrow().isNotEmpty) _small(_eyebrow(), k, size: 15, color: k.accentText, spacing: 2, lines: 1),
        ])),
      );

  Widget _polaroid(_K k) {
    final under = config.caption.isNotEmpty ? config.caption : [if (facts.date != null) _day(facts.date!), facts.distanceText].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      color: k.bg,
      padding: EdgeInsets.fromLTRB(40, math.max(40, _safe(k).top), 40, math.max(56, _safe(k).bottom)),
      child: Transform.rotate(
        angle: -2 * math.pi / 180,
        child: Container(
          decoration: BoxDecoration(color: CoRouteBrand.paper, boxShadow: [BoxShadow(color: CoRouteBrand.ink.withValues(alpha: 0.25), blurRadius: 18, offset: const Offset(0, 6))]),
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _photo(k)),
            const SizedBox(height: 12),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_title, maxLines: 1, style: const TextStyle(fontSize: 30, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, color: CoRouteBrand.ink))),
            if (under.isNotEmpty) Text(under, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontStyle: FontStyle.italic, color: ShareCardPalette.ridgeDeep)),
          ]),
        ),
      ),
    );
  }

  Widget _groupPhoto(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(crossAxisAlignment: _cross, children: [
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
        child: _pad(k, Column(crossAxisAlignment: _cross, children: [
          _small('NIGHT RIDE', k, size: 16, color: CoRouteBrand.amber, spacing: 3, lines: 1),
          _titleText(k, color: CoRouteBrand.paper),
          // v3.62 templates v2: the glowing line has its own band (it crossed the title before).
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: _route(k, line: CoRouteBrand.amber))),
          _bigKm(k, size: (_bodyH(k) * 0.22).clamp(56.0, 96.0), color: CoRouteBrand.paper),
          _small(['after dark', if (facts.rideTimeText.isNotEmpty) facts.rideTimeText].join(' · '), k, size: 20, color: ShareCardPalette.darkSub, lines: 1),
        ])),
      );

  // ---------------------------------------------------------------- Share_FunTemplates

  static String _code3(String place) {
    final letters = place.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
    return letters.length >= 3 ? letters.substring(0, 3) : letters;
  }

  Widget _boardingPass(_K k) => Container(
        color: k.bg,
        padding: _safe(k),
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
        padding: _safe(k),
        child: Column(children: [
          // v3.62 templates v2: three different crops of the photo, like frames of one reel (they were identical).
          for (var i = 0; i < 3; i++) ...[
            Expanded(
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: CoRouteBrand.paper, width: 4)),
                child: _photo(k, framing: config.copyWith(photoZoom: math.max(config.photoZoom, 1.5), photoX: (i - 1) * 0.8, photoY: config.photoY)),
              ),
            ),
            const SizedBox(height: 10),
          ],
          FittedBox(fit: BoxFit.scaleDown, child: Text(_title, style: k.titleStyle(34, color: CoRouteBrand.paper))),
          _small([facts.distanceText, if (facts.riders >= 2) 'Pack of ${facts.riders}'].where((s) => s.isNotEmpty).join(' · '), k, size: 18, color: CoRouteBrand.paper),
        ]),
      );

  Widget _odometer(_K k) {
    // v3.62 templates v2: whole kilometres (1234.5 read as "12345" with a "tenths in amber" note before).
    final digits = facts.distanceKm.round().clamp(0, 999999).toString().padLeft(4, '0').split('');
    return Container(
      color: CoRouteBrand.ink,
      child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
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
        const SizedBox(height: 8),
        _small('km on the clock', k, size: 18, color: ShareCardPalette.darkSub, lines: 1),
        const Spacer(),
        if (facts.rideTimeText.isNotEmpty) _small('${facts.rideTimeText} in the saddle', k, size: 22, color: CoRouteBrand.paper),
      ])),
    );
  }

  Widget _roadSign(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(children: [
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
        _pad(k, Wrap(spacing: 10, runSpacing: 14, children: [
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
        child: _pad(k, Column(children: [
          _small(['CLUB RIDE', if (facts.date != null) _day(facts.date!).toUpperCase()].join(' · '), k, size: 16, spacing: 2),
          const Spacer(),
          _stampWidget(k, math.min(k.w * 0.48, _bodyH(k) * 0.44), config.stampTilt),
          const Spacer(),
          FittedBox(fit: BoxFit.scaleDown, child: Text(facts.riders >= 2 ? 'Pack of ${facts.riders}\nrolled out' : _title, textAlign: TextAlign.center, style: k.titleStyle(48))),
          _small([facts.routeLine, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
        ])),
      );

  // ---------------------------------------------------------------- Share_ClubTemplates

  String get _clubName => facts.clubName.isEmpty ? facts.title : facts.clubName;

  Widget _codeLine(_K k, String lead, {Color? color}) => facts.hasCode ? _small('$lead ${facts.code}', k, size: 24, color: color ?? k.fg, weight: FontWeight.w800) : const SizedBox.shrink();

  Widget _coverHero(_K k) => Stack(fit: StackFit.expand, children: [
        // v3.62 templates v2: without a cover photo, a deep wash of the card colour (teal into amber read as mud).
        if (config.photoPath != null) _photo(k) else Container(decoration: BoxDecoration(gradient: LinearGradient(colors: [k.bg, Color.lerp(k.bg, CoRouteBrand.ink, 0.55)!], begin: Alignment.topRight, end: Alignment.bottomLeft))),
        _shade(k),
        _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Spacer(),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_clubName, style: k.titleStyle(56, color: CoRouteBrand.paper))),
          _small([if (facts.city.isNotEmpty) facts.city, if (facts.members > 0) '${facts.members} riders'].join(' · '), k, size: 20, color: CoRouteBrand.paper),
          const SizedBox(height: 10),
          _codeLine(k, 'Join the pack:', color: CoRouteBrand.amber),
        ])),
      ]);

  Widget _rulesTeaser(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small(_clubName, k, size: 18, color: k.accentText),
          Text('The pack code', style: k.titleStyle(46)),
          const SizedBox(height: 10),
          // v3.62 templates v2: a rule that talks about speed stays off the card (S10: no speed words on a card).
          for (final (i, r) in facts.rules.where((r) => !StudioText.mentionsSpeed(r)).take(4).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((i + 1).toString().padLeft(2, '0'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: k.accentText)),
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
        child: _pad(k, Column(children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(_clubName, style: k.titleStyle(40, color: CoRouteBrand.ink))),
          _small('Scan to join the pack', k, size: 20, color: CoRouteBrand.ink),
          const Spacer(),
          QrCodeWidget(data: facts.link.isNotEmpty ? facts.link : facts.code, size: math.max(120.0, math.min(k.w * 0.5, _bodyH(k) - 200))),
          const Spacer(),
          _small('or type the code', k, size: 16, color: CoRouteBrand.ink),
          Text(facts.code, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 6, color: CoRouteBrand.ink)),
        ])),
      );

  Widget _nextRidePoster(_K k) {
    final d = facts.date;
    return Container(
      color: k.bg,
      child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _small('NEXT CLUB RIDE', k, size: 16, color: k.accentText, spacing: 2),
        // v3.62 templates v2: the date block gives way on a 1:1 card with a stamp instead of pushing the lines out.
        if (d != null)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topLeft,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_weekday(d).substring(0, 3).toUpperCase(), style: k.titleStyle(40)),
                Text('${d.day} ${_month(d).toUpperCase()}', style: k.titleStyle(80)),
              ]),
            ),
          ),
        const Spacer(),
        if (d != null) _small('Wheels up ${_time(d)}', k, size: 24, lines: 1),
        if (facts.hasRoute) _small([facts.routeLine, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 20, lines: 1),
        if (facts.riderLimit > 0) _small('${facts.going} of ${facts.riderLimit} seats taken', k, size: 20),
        _codeLine(k, 'Code'),
      ])),
    );
  }

  Widget _welcome(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
        child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small(_clubName, k, size: 18, color: k.accentText),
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
      child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // v3.62 templates v2: the calendar tile shrinks on a 1:1 card with a stamp and a join QR instead of overflowing.
        if (d != null)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topLeft,
              child: Container(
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
            ),
          ),
        const Spacer(),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text("You're riding with us", maxLines: 1, style: k.titleStyle(48))),
        if (facts.hasRoute) _small(facts.routeLine, k, size: 22, lines: 1),
        if (d != null) _small('Wheels up ${_time(d)}', k, size: 22, lines: 1),
        const SizedBox(height: 8),
        _codeLine(k, "I'm in: code", color: k.accentText),
      ])),
    );
  }

  Widget _routeMapInvite(_K k) => Container(
        color: k.bg,
        child: Stack(fit: StackFit.expand, children: [
          Padding(padding: const EdgeInsets.fromLTRB(40, 60, 40, 200), child: _route(k)),
          _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Spacer(),
            _titleText(k, size: 44),
            _small([if (facts.date != null) _day(facts.date!), facts.distanceText, if (facts.stops > 0) '${facts.stops} ${facts.stops == 1 ? 'chai stop' : 'chai stops'}'].where((s) => s.isNotEmpty).join(' · '), k, size: 20),
            if (facts.hasCode) _small('Tap to see the route · ${facts.code}', k, size: 18, color: k.accentText),
          ])),
        ]),
      );

  Widget _joinWithCode(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(children: [
          _small('JOIN THE PACK', k, size: 18, color: k.accentText, spacing: 3),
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
      child: _pad(k, Column(children: [
        _small('ENGINES START IN', k, size: 18, color: k.accentText, spacing: 3),
        const Spacer(),
        FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [box(l.inDays, 'days'), const SizedBox(width: 14), box(l.inHours % 24, 'hours'), const SizedBox(width: 14), box(l.inMinutes % 60, 'min')])),
        const Spacer(),
        _titleText(k, size: 34),
        _small([_day(d), facts.to, if (facts.going > 0) '${facts.going} going'].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
        _codeLine(k, 'Code', color: k.accentText),
      ])),
    );
  }

  Widget _meetup(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _small('MEET-UP POINT', k, size: 18, color: k.accentText, spacing: 3),
          Icon(Icons.place_rounded, size: 70, color: CoRouteBrand.amber),
          // v3.62 templates v2: a long place name ends with "…" (it was cut mid-line).
          Text(facts.meetAt, maxLines: 3, overflow: TextOverflow.ellipsis, style: k.titleStyle(44)),
          const Spacer(),
          if (facts.date != null) _small('Be there ${_time(facts.date!)}.', k, size: 22),
          if (config.caption.isNotEmpty) _small(config.caption, k, size: 20, weight: FontWeight.w600),
          _codeLine(k, 'Code', color: k.accentText),
        ])),
      );

  Widget _clubRideInvite(_K k) => Container(
        color: k.bg,
        child: _pad(k, Column(children: [
          _small("CLUB RIDE · YOU'RE INVITED", k, size: 16, color: k.accentText, spacing: 2),
          const Spacer(),
          _stampWidget(k, math.min(k.w * 0.44, _bodyH(k) * 0.42), config.stampTilt),
          const Spacer(),
          _titleText(k, size: 40),
          _small([if (facts.date != null) _day(facts.date!), facts.to, facts.distanceText].where((s) => s.isNotEmpty).join(' · '), k, size: 18),
          _codeLine(k, 'Join the pack: code', color: k.accentText),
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
    // v3.62 templates v2: small accent words ("NEXT CLUB RIDE", codes) need 3:1 on the card; amber on teal is 1.6:1,
    // so those words switch to a warm cream (or the text colour) when the accent is too close to the ground.
    accentText = _contrast(a, b) >= 3 ? a : (_contrast(ShareCardPalette.sunCream, b) >= 3 ? ShareCardPalette.sunCream : fg);
  }

  static double _contrast(Color x, Color y) {
    final a = x.computeLuminance(), b = y.computeLuminance();
    return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
  }

  final StudioConfig c;
  final double w;
  final double h;
  late final Color bg;
  late final Color fg;
  late final Color accent;
  late final Color ink;
  late final Color bgOnAccent;

  /// The accent for small words on [bg] (at least 3:1).
  late final Color accentText;

  /// The club stamp ink (Share_ClubStamp "Ink"): the club's look, fixed colours on the card.
  static Color _inkOf(ClubInk? i) => switch (i) {
        ClubInk.rust => AppPalette.light.danger,
        ClubInk.gold => CoRouteBrand.amber,
        ClubInk.teal || null => CoRouteBrand.teal,
      };

  String? get fontFamily => switch (c.font) {
        StudioFont.classic => 'serif',
        StudioFont.condensed => 'sans-serif-condensed',
        // v3.62 templates v2: the app font, so a card matches the boards instead of the phone's default font.
        StudioFont.rounded || StudioFont.bold => 'Manrope',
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
    // v3.62 templates v2: the illustrated road fills its slot. It took zero width inside a column before, so
    // Polaroid, Film strip and Group photo showed an empty frame when there was no photo.
    if (path == null) return SizedBox(width: width ?? double.infinity, height: height ?? double.infinity, child: CustomPaint(painter: _HillsPainter()));
    Widget img = Image.file(File(path), fit: config.fill ? BoxFit.cover : BoxFit.contain, alignment: Alignment(config.photoX, config.photoY), width: width ?? double.infinity, height: height ?? double.infinity, errorBuilder: (_, _, _) => CustomPaint(painter: _HillsPainter()));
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
  const _Mark({super.key, required this.color});
  final Color color;

  // v3.62 templates v2: the brand wordmark (helmet as the "o") instead of a scooter icon and plain text.
  @override
  Widget build(BuildContext context) => Opacity(opacity: 0.92, child: CoRouteWordmark(fontSize: 20, color: color));
}
