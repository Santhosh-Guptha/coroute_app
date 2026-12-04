import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ui/ui.dart';
import '../../domain/journey/journey_insights.dart';
import '../../domain/ride/ride_kind.dart';
import '../widgets/person.dart';
import 'journey_data.dart';
import 'journey_map.dart';
import 'journey_palette.dart';

/// A rider shown under "Rode with".
class JourneyRider {
  final String userId;
  final String name;
  final Color? color;
  const JourneyRider(this.userId, this.name, this.color);
}

/// v3.65 ride journey summary (design artboard "Main"): hero map with the time-of-day route, the
/// ride's kicker and title, three big numbers, riding vs stopped, highlights, badges, the crew, the
/// safety recap and the actions. Only real values: anything unknown is left out.
class JourneySummaryView extends StatefulWidget {
  final JourneyData data;
  final String groupId;
  final String rideKey;
  final List<JourneyRider> rodeWith;
  final VoidCallback? onRelive;
  final VoidCallback? onShare;
  final VoidCallback? onRoute;
  final VoidCallback? onExpenses;
  final VoidCallback? onRate;
  final ValueChanged<StoryFilter>? onStory;
  final VoidCallback? onCrew;
  final Widget? banner;
  final List<Widget> footer;
  final RideKind? rideKind;
  final int tripDay;

  const JourneySummaryView({
    super.key,
    required this.data,
    this.groupId = '',
    this.rideKey = '',
    this.rodeWith = const [],
    this.onRelive,
    this.onShare,
    this.onRoute,
    this.onExpenses,
    this.onRate,
    this.onStory,
    this.onCrew,
    this.banner,
    this.footer = const [],
    this.rideKind,
    this.tripDay = 1,
  });

  /// SharedPreferences: every badge this rider has earned (ids), and per ride the ones new on it.
  static const String earnedKey = 'journey_badges_v1';
  static String newKey(String ride) => 'journey_badges_new_$ride';

  @override
  State<JourneySummaryView> createState() => _JourneySummaryViewState();
}

class _JourneySummaryViewState extends State<JourneySummaryView> {
  Set<String> _new = const {};

  @override
  void initState() {
    super.initState();
    _saveBadges();
  }

  @override
  void didUpdateWidget(covariant JourneySummaryView old) {
    super.didUpdateWidget(old);
    if (old.data.badges.length != widget.data.badges.length) _saveBadges();
  }

  /// Keeps earned badges in the phone's storage; the ones first earned on this ride show as new.
  Future<void> _saveBadges() async {
    final earned = [for (final b in widget.data.badges) if (b.earned) b.id];
    if (earned.isEmpty || widget.rideKey.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final had = (prefs.getStringList(JourneySummaryView.earnedKey) ?? const <String>[]).toSet();
      final storedNew = prefs.getStringList(JourneySummaryView.newKey(widget.rideKey));
      final fresh = storedNew?.toSet() ?? JourneyBadges.newOnes(widget.data.badges, had);
      await prefs.setStringList(JourneySummaryView.earnedKey, {...had, ...earned}.toList());
      if (storedNew == null) await prefs.setStringList(JourneySummaryView.newKey(widget.rideKey), fresh.toList());
      if (mounted) setState(() => _new = fresh);
    } catch (_) {
      // Storage unavailable: badges still show, just without "new".
    }
  }

