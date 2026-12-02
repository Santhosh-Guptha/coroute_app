import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart';
import '../../core/ui/ui.dart';
import '../../data/services/private_places_store.dart';
import '../../domain/share/qr_matrix.dart';
import '../../domain/share/share_kit_models.dart';
import '../report/ride_share_card.dart';

/// Crisp QR code rendered purely in Flutter using [QrMatrix].
class QrCodeWidget extends StatelessWidget {
  final String data;
  final double size;
  final Color moduleColor;
  final Color backgroundColor;

  const QrCodeWidget({
    super.key,
    required this.data,
    this.size = 112,
    this.moduleColor = CoRouteBrand.ink,
    this.backgroundColor = CoRouteBrand.paper,
  });

  @override
  Widget build(BuildContext context) {
    final matrix = QrMatrix.encode(data);
    return Container(
      width: size,
      height: size,
      color: backgroundColor,
      child: CustomPaint(
        painter: _QrPainter(matrix: matrix, moduleColor: moduleColor),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrMatrix matrix;
  final Color moduleColor;

  const _QrPainter({required this.matrix, required this.moduleColor});

  @override
  void paint(Canvas canvas, Size size) {
    final quiet = 1;
    final total = matrix.size + quiet * 2;
    final cell = size.width / total;
    final paint = Paint()
      ..color = moduleColor
      ..isAntiAlias = false;
    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (!matrix.at(r, c)) continue;
        canvas.drawRect(
          Rect.fromLTWH((c + quiet) * cell, (r + quiet) * cell, cell + 0.25, cell + 0.25),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.matrix.size != matrix.size || old.moduleColor != moduleColor;
}

/// Renders an already privacy-trimmed route sketch without start or end markers.
class TrimmedRouteSketch extends StatelessWidget {
  final List<LatLng> points;
  final Set<int> breaks;
  final Color lineColor;
  final Color highlightColor;
  final Color dotColor;
  final double strokeWidth;

  const TrimmedRouteSketch({
    super.key,
    required this.points,
    this.breaks = const {},
    this.lineColor = CoRouteBrand.teal,
    this.highlightColor = CoRouteBrand.tealLight,
    this.dotColor = CoRouteBrand.amber,
    this.strokeWidth = 8,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TrimmedRoutePainter(
        points: points,
        breaks: breaks,
        lineColor: lineColor,
        highlightColor: highlightColor,
        dotColor: dotColor,
        strokeWidth: strokeWidth,
      ),
    );
  }
}

class _TrimmedRoutePainter extends CustomPainter {
  final List<LatLng> points;
  final Set<int> breaks;
  final Color lineColor;
  final Color highlightColor;
  final Color dotColor;
  final double strokeWidth;

  const _TrimmedRoutePainter({
    required this.points,
    required this.breaks,
    required this.lineColor,
    required this.highlightColor,
    required this.dotColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) {
      // Decorative stylized curve placeholder when GPS track isn't recorded.
      final path = Path()
        ..moveTo(size.width * 0.14, size.height * 0.78)
        ..cubicTo(
          size.width * 0.28,
          size.height * 0.62,
          size.width * 0.42,
          size.height * 0.56,
          size.width * 0.50,
          size.height * 0.46,
        )
        ..cubicTo(
          size.width * 0.58,
          size.height * 0.32,
          size.width * 0.72,
          size.height * 0.28,
          size.width * 0.86,
          size.height * 0.20,
        );
      canvas.drawPath(
        path,
        Paint()
          ..color = lineColor
          ..strokeWidth = strokeWidth
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(size.width * 0.50, size.height * 0.46),
        strokeWidth * 0.75,
        Paint()..color = dotColor,
      );
      return;
    }

    var minLat = double.infinity, maxLat = -double.infinity;
    var minLng = double.infinity, maxLng = -double.infinity;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    final latSpan = math.max(0.002, maxLat - minLat);
    final lngSpan = math.max(0.002, maxLng - minLng);
    final pad = strokeWidth * 2;
    final drawW = math.max(20.0, size.width - pad * 2);
    final drawH = math.max(20.0, size.height - pad * 2);
    final scale = math.min(drawW / lngSpan, drawH / latSpan);
    final ox = pad + (drawW - lngSpan * scale) / 2;
    final oy = pad + (drawH - latSpan * scale) / 2;

    Offset project(LatLng p) => Offset(
      ox + (p.longitude - minLng) * scale,
      oy + (maxLat - p.latitude) * scale,
    );

    final mainPaint = Paint()
      ..color = lineColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final innerPaint = Paint()
      ..color = highlightColor
      ..strokeWidth = math.max(1.5, strokeWidth * 0.25)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final segment = Path();
    for (var i = 0; i < points.length; i++) {
      final pt = project(points[i]);
      if (i == 0 || breaks.contains(i)) {
        if (i > 0) {
          canvas.drawPath(segment, mainPaint);
          canvas.drawPath(segment, innerPaint);
          segment.reset();
        }
        segment.moveTo(pt.dx, pt.dy);
      } else {
        segment.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(segment, mainPaint);
    canvas.drawPath(segment, innerPaint);

    // Subtle midpoint marker only (start and end points remain trimmed & unlabeled).
    final mid = project(points[points.length ~/ 2]);
    canvas.drawCircle(mid, strokeWidth * 0.72, Paint()..color = dotColor);
  }

  @override
  bool shouldRepaint(_TrimmedRoutePainter old) =>
      old.points != points || old.lineColor != lineColor || old.strokeWidth != strokeWidth;
}

/// Dispatcher rendering the approved design card for any Share Kit item.
class ShareArtworkForPayload extends StatelessWidget {
  final ShareItemPayload payload;
  final ShareCardSize size;

  const ShareArtworkForPayload({
    super.key,
    required this.payload,
    this.size = ShareCardSize.square,
  });

  @override
  Widget build(BuildContext context) {
    return switch (payload.kind) {
      ShareItemKind.rideInvite || ShareItemKind.plannedTrip || ShareItemKind.clubInvite =>
        InviteRideCardArtwork(payload: payload, size: size),
      ShareItemKind.friendInvite => InviteFriendCardArtwork(payload: payload),
      ShareItemKind.badge => BadgeShareCardArtwork(payload: payload),
      ShareItemKind.rideReport => TripCardArtwork(
          data: payload.rideData ??
              RideShareData(
                tripName: payload.title,
                date: DateTime.now(),
                distanceM: 0,
                riders: payload.memberCount,
                stops: 0,
                to: payload.placeLabel,
              ),
          config: (payload.cardConfig ?? const TripCardConfig()).copyWith(size: size),
        ),
      ShareItemKind.guardianLive => const SizedBox.shrink(),
    };
  }
}

/// Customizable trip card supporting `PhotoFull`, `PhotoStats`, and `RouteSketch` in 9:16 or 1:1.
class TripCardArtwork extends StatelessWidget {
  final RideShareData data;
  final TripCardConfig config;

  const TripCardArtwork({super.key, required this.data, required this.config});

  @override
  Widget build(BuildContext context) {
    final isSquare = config.size == ShareCardSize.square;
    const baseW = 540.0;
    final baseH = isSquare ? 540.0 : 960.0;

    final zones = PrivatePlacesStore.shared.places;
    final sanitized = TripCardPrivacy.sanitizeTrail(
      data.sketch,
      breaks: data.sketchBreaks,
      zones: zones,
      trimM: TripCardPrivacy.defaultTrimM,
    );

    final facts = _selectedFactValues();
    final dateLabel = _dateLabel();

    return AspectRatio(
      aspectRatio: config.size.aspectRatio,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: baseW,
          height: baseH,
          child: switch (config.layout) {
            TripCardLayout.photoFull => _PhotoFullCard(
                baseH: baseH,
                title: config.title,
                caption: config.caption,
                dateLabel: dateLabel,
                facts: facts,
                photoPath: config.photoPath,
                framing: config.framing,
                corner: config.watermarkCorner,
              ),
            TripCardLayout.photoStats => _PhotoStatsCard(
                baseH: baseH,
                dark: config.theme == TripCardThemeMode.dark,
                title: config.title,
                caption: config.caption,
                dateLabel: dateLabel,
                facts: facts,
                photoPath: config.photoPath,
                framing: config.framing,
                points: sanitized.points,
                breaks: sanitized.breaks,
                corner: config.watermarkCorner,
              ),
            TripCardLayout.routeSketch => _RouteSketchCard(
                baseH: baseH,
                dark: config.theme == TripCardThemeMode.dark,
                title: config.title,
                caption: config.caption,
                dateLabel: dateLabel,
                facts: facts,
                points: sanitized.points,
                breaks: sanitized.breaks,
                corner: config.watermarkCorner,
              ),
          },
        ),
      ),
    );
  }

  String _dateLabel() {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final d = data.date;
    final base = '${d.day} ${m[d.month - 1]} ${d.year}';
    if (!config.includeTimeOfDay) return base;
    final hh = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final mm = d.minute.toString().padLeft(2, '0');
    final ap = d.hour >= 12 ? 'pm' : 'am';
    return '$base · $hh:$mm $ap';
  }

  List<({String value, String label})> _selectedFactValues() {
    final out = <({String value, String label})>[];
    for (final f in config.facts) {
      switch (f) {
        case TripCardFact.distance:
          if (data.hasDistance && data.hasSplitSeats) {
            final rM = data.riddenM ?? (data.distanceM - data.pillionM!).clamp(0.0, double.infinity);
            out.add((value: formatDistance(rM), label: 'ridden'));
            out.add((value: formatDistance(data.pillionM!), label: 'pillion'));
          } else if (data.hasDistance) {
            out.add((value: formatDistance(data.distanceM), label: 'distance'));
          }
        case TripCardFact.time:
          if (data.hasRiding) {
            out.add((value: formatDuration(Duration(milliseconds: data.ridingMs!)), label: 'riding'));
          }
        case TripCardFact.riders:
          if (data.riders > 0) {
            out.add((value: '${data.riders}', label: data.riders == 1 ? 'rider' : 'riders'));
          }
        case TripCardFact.places:
          if (data.to.trim().isNotEmpty) {
            out.add((value: data.to.trim(), label: 'destination'));
          }
        case TripCardFact.climb:
          if (data.stops > 0) {
            out.add((value: '${data.stops}', label: data.stops == 1 ? 'stop' : 'stops'));
          }
      }
    }
    if (out.isEmpty) {
      out.add((value: data.hasDistance ? formatDistance(data.distanceM) : 'Safe ride', label: 'coroute'));
    }
    return out;
  }
}

class _LockedWatermarkBar extends StatelessWidget {
  final WatermarkCorner corner;
  final bool darkSurface;
  final bool pillBadge;

  const _LockedWatermarkBar({
    required this.corner,
    required this.darkSurface,
    this.pillBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final tagline = Expanded(
      child: Text(
        'Ride together. Stay safe.',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: corner == WatermarkCorner.bottomLeft ? TextAlign.right : TextAlign.left,
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: darkSurface
              ? CoRouteBrand.paper.withValues(alpha: 0.80)
              : AppPalette.light.text2,
        ),
      ),
    );
    final wordmark = pillBadge
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: CoRouteBrand.ink,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const CoRouteWordmark(fontSize: 22, color: CoRouteBrand.paper),
          )
        : CoRouteWordmark(
            fontSize: 22,
            color: darkSurface ? CoRouteBrand.paper : CoRouteBrand.ink,
          );

    return Row(
      children: corner == WatermarkCorner.bottomLeft
          ? [wordmark, const SizedBox(width: 12), tagline]
          : [tagline, const SizedBox(width: 12), wordmark],
    );
  }
}

class _PhotoBackdrop extends StatelessWidget {
  final String? photoPath;
  final PhotoFraming framing;
  const _PhotoBackdrop({required this.photoPath, this.framing = PhotoFraming.centred});

  @override
  Widget build(BuildContext context) {
    if (photoPath != null && photoPath!.trim().isNotEmpty) {
      final f = File(photoPath!);
      if (f.existsSync()) {
        // v3.60.0 review: the rider's zoom and position (scaled around the kept point, so the frame stays covered).
        final fr = framing.clamped();
        final at = Alignment(fr.ax, fr.ay);
        return ClipRect(
          child: Transform.scale(
            scale: fr.zoom,
            alignment: at,
            child: Image.file(
              f,
              fit: BoxFit.cover,
              alignment: at,
              errorBuilder: (_, _, _) => const _IllustratedGhatPlaceholder(),
            ),
          ),
        );
      }
    }
    return const _IllustratedGhatPlaceholder();
  }
}

class _IllustratedGhatPlaceholder extends StatelessWidget {
  const _IllustratedGhatPlaceholder();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _GhatArtPainter());
  }
}

class _GhatArtPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = ShareCardPalette.skyAmber);
    canvas.drawCircle(Offset(w * 0.70, h * 0.26), w * 0.13, Paint()..color = ShareCardPalette.sunCream);

