import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/app_motion.dart';
import '../../domain/journey/journey_colors.dart';
import '../../domain/report/replay_board.dart';

/// v3.57.6 (owner: replay must follow the app theme): the replay panel, leaderboard, chips and banner use
/// the app theme (light or dark) instead of a forced night palette. Getters, so they follow a theme switch.
class ReplayPalette {
  ReplayPalette._();
  static Color get bg => AppTheme.background;
  static Color get card => AppTheme.surface;
  static Color get line => AppTheme.border;
  static Color get text => AppTheme.textPrimary;
  static Color get text2 => AppTheme.textMuted;
  static Color get muted => AppTheme.textMuted;

  /// Leader / finish: the app's accent as readable text, tonal fill from [goldSoft].
  static Color get gold => AppTheme.accentStrong;
  static Color get goldSoft => AppTheme.accentSoft;
  static Color get up => AppTheme.success;
  static Color get down => AppTheme.danger;

  /// Controls (play, speed chips, scrubber): the app's primary.
  static Color get accent => AppTheme.primary;
  static Color get onAccent => AppTheme.onPrimary;

  /// Initial on a rider colour disc: black or white ink, whichever has more contrast.
  static Color inkOn(Color c) => Color(JourneyColors.inkOn(c.toARGB32()));
}

/// The live leaderboard by speed: one row per rider, re-ordered with a slide when ranks change.
/// Children keep a stable order (by rider) so every row animates from where it was.
class ReplayLeaderboard extends StatelessWidget {
  final List<BoardRow> rows;
  final Map<String, Color> colors;
  final String? focusUserId;
  static const rowH = 54.0;

  const ReplayLeaderboard({super.key, required this.rows, required this.colors, this.focusUserId});

  @override
  Widget build(BuildContext context) {
    final index = {for (var i = 0; i < rows.length; i++) rows[i].rider.userId: i};
    final stable = List<BoardRow>.of(rows)..sort((a, b) => a.rider.userId.compareTo(b.rider.userId));
    return Semantics(
      label: 'Leaderboard by speed',
      child: SizedBox(
        height: rows.length * rowH,
        child: Stack(children: [
          for (final r in stable)
            AnimatedPositioned(
              key: ValueKey(r.rider.userId),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              top: index[r.rider.userId]! * rowH,
              height: rowH,
              child: _Row(row: r, color: colors[r.rider.userId] ?? ReplayPalette.accent, focus: r.rider.userId == focusUserId),
            ),
        ]),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final BoardRow row;
  final Color color;
  final bool focus;
  const _Row({required this.row, required this.color, required this.focus});

  @override
  Widget build(BuildContext context) {
    final r = row.rider;
    final riding = r.state == RiderReplayState.riding;
    final dim = r.state == RiderReplayState.left || r.state == RiderReplayState.notStarted || r.state == RiderReplayState.noSignal;
    final name = r.name.isEmpty ? 'Rider' : r.name;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: row.leader ? ReplayPalette.goldSoft : ReplayPalette.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: row.leader ? ReplayPalette.gold.withValues(alpha: 0.7) : (focus ? color.withValues(alpha: 0.7) : ReplayPalette.line)),
        ),
        child: AnimatedOpacity(
          duration: AppMotion.fast,
          opacity: dim ? 0.55 : 1,
          child: Row(children: [
            SizedBox(
              width: 22,
              child: Text('${row.rank}', textAlign: TextAlign.center, style: TextStyle(color: row.leader ? ReplayPalette.gold : ReplayPalette.text2, fontWeight: FontWeight.w800, fontSize: 15)),
            ),
            SizedBox(
              width: 14,
              child: row.move == 0
                  ? null
                  : Icon(row.move > 0 ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 20, color: row.move > 0 ? ReplayPalette.up : ReplayPalette.down),
            ),
            const SizedBox(width: 4),
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(color: ReplayPalette.card, width: 2),
                boxShadow: riding ? [BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 8)] : null,
              ),
              child: Text(name.characters.first.toUpperCase(), style: TextStyle(color: ReplayPalette.inkOn(color), fontWeight: FontWeight.w800, fontSize: 14)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ReplayPalette.text, fontWeight: FontWeight.w700, fontSize: 14)),
                Text('${r.km.toStringAsFixed(1)} km · ${riding ? 'riding' : r.label}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ReplayPalette.text2, fontSize: 12)),
              ]),
            ),
            if (riding)
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '${r.kmh}', style: TextStyle(color: row.leader ? ReplayPalette.gold : ReplayPalette.text, fontWeight: FontWeight.w800, fontSize: 20, fontFeatures: const [FontFeature.tabularFigures()])),
                  TextSpan(text: ' km/h', style: TextStyle(color: ReplayPalette.muted, fontSize: 11)),
                ]),
              )
            else
              Icon(_stateIcon(r.state), size: 18, color: ReplayPalette.muted),
          ]),
        ),
      ),
    );
  }

  static IconData _stateIcon(RiderReplayState s) => switch (s) {
        RiderReplayState.stopped => Icons.pause_circle_outline_rounded,
        RiderReplayState.noSignal => Icons.signal_cellular_connected_no_internet_0_bar_rounded,
        RiderReplayState.left => Icons.logout_rounded,
        RiderReplayState.finished => Icons.flag_rounded,
        _ => Icons.schedule_rounded,
      };
}