  String _hm(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));
  String _dur(int ms) => formatDuration(Duration(milliseconds: ms));

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ColoredBox(
      color: JP.bg,
      child: ListView(
        padding: EdgeInsets.only(bottom: 24 + bottom),
        children: [
          _hero(d),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.banner != null) ...[const SizedBox(height: 12), widget.banner!],
                    const SizedBox(height: 18),
                    Text(d.kicker, style: JP.kicker),
                    const SizedBox(height: 6),
                    Text(d.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: JP.title),
                    const SizedBox(height: 6),
                    Text(_subtitle(d), style: JP.caption),
                    const SizedBox(height: 22),
                    _stats(d),
                    if (d.ridingShare != null) ...[const SizedBox(height: 22), _bar(d)],
                    if (d.highlights.isNotEmpty) ...[
                      JourneyHeader('Highlights', trailing: widget.onStory == null ? null : _link('Ride story', () => widget.onStory!(StoryFilter.all))),
                      _highlights(d),
                    ],
                    if (d.badges.isNotEmpty) ...[
                      JourneyHeader(d.badges.any((b) => b.earned) ? 'Badges earned' : 'Next badge',
                          trailing: _new.isEmpty ? null : _pill('${_new.length} new')),
                      _badges(d),
                    ],
                    if (widget.rodeWith.isNotEmpty) ...[
                      const JourneyHeader('Rode with'),
                      _rodeWith(d),
                    ],
                    if (!d.safety.isEmpty) ...[
                      const JourneyHeader('Safety recap'),
                      _safety(d),
                    ],
                    const SizedBox(height: 26),
                    _actions(),
                    ...widget.footer,
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _subtitle(JourneyData d) {
    final kindLabel = switch (widget.rideKind) {
      RideKind.commute => 'Commute',
      RideKind.destination => 'Meet there',
      RideKind.meetup => 'Meet & ride',
      RideKind.long => widget.tripDay > 1 ? 'Long tour · ${widget.tripDay} days' : 'Long tour',
      RideKind.together || null => null,
    };
    final parts = <String>[
      ?kindLabel,
      if (d.startMs > 0) DateFormat('EEE d MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(d.startMs)),
      if (d.startPlace.isNotEmpty && d.finishPlace.isNotEmpty && '${d.startPlace} to ${d.finishPlace}' != d.title) '${d.startPlace} to ${d.finishPlace}',
      if (d.startMs > 0 && d.endMs > d.startMs) '${_hm(d.startMs)} to ${_hm(d.endMs)}',
    ];
    return parts.join(' · ');
  }

  Widget _hero(JourneyData d) {
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * 0.36).clamp(190.0, 300.0),
      child: Stack(children: [
        Positioned.fill(
          child: d.hasRoute
              ? Semantics(label: 'Map of your route, coloured by the time of day', child: ExcludeSemantics(child: JourneyMap(data: d)))
              : DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [JP.actionSoft, JP.bg]),
                  ),
                ),
        ),
        // Fade into the page (the page's own background, light or dark).
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 64,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [JP.bg.withValues(alpha: 0), JP.bg])),
            ),
          ),
        ),
        if (d.startMs > 0)
          Positioned(
            left: 16,
            top: 14,
            right: 16,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              _chip(d.startPhase == DayPhase.night ? Icons.nightlight_round : Icons.wb_twilight_rounded, JP.phaseText(d.startPhase), '${_hm(d.startMs)} ${d.startWords}'),
              if (d.endMs > d.startMs) _chip(Icons.sports_score_rounded, JP.goldText, '${_hm(d.endMs)} ${d.finishPlace.isEmpty ? 'finish' : d.finishPlace}'),
            ]),
          ),
      ]),
    );
  }

  Widget _chip(IconData icon, Color c, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: JP.card.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(20), border: Border.all(color: JP.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: c),
          const SizedBox(width: 6),
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.caption.copyWith(color: JP.text, fontWeight: FontWeight.w600))),
        ]),
      );

  Widget _stats(JourneyData d) {
    final dur = d.durationMs > 0 ? Duration(milliseconds: d.durationMs) : null;
    final hasSplit = (d.pillionKm ?? 0) > 0;
    final cells = <(String, String)>[
      if (hasSplit) ...[
        ((d.riddenKm ?? (d.distanceKm - d.pillionKm!)).round().toString(), 'km ridden'),
        (d.pillionKm!.round().toString(), 'km pillion'),
      ] else if (d.distanceKm > 0)
        (d.distanceKm.round().toString(), 'km ridden'),
      if (dur != null) ('${dur.inHours}:${(dur.inMinutes % 60).toString().padLeft(2, '0')}', 'hours on the road'),
      if (d.avgKmh != null) (d.avgKmh!.round().toString(), 'km/h average'),
      // v3.62 climb: a plain fact of this ride, never ranked; left off when not known (and when the row is full).
      if (d.climbM > 0) ('${d.climbM.round()} m', 'climbed'),
    ].take(4).toList();
    if (cells.isEmpty) return const SizedBox.shrink();
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (var i = 0; i < cells.length; i++) ...[
        if (i > 0) const SizedBox(width: Space.s8),
        Expanded(
          child: Semantics(
            label: '${cells[i].$1} ${cells[i].$2}',
            child: ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s12),
                decoration: JP.cardBox(),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(cells[i].$1, style: JP.bigNumber)),
                  const SizedBox(height: Space.s4),
                  Text(cells[i].$2, maxLines: 2, style: JP.caption),
                ]),
              ),
            ),
          ),
        ),
      ],
    ]);
  }

  Widget _bar(JourneyData d) {
    final share = d.ridingShare!;
    final ride = (share * 1000).round(), stop = 1000 - ride;
    return Semantics(
      label: 'Riding ${_dur(d.movingMs)}, stopped ${_dur(d.restMs)}',
      child: ExcludeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Row(children: [
                if (ride > 0) Expanded(flex: ride, child: ColoredBox(color: JP.teal)),
                if (ride > 0 && stop > 0) const SizedBox(width: 3),
                if (stop > 0) Expanded(flex: stop, child: ColoredBox(color: JP.gold)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 4,
            children: [
              Text.rich(TextSpan(children: [TextSpan(text: _dur(d.movingMs), style: JP.bodyStrong.copyWith(color: JP.teal)), TextSpan(text: '  riding', style: JP.caption)])),
              Text.rich(TextSpan(children: [
                TextSpan(text: _dur(d.restMs), style: JP.bodyStrong.copyWith(color: JP.goldText)),
                TextSpan(text: d.stopCount > 0 ? '  at ${d.stopCount} ${d.stopCount == 1 ? 'stop' : 'stops'}' : '  stopped', style: JP.caption),
              ])),
            ],
          ),
        ]),
      ),
    );
  }

  static IconData _hIcon(HighlightKind k) => switch (k) {
        HighlightKind.sunrise => Icons.wb_twilight_rounded,
        HighlightKind.longestStop => Icons.local_cafe_rounded,
        HighlightKind.topSpeed => Icons.speed_rounded,
        HighlightKind.personalBest => Icons.emoji_events_rounded,
        HighlightKind.firstVisit => Icons.explore_rounded,
      };

  static Color _hColor(HighlightKind k) => switch (k) {
        HighlightKind.sunrise => JP.amber,
        HighlightKind.longestStop => JP.teal,
        HighlightKind.topSpeed => JP.rose,
        HighlightKind.personalBest => JP.goldText,
        HighlightKind.firstVisit => JP.green,
      };

  Widget _highlights(JourneyData d) {
    final cardWidth = (MediaQuery.sizeOf(context).width * 0.64).clamp(196.0, 260.0);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < d.highlights.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              Builder(builder: (_) {
                final h = d.highlights[i];
                final c = _hColor(h.kind);
                return Container(
                  width: cardWidth,
                  constraints: const BoxConstraints(minHeight: 148),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: JP.cardBox(),
                  child: Semantics(
                    label: '${h.title}. ${h.subtitle}',
                    child: ExcludeSemantics(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                          child: Icon(_hIcon(h.kind), color: c, size: 22),
                        ),
                        const Spacer(),
                        Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.bodyStrong),
                        const SizedBox(height: 2),
                        Text(h.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: JP.caption),
                      ]),
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _badges(JourneyData d) => LayoutBuilder(builder: (context, c) {
        final w = (c.maxWidth - 12) / 2;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final b in d.badges) SizedBox(width: w, child: _badge(b)),
        ]);
      });

  Widget _badge(JourneyBadge b) {
    final isNew = _new.contains(b.id);
    final icon = b.id == 'night_owl'
        ? Icons.nightlight_round
        : b.id == 'sunrise_rider'
            ? Icons.wb_twilight_rounded
            : b.id.startsWith('crew_')
                ? Icons.groups_rounded
                : null;
    final number = b.id.startsWith('club_') ? b.id.substring(5) : null;
    return Semantics(
      label: '${b.title}, ${b.subtitle}${b.earned ? '' : ', not earned yet'}${isNew ? ', new' : ''}',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.all(12),
          decoration: JP.cardBox(borderColor: isNew ? JP.goldText : null),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: b.earned ? JP.goldSoft : JP.card2,
                border: Border.all(color: b.earned ? JP.gold : JP.border, width: 2),
              ),
              child: number != null
                  ? Text(number, style: JP.bodyStrong.copyWith(fontSize: number.length > 3 ? 11 : 14, color: b.earned ? JP.goldText : JP.muted))
                  : Icon(icon ?? Icons.star_rounded, size: 22, color: b.earned ? JP.goldText : JP.muted),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.bodyStrong.copyWith(fontSize: 14)),
                Text(b.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.caption.copyWith(fontSize: 12)),
                if (b.progress != null) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: b.progress, minHeight: 5, backgroundColor: JP.card2, color: JP.gold),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _rodeWith(JourneyData d) {
    final shown = widget.rodeWith.take(5).toList();
    final more = widget.rodeWith.length - shown.length;
    final names = [for (final r in widget.rodeWith) r.name.trim().split(' ').first].where((n) => n.isNotEmpty).join(', ');
    final longest = d.crew.where((c) => c.honours.contains('Longest ride')).toList();
    final longestLine = longest.isEmpty
        ? ''
        : 'Longest: ${longest.map((c) => c.name.trim().split(' ').first).join(' and ')}, ${longest.first.distanceKm.round()} km';
    final body = Container(
      padding: const EdgeInsets.all(14),
      decoration: JP.cardBox(),
      child: Row(children: [
        SizedBox(
          height: 40,
          width: 40.0 + (shown.length - 1) * 28.0 + (more > 0 ? 28.0 : 0),
          child: Stack(children: [
            for (var i = 0; i < shown.length; i++)
              Positioned(
                left: i * 28.0,
                child: widget.groupId.isEmpty
                    ? DsAvatar(initialsOf(shown[i].name), size: 40, ringColor: shown[i].color)
                    : GroupRiderAvatar(groupId: widget.groupId, userId: shown[i].userId, name: shown[i].name, size: 29, ringColor: shown[i].color, overLiveRide: false, tappable: false),
              ),
            if (more > 0) Positioned(left: shown.length * 28.0, child: DsAvatar('+$more', size: 40)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(names, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.bodyStrong),
            if (longestLine.isNotEmpty) Text(longestLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.caption),
          ]),
        ),
        if (widget.onCrew != null) Icon(Icons.chevron_right_rounded, color: JP.muted),
      ]),
    );
    if (widget.onCrew == null) return body;
    return Semantics(
      button: true,
      label: 'The crew: $names',
      child: InkWell(borderRadius: BorderRadius.circular(Radii.lg), onTap: widget.onCrew, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: JP.tap), child: body)),
    );
  }

  Widget _safety(JourneyData d) {
    final s = d.safety;
    final calm = s.alerts == 0;
    final c = s.open > 0 ? JP.rose : (calm ? JP.green : JP.amber);
    final body = Container(
      padding: const EdgeInsets.all(14),
      decoration: JP.cardBox(),
      child: Row(children: [
        Icon(calm ? Icons.verified_user_rounded : Icons.shield_rounded, color: c, size: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(s.headline, style: JP.bodyStrong),
            if (s.closures.isNotEmpty) Text(s.closures, style: JP.caption),
          ]),
        ),
        if (widget.onStory != null) Text('Review', style: JP.bodyStrong.copyWith(color: JP.link, fontSize: 14)),
      ]),
    );
    if (widget.onStory == null) return body;
    return Semantics(
      button: true,
      hint: 'Opens the ride story, safety only',
      child: InkWell(borderRadius: BorderRadius.circular(Radii.lg), onTap: () => widget.onStory!(StoryFilter.safety), child: ConstrainedBox(constraints: const BoxConstraints(minHeight: JP.tap), child: body)),
    );
  }

  Widget _actions() {
    final small = <(IconData, String, VoidCallback?)>[
      if (widget.onShare != null) (Icons.ios_share_rounded, 'Share story', widget.onShare),
      if (widget.onRoute != null) (Icons.map_rounded, 'Route and stops', widget.onRoute),
      if (widget.onExpenses != null) (Icons.receipt_long_rounded, 'Split expenses', widget.onExpenses),
      if (widget.onRate != null) (Icons.star_rounded, 'Rate the ride', widget.onRate),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.onRelive != null)
        // v3.57.6: the app's primary button (teal), like every other main action in the app.
        DsButton(key: const Key('journey_relive'), label: 'Relive the ride', icon: Icons.play_arrow_rounded, onPressed: widget.onRelive),
      if (small.isNotEmpty) ...[
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, c) {
          final w = (c.maxWidth - 12) / 2;
          return Wrap(spacing: 12, runSpacing: 12, children: [
            for (final a in small)
              SizedBox(
                width: w,
                height: 52,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: JP.text,
                    side: BorderSide(color: JP.border),
                    backgroundColor: JP.card,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg)),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: a.$3,
                  icon: Icon(a.$1, size: 20, color: JP.action),
                  label: Text(a.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: JP.bodyStrong.copyWith(fontSize: 14)),
                ),
              ),
          ]);
        }),
      ],
    ]);
  }

  Widget _link(String text, VoidCallback onTap) => Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: JP.tap, minWidth: JP.tap),
            child: Center(child: Text(text, style: JP.bodyStrong.copyWith(color: JP.link, fontSize: 14))),
          ),
        ),
      );

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: JP.goldSoft, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: JP.bodyStrong.copyWith(fontSize: 12, color: JP.goldText)),
      );
}