    final ridge1 = Path()
      ..moveTo(0, h * 0.44)
      ..lineTo(w * 0.22, h * 0.34)
      ..lineTo(w * 0.43, h * 0.42)
      ..lineTo(w * 0.67, h * 0.31)
      ..lineTo(w, h * 0.41)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(ridge1, Paint()..color = ShareCardPalette.ridgeMist);

    final ridge2 = Path()
      ..moveTo(0, h * 0.54)
      ..lineTo(w * 0.26, h * 0.46)
      ..lineTo(w * 0.56, h * 0.54)
      ..lineTo(w * 0.78, h * 0.47)
      ..lineTo(w, h * 0.52)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(ridge2, Paint()..color = ShareCardPalette.ridgeMid);

    final ridge3 = Path()
      ..moveTo(0, h * 0.67)
      ..lineTo(w * 0.30, h * 0.60)
      ..lineTo(w * 0.63, h * 0.68)
      ..lineTo(w, h * 0.62)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(ridge3, Paint()..color = ShareCardPalette.ridgeDeep);

    final road = Path()
      ..moveTo(w * 0.46, h)
      ..cubicTo(w * 0.46, h * 0.83, w * 0.78, h * 0.79, w * 0.61, h * 0.67)
      ..cubicTo(w * 0.52, h * 0.60, w * 0.56, h * 0.56, w * 0.61, h * 0.54);
    canvas.drawPath(
      road,
      Paint()
        ..color = ShareCardPalette.asphalt
        ..strokeWidth = w * 0.12
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PhotoFullCard extends StatelessWidget {
  final double baseH;
  final String title;
  final String caption;
  final String dateLabel;
  final List<({String value, String label})> facts;
  final String? photoPath;
  final PhotoFraming framing;
  final WatermarkCorner corner;

  const _PhotoFullCard({
    required this.baseH,
    required this.title,
    required this.caption,
    required this.dateLabel,
    required this.facts,
    required this.photoPath,
    this.framing = PhotoFraming.centred,
    required this.corner,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ShareCardPalette.ridgeDeep,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _PhotoBackdrop(photoPath: photoPath, framing: framing),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: baseH * 0.46,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    CoRouteBrand.ink.withValues(alpha: 0.0),
                    CoRouteBrand.ink.withValues(alpha: 0.72),
                    CoRouteBrand.ink.withValues(alpha: 0.88),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 36,
            top: 36,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: CoRouteBrand.ink.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                dateLabel,
                style: TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: CoRouteBrand.paper,
                ),
              ),
            ),
          ),
          Positioned(
            left: 36,
            right: 36,
            bottom: 36,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: baseH > 600 ? 64 : 46,
                    height: 0.98,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.2,
                    color: CoRouteBrand.paper,
                  ),
                ),
                if (caption.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 21,
                      fontWeight: FontWeight.w500,
                      color: CoRouteBrand.paper.withValues(alpha: 0.92),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final f in facts.take(4))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: CoRouteBrand.paper.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              f.value,
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                color: CoRouteBrand.paper,
                              ),
                            ),
                            Text(
                              f.label,
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 14,
                                color: CoRouteBrand.paper.withValues(alpha: 0.85),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                _LockedWatermarkBar(corner: corner, darkSurface: true, pillBadge: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoStatsCard extends StatelessWidget {
  final double baseH;
  final bool dark;
  final String title;
  final String caption;
  final String dateLabel;
  final List<({String value, String label})> facts;
  final String? photoPath;
  final PhotoFraming framing;
  final List<LatLng> points;
  final Set<int> breaks;
  final WatermarkCorner corner;

  const _PhotoStatsCard({
    required this.baseH,
    required this.dark,
    required this.title,
    required this.caption,
    required this.dateLabel,
    required this.facts,
    required this.photoPath,
    this.framing = PhotoFraming.centred,
    required this.points,
    required this.breaks,
    required this.corner,
  });

  @override
  Widget build(BuildContext context) {
    final bg = dark ? CoRouteBrand.ink : CoRouteBrand.paper;
    final fg = dark ? CoRouteBrand.paper : CoRouteBrand.ink;
    final sub = dark ? ShareCardPalette.darkSub : AppPalette.light.text2;
    final rule = dark ? ShareCardPalette.darkRule : ShareCardPalette.lightRule;
    final photoH = baseH > 600 ? 450.0 : 210.0;

    return Container(
      color: bg,
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: SizedBox(
              height: photoH,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _PhotoBackdrop(photoPath: photoPath, framing: framing),
                  Positioned(
                    left: 16,
                    top: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: CoRouteBrand.ink,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        dateLabel,
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: CoRouteBrand.paper,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: baseH > 600 ? 52 : 34,
              height: 0.98,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.0,
              color: fg,
            ),
          ),
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppTheme.fontFamily,
                fontSize: 18,
                color: sub,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              SizedBox(
                width: 144,
                height: 112,
                child: TrimmedRouteSketch(points: points, breaks: breaks, strokeWidth: 7),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Wrap(
                  spacing: 22,
                  runSpacing: 12,
                  children: [
                    for (final f in facts.take(4))
                      SizedBox(
                        width: 136,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              f.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: fg,
                              ),
                            ),
                            Text(
                              f.label,
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 14,
                                color: sub,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.only(top: 16),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: rule, width: 2))),
            child: _LockedWatermarkBar(corner: corner, darkSurface: dark),
          ),
        ],
      ),
    );
  }
}