/// Night / Sunrise / Day / Sunset chip over the map.
class ReplayPhaseChip extends StatelessWidget {
  final DayPhase phase;
  const ReplayPhaseChip({super.key, required this.phase});

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (phase) {
      DayPhase.night => ('Night', Icons.nightlight_round, AppTheme.info),
      DayPhase.sunrise => ('Sunrise', Icons.wb_twilight_rounded, AppTheme.accentStrong),
      DayPhase.day => ('Day', Icons.wb_sunny_rounded, AppTheme.accentStrong),
      DayPhase.sunset => ('Sunset', Icons.wb_twilight_rounded, AppTheme.danger),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 400),
      child: Container(
        key: ValueKey(phase),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: ReplayPalette.card.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.6)),
          boxShadow: const [BoxShadow(color: AppScrims.shadow15, blurRadius: 6, offset: Offset(0, 1))],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
        ]),
      ),
    );
  }
}

/// The moment banner over the map (stop, sunrise, rider left, no signal, finish).
class ReplayToastBanner extends StatelessWidget {
  final ReplayToast? toast;
  const ReplayToastBanner({super.key, required this.toast});

  @override
  Widget build(BuildContext context) {
    final t = toast;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      transitionBuilder: (c, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, -0.3), end: Offset.zero).animate(a), child: c)),
      child: t == null
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Container(
              key: ValueKey('${t.kind}${t.from}${t.title}'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: ReplayPalette.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: ReplayPalette.line)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(_icon(t.kind), size: 18, color: _color(t.kind)),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ReplayPalette.text, fontWeight: FontWeight.w700, fontSize: 13)),
                    if (t.subtitle.isNotEmpty) Text(t.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ReplayPalette.text2, fontSize: 12)),
                  ]),
                ),
              ]),
            ),
    );
  }

  static IconData _icon(String k) => switch (k) {
        'start' => Icons.play_arrow_rounded,
        'stop' => Icons.local_cafe_rounded,
        'sunrise' => Icons.wb_twilight_rounded,
        'sunset' => Icons.wb_twilight_rounded,
        'left' => Icons.logout_rounded,
        'nosignal' => Icons.signal_cellular_connected_no_internet_0_bar_rounded,
        'finish' => Icons.flag_rounded,
        _ => Icons.info_outline_rounded,
      };

  static Color _color(String k) => switch (k) {
        'sunrise' || 'sunset' => AppTheme.accentStrong,
        'left' || 'nosignal' => ReplayPalette.down,
        'finish' => ReplayPalette.gold,
        _ => ReplayPalette.accent,
      };
}

/// Live speed and elevation capsule shown on the replay map.
class ReplayTelemetryPill extends StatelessWidget {
  final int speedKmh;
  final int? elevationM;
  const ReplayTelemetryPill({super.key, required this.speedKmh, this.elevationM});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ReplayPalette.card.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ReplayPalette.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.speed_rounded, size: 15, color: ReplayPalette.accent),
            const SizedBox(width: 5),
            Text(
              '$speedKmh km/h',
              style: TextStyle(
                color: ReplayPalette.text,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (elevationM != null) ...[
              const SizedBox(width: 10),
              Icon(Icons.terrain_rounded, size: 15, color: ReplayPalette.text2),
              const SizedBox(width: 4),
              Text(
                '$elevationM m',
                style: TextStyle(
                  color: ReplayPalette.text2,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Behind the scrubber: the group's top speed (and optional elevation profile) as a strip, and a tick at each stop.
class ReplayStripPainter extends CustomPainter {
  final List<int> strip;
  final List<double> stopMarks; // 0..1 along the ride
  final List<double> elevationStrip; // optional 0..1 normalised heights
  ReplayStripPainter(this.strip, this.stopMarks, {this.elevationStrip = const []});

  @override
  void paint(Canvas canvas, Size size) {
    if (strip.isNotEmpty) {
      final top = strip.reduce((a, b) => a > b ? a : b);
      final w = size.width / strip.length;
      final p = Paint();
      for (var i = 0; i < strip.length; i++) {
        final f = top <= 0 ? 0.0 : strip[i] / top;
        final h = 2 + (size.height - 2) * f;
        p.color = Color.lerp(AppTheme.primarySoft, ReplayPalette.accent, f)!.withValues(alpha: 0.55);
        canvas.drawRect(Rect.fromLTWH(i * w, size.height - h, w - 0.5, h), p);
      }
    }
    if (elevationStrip.length >= 2) {
      final path = Path();
      for (var i = 0; i < elevationStrip.length; i++) {
        final x = (i / (elevationStrip.length - 1)) * size.width;
        final y = size.height - (2 + (size.height - 4) * elevationStrip[i].clamp(0.0, 1.0));
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = ReplayPalette.text2.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
    final m = Paint()..color = AppTheme.accent;
    for (final s in stopMarks) {
      canvas.drawCircle(Offset(s * size.width, size.height - 2), 3, m);
    }
  }

  @override
  bool shouldRepaint(ReplayStripPainter old) =>
      old.strip != strip || old.stopMarks != stopMarks || old.elevationStrip != elevationStrip;
}