class _RouteSketchCard extends StatelessWidget {
  final double baseH;
  final bool dark;
  final String title;
  final String caption;
  final String dateLabel;
  final List<({String value, String label})> facts;
  final List<LatLng> points;
  final Set<int> breaks;
  final WatermarkCorner corner;

  const _RouteSketchCard({
    required this.baseH,
    required this.dark,
    required this.title,
    required this.caption,
    required this.dateLabel,
    required this.facts,
    required this.points,
    required this.breaks,
    required this.corner,
  });

  @override
  Widget build(BuildContext context) {
    final bg = dark ? CoRouteBrand.ink : CoRouteBrand.paper;
    final fg = dark ? CoRouteBrand.paper : CoRouteBrand.ink;
    final eyebrowColor = dark ? CoRouteBrand.tealLight : CoRouteBrand.teal;
    final sub = dark ? ShareCardPalette.darkSub : AppPalette.light.text2;

    return Container(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: 0.90,
              child: Padding(
                padding: EdgeInsets.only(top: baseH * 0.18, bottom: baseH * 0.24, left: 24, right: 24),
                child: TrimmedRouteSketch(points: points, breaks: breaks, strokeWidth: 14),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${dateLabel.toUpperCase()} · COROUTE',
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: eyebrowColor,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: baseH > 600 ? 60 : 52,
                    height: 0.96,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.1,
                    color: fg,
                  ),
                ),
                if (caption.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 18, color: sub),
                  ),
                ],
                const Spacer(),
                Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    for (final f in facts.take(4))
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.value,
                            style: TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: fg,
                            ),
                          ),
                          Text(
                            f.label,
                            style: TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              fontSize: 14,
                              color: sub,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                _LockedWatermarkBar(corner: corner, darkSurface: dark),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Square / Story ride, trip, or club invite share image with ride code + real scannable QR code.
class InviteRideCardArtwork extends StatelessWidget {
  final ShareItemPayload payload;
  final ShareCardSize size;

  const InviteRideCardArtwork({
    super.key,
    required this.payload,
    this.size = ShareCardSize.square,
  });

  @override
  Widget build(BuildContext context) {
    final isStory = size == ShareCardSize.story;
    const baseW = 540.0;
    final baseH = isStory ? 960.0 : 540.0;
    final hostInitial = payload.hostName.isNotEmpty ? payload.hostName[0].toUpperCase() : 'C';
    final eyebrow = switch (payload.kind) {
      ShareItemKind.clubInvite => 'CLUB INVITE',
      ShareItemKind.plannedTrip => 'PLANNED RIDE',
      _ => "YOU'RE INVITED",
    };
    final subtitleHost = switch (payload.kind) {
      ShareItemKind.clubInvite => payload.city.isNotEmpty ? payload.city : 'Riding club on CoRoute',
      _ => payload.hostName.isNotEmpty ? 'Ride with ${payload.hostName}' : 'Group ride on CoRoute',
    };

    return AspectRatio(
      aspectRatio: size.aspectRatio,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Container(
          width: baseW,
          height: baseH,
          color: CoRouteBrand.teal,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _InviteRoadBgPainter(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: const BoxDecoration(
                            color: CoRouteBrand.paper,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            hostInitial,
                            style: TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: CoRouteBrand.teal,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eyebrow,
                                style: TextStyle(
                                  fontFamily: AppTheme.fontFamily,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: CoRouteBrand.paper.withValues(alpha: 0.85),
                                ),
                              ),
                              Text(
                                subtitleHost,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: AppTheme.fontFamily,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: CoRouteBrand.paper,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Text(
                      payload.title.isEmpty ? 'Group ride' : payload.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 52,
                        height: 0.96,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.1,
                        color: CoRouteBrand.paper,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (payload.whenText.isNotEmpty)
                      Text(
                        payload.whenText,
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          color: CoRouteBrand.paper,
                        ),
                      ),
                    if (payload.memberCount > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${payload.memberCount} ${payload.memberCount == 1 ? 'rider' : 'riders'} going',
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: CoRouteBrand.paper.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (payload.code.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: CoRouteBrand.ink,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        payload.kind == ShareItemKind.clubInvite ? 'CLUB CODE' : 'RIDE CODE',
                                        style: TextStyle(
                                          fontFamily: AppTheme.fontFamily,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: ShareCardPalette.darkSub,
                                        ),
                                      ),
                                      Text(
                                        payload.code,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: AppTheme.fontFamily,
                                          fontSize: 28,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 2,
                                          color: CoRouteBrand.paper,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 14),
                              const CoRouteWordmark(fontSize: 24, color: CoRouteBrand.paper),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (payload.link.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: CoRouteBrand.paper,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              children: [
                                QrCodeWidget(data: payload.link, size: 112),
                                const SizedBox(height: 6),
                                Text(
                                  'Scan to join',
                                  style: TextStyle(
                                    fontFamily: AppTheme.fontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: CoRouteBrand.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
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
}

class _InviteRoadBgPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(size.width * 0.61, size.height)
      ..cubicTo(size.width * 0.63, size.height * 0.80, size.width * 0.87, size.height * 0.74, size.width * 0.80, size.height * 0.56)
      ..cubicTo(size.width * 0.74, size.height * 0.43, size.width * 0.87, size.height * 0.31, size.width * 1.04, size.height * 0.28);
    canvas.drawPath(
      p,
      Paint()
        ..color = ShareCardPalette.waterTeal
        ..strokeWidth = 64
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      p,
      Paint()
        ..color = CoRouteBrand.tealLight
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Square friend-invite / referral card matching `InviteFriend.dc.html`.
class InviteFriendCardArtwork extends StatelessWidget {
  final ShareItemPayload payload;
  const InviteFriendCardArtwork({super.key, required this.payload});

  @override
  Widget build(BuildContext context) {
    final name = payload.hostName.trim().isEmpty ? 'COROUTE RIDER' : payload.hostName.toUpperCase();
    final initial = name[0];
    return AspectRatio(
      aspectRatio: 1,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Container(
          width: 540,
          height: 540,
          color: CoRouteBrand.paper,
          child: Stack(
            children: [
              Positioned(
                right: -60,
                top: -60,
                child: Container(
                  width: 280,
                  height: 280,
                  decoration: BoxDecoration(
                    color: AppPalette.light.tint,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Positioned(
                right: 40,
                top: 40,
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    color: CoRouteBrand.teal,
                    shape: BoxShape.circle,
                    border: Border.all(color: CoRouteBrand.paper, width: 6),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 52,
                      fontWeight: FontWeight.w800,
                      color: CoRouteBrand.paper,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    Text(
                      'FROM $name',
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppPalette.light.accentText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: 330,
                      child: Text(
                        'Ride with me on CoRoute',
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 56,
                          height: 0.96,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.1,
                          color: CoRouteBrand.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    _bullet('See the whole group on one map', CoRouteBrand.teal),
                    const SizedBox(height: 8),
                    _bullet('Talk without a headset', CoRouteBrand.teal),
                    const SizedBox(height: 8),
                    _bullet('Help reaches you fast', CoRouteBrand.amber),
                    const Spacer(),
                    Row(
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            decoration: BoxDecoration(
                              color: CoRouteBrand.ink,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              payload.code.isNotEmpty ? 'Code ${payload.code}' : 'Android app',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: CoRouteBrand.paper,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const CoRouteWordmark(fontSize: 26, color: CoRouteBrand.ink),
                      ],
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

  Widget _bullet(String text, Color dot) {
    return Row(
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: AppPalette.light.text2,
            ),
          ),
        ),
      ],
    );
  }
}

/// Square milestone / badge card.
class BadgeShareCardArtwork extends StatelessWidget {
  final ShareItemPayload payload;
  const BadgeShareCardArtwork({super.key, required this.payload});

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Container(
          width: 540,
          height: 540,
          color: CoRouteBrand.ink,
          padding: const EdgeInsets.all(32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'COROUTE MILESTONE',
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      color: CoRouteBrand.tealLight,
                    ),
                  ),
                  const CoRouteAppIcon(size: 56, semanticLabel: null),
                ],
              ),
              const Spacer(),
              Container(
                width: 64,
                height: 6,
                decoration: BoxDecoration(
                  color: CoRouteBrand.amber,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                payload.title.isEmpty ? 'CoRoute Milestone' : payload.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  fontSize: 54,
                  height: 0.98,
                  fontWeight: FontWeight.w800,
                  color: CoRouteBrand.paper,
                ),
              ),
              if (payload.badgeMetric.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  payload.badgeMetric,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: CoRouteBrand.tealLight,
                  ),
                ),
              ],
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      payload.whenText.isNotEmpty ? payload.whenText : 'Ride together. Stay safe.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 15,
                        color: ShareCardPalette.darkSub,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const CoRouteWordmark(fontSize: 24, color: CoRouteBrand.paper),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
