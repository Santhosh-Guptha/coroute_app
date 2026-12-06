import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/feed_service.dart';
import '../../data/services/share_kit_service.dart';
import '../../domain/events/event_card.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import '../../domain/share/share_kit_models.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show HtEmergencyButton;
import 'events_open.dart';

// v3.62 community feed + rider feed (owner-approved 6 Dec 2026; canvases docs/design/v3.62_redesign/CommunityFeed_*
// and RiderFeed_*): the parts every feed screen uses. Theme tokens only (light and dark), 48 dp targets, TalkBack on
// every control. Riders are short names, never usernames; routes are drawn without a map and without their ends; no
// speed anywhere.

void feedSay(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)
  ?..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

/// The feed's ApiClient service, or null in a tree without one (tests, previews).
FeedService? feedServiceOf(BuildContext context) {
  final api = context.read<ApiClient?>();
  return api == null ? null : FeedService.of(api);
}

/// The Emergency pill every feed screen keeps in reach (same sheet as Home's Emergency button).
class FeedEmergencyPill extends StatelessWidget {
  const FeedEmergencyPill({super.key, this.onHero = false});
  final bool onHero;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Emergency: call your contact or 112, share your location',
    excludeSemantics: true,
    onTap: () => HtEmergencyButton.open(context),
    child: Material(
      color: AppTheme.sos,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        key: const Key('feed_emergency'),
        borderRadius: BorderRadius.circular(99),
        onTap: () => HtEmergencyButton.open(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.sos_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 6),
                Text(
                  'Emergency',
                  style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Initials in a circle (riders and communities; pictures stay off feed cards).
class FeedInitials extends StatelessWidget {
  const FeedInitials(this.name, {super.key, this.size = 40, this.square = false});
  final String name;
  final double size;
  final bool square;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppTheme.tint,
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square ? BorderRadius.circular(12) : null,
        border: Border.all(color: AppTheme.primary, width: 1.5),
      ),
      child: Text(
        FeedWords.initials(name),
        style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText),
      ),
    ),
  );
}

/// A route drawn as a line (no map, the ends already cut). TalkBack reads [label].
class FeedRoutePreview extends StatelessWidget {
  const FeedRoutePreview({super.key, required this.points, this.height = 120, this.label = 'Route preview, start and end hidden'});
  final List<(double, double)> points;
  final double height;
  final String label;
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    image: true,
    child: Container(
      height: height,
      decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(Radii.md)),
      child: CustomPaint(painter: _RoutePainter(points, AppTheme.primary, AppTheme.accentText), size: Size.infinite),
    ),
  );
}

class _RoutePainter extends CustomPainter {
  _RoutePainter(this.pts, this.line, this.dot);
  final List<(double, double)> pts;
  final Color line;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2 || size.isEmpty) return;
    var minLat = pts.first.$1, maxLat = minLat, minLng = pts.first.$2, maxLng = minLng;
    for (final p in pts) {
      minLat = math.min(minLat, p.$1);
      maxLat = math.max(maxLat, p.$1);
      minLng = math.min(minLng, p.$2);
      maxLng = math.max(maxLng, p.$2);
    }
    final k = math.cos((minLat + maxLat) / 2 * math.pi / 180);
    final w = math.max((maxLng - minLng) * k, 1e-6), h = math.max(maxLat - minLat, 1e-6);
    const pad = 14.0;
    final s = math.min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h);
    final ox = (size.width - w * s) / 2, oy = (size.height - h * s) / 2;
    Offset at((double, double) p) => Offset(ox + (p.$2 - minLng) * k * s, oy + (maxLat - p.$1) * s);
    final path = Path()..moveTo(at(pts.first).dx, at(pts.first).dy);
    for (final p in pts.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final d = Paint()..color = dot;
    canvas.drawCircle(at(pts.first), 5, d);
    canvas.drawCircle(at(pts.last), 5, d);
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.pts != pts || old.line != line;
}

/// A text-and-icon action of 48 dp ("Like 24", "Save").
class FeedAction extends StatelessWidget {
  const FeedAction({super.key, required this.icon, required this.label, required this.semantics, required this.onTap, this.active = false});
  final IconData icon;
  final String label;
  final String semantics;
  final VoidCallback? onTap;
  final bool active;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    label: semantics,
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: active ? AppTheme.primary : AppTheme.text2),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(color: active ? AppTheme.primary : AppTheme.text2, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// A photo of a post (the gateway sends `/api/feed/photos/:id`; shown with the rider's token).
class FeedPhoto extends StatelessWidget {
  const FeedPhoto({super.key, required this.url, this.height = 200});
  final String url;
  final double height;
  @override
  Widget build(BuildContext context) {
    final api = context.read<ApiClient?>();
    final ph = Container(
      height: height,
      color: AppTheme.tint,
      alignment: Alignment.center,
      child: Icon(Icons.photo_outlined, color: AppTheme.text2),
    );
    if (api == null || !url.startsWith('/api/')) return ph;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.md),
      child: LayoutBuilder(
        builder: (_, c) => AppNetworkImage(api.apiUrlOf(url.substring(4)), headers: api.authHeaders, width: c.maxWidth, height: height, fallback: ph, semanticLabel: 'Photo'),
      ),
    );
  }
}

/// One post of a feed (community or rider). Keeps its own like / save state so a tap answers at once.
class FeedPostCard extends StatefulWidget {
  const FeedPostCard({super.key, required this.post, this.bold = true, this.onDeleted, this.onOpenAuthor, this.onOpenCrew, this.onComments, this.onRideRoute});
  final FeedPost post;
  final bool bold;
  final VoidCallback? onDeleted;
  final VoidCallback? onOpenAuthor;
  final VoidCallback? onOpenCrew;
  final VoidCallback? onComments;

  /// "Ride this route" (plan a trip from it).
  final VoidCallback? onRideRoute;

  @override
  State<FeedPostCard> createState() => _FeedPostCardState();
}

class _FeedPostCardState extends State<FeedPostCard> {
  late FeedPost _p = widget.post;

  @override
  void didUpdateWidget(FeedPostCard old) {
    super.didUpdateWidget(old);
    if (old.post != widget.post) _p = widget.post;
  }

  Future<void> _like() async {
    final svc = feedServiceOf(context);
    if (svc == null) return;
    final on = !_p.liked;
    setState(() => _p = _p.copyWith(liked: on, likeCount: math.max(0, _p.likeCount + (on ? 1 : -1))));
    final r = await svc.like(_p.postId, on);
    if (!mounted) return;
    if (r.ok) {
      setState(() => _p = _p.copyWith(liked: r.value!.$1, likeCount: r.value!.$2));
    } else {
      setState(() => _p = _p.copyWith(liked: !on, likeCount: math.max(0, _p.likeCount + (on ? -1 : 1))));
      feedSay(context, r.error!);
    }
  }

  Future<void> _save() async {
    final svc = feedServiceOf(context);
    if (svc == null) return;
    final on = !_p.saved;
    final r = await svc.saveRoute(_p.postId, on);
    if (!mounted) return;
    if (r.ok) {
      setState(() => _p = _p.copyWith(saved: on));
      feedSay(context, on ? 'Route saved. Find it on your rider page.' : 'Route removed from saved.');
    } else {
      feedSay(context, r.error!);
    }
  }

  Future<void> _share() async {
    final kit = context.read<ShareKitService?>();
    final words = [
      if (_p.hasRoute && (_p.route!.title.isNotEmpty || _p.route!.km != null))
        '${_p.route!.title.isEmpty ? 'A ride' : _p.route!.title}${_p.route!.km != null ? ', ${FeedWords.km(_p.route!.km)}' : ''}',
      if (_p.text.isNotEmpty) _p.text,
      'Shared from CoRoute, the group riding safety app.',
    ].join('\n');
    if (kit == null) return;
    await kit.share(
      ShareItemPayload(kind: ShareItemKind.rideReport, title: _p.who),
      customText: words,
    );
  }

  Future<void> _more() async {
    final svc = feedServiceOf(context);
    final choice = await showAppSheet<String>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_p.canDelete)
            ListTile(
              key: const Key('feed_post_delete'),
              minTileHeight: 56,
              leading: Icon(Icons.delete_outline, color: AppTheme.danger),
              title: const Text('Delete this post'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          if (!_p.mine)
            ListTile(key: const Key('feed_post_report'), minTileHeight: 56, leading: const Icon(Icons.flag_outlined), title: const Text('Report this post'), onTap: () => Navigator.pop(ctx, 'report')),
          if (_canShareOut)
            ListTile(
              key: const Key('feed_post_share'),
              minTileHeight: 56,
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Share outside CoRoute'),
              onTap: () => Navigator.pop(ctx, 'share'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'share' && _canShareOut) return _share();
    if (choice == 'report') {
      await FeedReportSheet.showPost(context, _p.postId);
      return;
    }
    if (choice == 'delete' && svc != null) {
      final ok = await confirmAction(context, title: 'Delete this post?', message: 'It goes from every feed, with its photos, likes and comments.', confirmLabel: 'Delete', destructive: true);
      if (!ok || !mounted) return;
      final r = _p.isCrew && _p.crew != null ? await svc.deleteCommunityPost(_p.crew!.crewId, _p.postId) : await svc.deleteRiderPost(_p.postId);
      if (!mounted) return;
      if (r.ok) {
        feedSay(context, 'Post deleted.');
        widget.onDeleted?.call();
      } else {
        feedSay(context, r.error!);
      }
    }
  }

  /// Outside CoRoute only what is already open to all: my own post, a Public post, or a public community's post.
  bool get _canShareOut => _p.mine || _p.audience == 'public' || (_p.isCrew && _p.crew?.visibility == 'public');

  String get _kindLine {
    final kind = _p.isCrew ? FeedWords.crewPostKind(_p.kind) : FeedWords.riderPostKind(_p.kind);
    final parts = [kind, FeedWords.ago(_p.at)];
    if (!_p.isCrew) parts.add(FeedWords.audience(_p.audience));
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p.folded) {
      return Padding(
        key: Key('feed_fold_${p.postId}'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          '${p.crew?.name ?? 'This community'} posted ${p.foldedCount} more ${p.foldedCount == 1 ? 'time' : 'times'} that day. They are folded to keep your feed calm.',
          style: AppText.caption.copyWith(color: AppTheme.text2),
        ),
      );
    }
    final openHead = p.isCrew ? widget.onOpenCrew : widget.onOpenAuthor;
    return DsCard(
      key: Key('feed_post_${p.postId}'),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
      radius: widget.bold ? Radii.xl : Radii.lg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: openHead != null,
                  label: '${p.who}. $_kindLine',
                  excludeSemantics: true,
                  onTap: openHead,
                  child: InkWell(
                    onTap: openHead,
                    borderRadius: BorderRadius.circular(12),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          FeedInitials(p.who, square: p.isCrew),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  p.who,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text),
                                ),
                                Text(
                                  _kindLine,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.caption.copyWith(color: AppTheme.text2),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(key: const Key('feed_post_more'), tooltip: 'More for this post', onPressed: _more, icon: const Icon(Icons.more_vert_rounded)),
            ],
          ),
          if (p.isQuestion)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('ROUTE QUESTION', style: AppText.overline.copyWith(color: AppTheme.accentText)),
            ),
          if (p.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 8, 0),
              child: Text(p.text, style: AppText.body.copyWith(color: AppTheme.text)),
            ),
          if (p.photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FeedPhoto(url: p.photos.first),
            ),
            if (p.photos.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Row(
                  children: [
                    for (final u in p.photos.skip(1).take(3)) ...[Expanded(child: FeedPhoto(url: u, height: 72)), const SizedBox(width: 6)],
                  ],
                ),
              ),
          ],
          if (p.hasRoute) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FeedRoutePreview(points: p.route!.points),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [if (p.route!.km != null) DsChip(FeedWords.km(p.route!.km)), if (FeedWords.duration(p.route!.durationMin).isNotEmpty) DsChip(FeedWords.duration(p.route!.durationMin))],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text('Start and end hidden (1 km and private places)', style: AppText.caption.copyWith(color: AppTheme.text2)),
            ),
          ],
          if (p.event != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: EventCardTile(card: p.event!, bold: widget.bold, compact: true),
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FeedAction(
                key: const Key('feed_post_like'),
                icon: p.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: '${p.likeCount}',
                semantics: '${p.liked ? 'Liked' : 'Like'}, ${p.likeCount} ${p.likeCount == 1 ? 'like' : 'likes'}',
                active: p.liked,
                onTap: _like,
              ),
              // v3.62 clean-up: comments on community posts too (same filters on the gateway).
              if (widget.onComments != null)
                FeedAction(
                  key: const Key('feed_post_comments'),
                  icon: p.isQuestion ? Icons.question_answer_outlined : Icons.mode_comment_outlined,
                  label: '${p.commentCount}',
                  semantics: p.isQuestion ? 'Answers, ${p.commentCount}' : 'Comments, ${p.commentCount}',
                  onTap: widget.onComments,
                ),
              if (p.hasRoute && !p.isCrew) ...[
                FeedAction(
                  key: const Key('feed_post_save'),
                  icon: p.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                  label: p.saved ? 'Saved' : 'Save',
                  semantics: p.saved ? 'Saved route. Tap to remove' : 'Save this route',
                  active: p.saved,
                  onTap: _save,
                ),
                if (widget.onRideRoute != null)
                  FeedAction(
                    key: const Key('feed_post_ride_route'),
                    icon: Icons.alt_route_rounded,
                    label: 'Ride this route',
                    semantics: 'Ride this route: plan a trip from it',
                    onTap: widget.onRideRoute,
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One trip of Upcoming trips (community ride or operator trip): date tile, title, community, area, seats, interest.
class EventCardTile extends StatelessWidget {
  const EventCardTile({super.key, required this.card, this.bold = true, this.compact = false, this.onInterest});
  final EventCard card;
  final bool bold;
  final bool compact;

  /// Interested on / off; null hides the button (compact cards inside posts).
  final ValueChanged<bool>? onInterest;

  String get _summary {
    final c = card;
    final parts = <String>[
      c.title,
      if (c.operator) 'Hosted by a riding business',
      FeedWords.when(c.startAt),
      FeedWords.kindLabel(c.kind, c.days),
      if (c.orgName.isNotEmpty) c.orgName,
      if (c.meetArea.isNotEmpty) 'from ${c.meetArea} area',
      if (c.destName.isNotEmpty) 'to ${c.destName}',
      if (c.aboutKm != null) 'about ${c.aboutKm} km away',
      if (c.state == 'cancelled') 'Cancelled' else if (FeedWords.seatsLeft(c.left).isNotEmpty) FeedWords.seatsLeft(c.left),
      if (FeedWords.pillionFree(c.pillionSeatsFree).isNotEmpty) FeedWords.pillionFree(c.pillionSeatsFree),
      FeedWords.interested(c.interestedCount),
      if (c.earlyJoin?.open == true && c.earlyJoin!.eligible) 'Early join is open for you',
    ];
    return parts.join('. ');
  }

  @override
  Widget build(BuildContext context) {
    final c = card;
    final (wd, d, mon) = FeedWords.tile(c.startAt);
    final cancelled = c.state == 'cancelled';
    final early = c.earlyJoin;
    Future<void> open() => EventOpeners.open(context, c);
    return DsCard(
      key: Key('event_${c.eventId}'),
      padding: const EdgeInsets.all(12),
      radius: bold ? Radii.xl : Radii.lg,
      tinted: compact,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: '$_summary. Open the trip',
            excludeSemantics: true,
            onTap: open,
            child: InkWell(
              onTap: open,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 54,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(color: bold ? AppTheme.primary : AppTheme.tint, borderRadius: BorderRadius.circular(12)),
                      child: Column(
                        children: [
                          Text(
                            wd,
                            style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: bold ? AppTheme.onPrimary : AppTheme.accentText),
                          ),
                          Text(
                            d,
                            style: AppText.title.copyWith(fontWeight: FontWeight.w900, color: bold ? AppTheme.onPrimary : AppTheme.text),
                          ),
                          Text(
                            mon,
                            style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: bold ? AppTheme.onPrimary : AppTheme.text2),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              Text(FeedWords.kindLabel(c.kind, c.days).toUpperCase(), style: AppText.overline.copyWith(color: AppTheme.accentText)),
                              if (c.operator) DsChip('Operator', color: AppTheme.warnText),
                              if (cancelled) DsChip('Cancelled', warning: true),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text, decoration: cancelled ? TextDecoration.lineThrough : null),
                          ),
                          if (c.orgName.isNotEmpty)
                            Text(
                              c.orgName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.label.copyWith(color: AppTheme.text2),
                            ),
                          if (c.meetArea.isNotEmpty || c.destName.isNotEmpty)
                            Text(
                              [if (c.meetArea.isNotEmpty) '${c.meetArea} area', if (c.destName.isNotEmpty) c.destName].join(' → '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.caption.copyWith(color: AppTheme.text2),
                            ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (!cancelled && FeedWords.seatsLeft(c.left).isNotEmpty) DsChip(FeedWords.seatsLeft(c.left), warning: (c.left ?? 99) <= 2),
                              if (FeedWords.pillionFree(c.pillionSeatsFree).isNotEmpty) DsChip(FeedWords.pillionFree(c.pillionSeatsFree)),
                              if (c.aboutKm != null) DsChip('About ${c.aboutKm} km away'),
                              if (c.myStatus != null) DsChip(c.myStatus == 'IN' ? 'You are in' : 'You asked'),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (early != null && !cancelled && early.phase != 'everyone') ...[
            const SizedBox(height: 8),
            Text(
              early.open
                  ? (early.eligible
                        ? 'Early join is open for you until ${FeedWords.when(early.everyoneAt)}'
                        : 'Early join for ${EarlyJoinRules.groupWords(early.groups)}. Open to everyone ${FeedWords.when(early.everyoneAt)}')
                  : 'Early join from ${FeedWords.when(early.opensAt)} for ${EarlyJoinRules.groupWords(early.groups)}',
              key: const Key('event_early_line'),
              style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700),
            ),
          ],
          if (onInterest != null && !cancelled) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(FeedWords.interested(c.interestedCount), style: AppText.caption.copyWith(color: AppTheme.text2)),
                Semantics(
                  button: true,
                  toggled: c.myInterest,
                  label: c.myInterest
                      ? 'Interested, ${FeedWords.interested(c.interestedCount)}. Tap to remove'
                      : 'Interested? ${FeedWords.interested(c.interestedCount)}. You hear when joining opens or the date changes',
                  excludeSemantics: true,
                  onTap: () => onInterest!(!c.myInterest),
                  child: c.myInterest
                      ? FilledButton.icon(
                          key: const Key('event_interest'),
                          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: () => onInterest!(false),
                          icon: const Icon(Icons.star_rounded),
                          label: const Text('Interested'),
                        )
                      : OutlinedButton.icon(
                          key: const Key('event_interest'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: () => onInterest!(true),
                          icon: const Icon(Icons.star_border_rounded),
                          label: const Text('Interested'),
                        ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Follow a public community (Following, with a level sheet: trips and posts / trips only / mute 30 days / unfollow).
class CommunityFollowButton extends StatefulWidget {
  const CommunityFollowButton({super.key, required this.crewId, required this.crewName, this.onHero = false});
  final String crewId;
  final String crewName;
  final bool onHero;
  @override
  State<CommunityFollowButton> createState() => _CommunityFollowButtonState();
}

class _CommunityFollowButtonState extends State<CommunityFollowButton> {
  CommunityFollow? _f;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    if (svc == null || !FeedService.communityOn) return;
    final f = await svc.followOf(widget.crewId);
    if (mounted) setState(() => _f = f);
  }

  Future<void> _tap() async {
    final svc = feedServiceOf(context);
    final f = _f;
    if (svc == null || f == null || _busy) return;
    if (!f.following) {
      setState(() => _busy = true);
      final r = await svc.follow(widget.crewId);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.ok) return feedSay(context, r.error!);
      feedSay(context, 'You follow ${widget.crewName}. New trips show in your feed.');
      return _load();
    }
    final pick = await FollowLevelSheet.show(context, crewName: widget.crewName, level: f.level ?? 'TRIPS');
    if (pick == null || !mounted) return;
    setState(() => _busy = true);
    final r = pick == 'UNFOLLOW' ? await svc.unfollow(widget.crewId) : await svc.follow(widget.crewId, level: pick);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return feedSay(context, r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final f = _f;
    if (f == null || (!f.canFollow && !f.following)) return const SizedBox.shrink();
    final label = f.following ? (f.level == 'MUTED' ? 'Muted' : 'Following') : 'Follow';
    final sem = f.following ? '$label ${widget.crewName}, ${FeedWords.levelLabel(f.level)}. Change' : 'Follow ${widget.crewName}. New trips show in your feed';
    return Semantics(
      button: true,
      label: sem,
      excludeSemantics: true,
      onTap: _tap,
      child: f.following
          ? OutlinedButton.icon(
              key: const Key('community_follow'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _busy ? null : _tap,
              icon: const Icon(Icons.check_rounded),
              label: Text(label),
            )
          : FilledButton.icon(
              key: const Key('community_follow'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _busy ? null : _tap,
              icon: const Icon(Icons.add_rounded),
              label: Text(label),
            ),
    );
  }
}

/// The follow level sheet (canvas board 2). Returns ALL | TRIPS | MUTED | UNFOLLOW or null.
class FollowLevelSheet {
  FollowLevelSheet._();
  static Future<String?> show(BuildContext context, {required String crewName, required String level}) => showAppSheet<String>(
    context,
    title: 'You follow $crewName',
    builder: (ctx) => ListView(
      shrinkWrap: true,
      children: [
        for (final (id, title, sub) in const [
          ('ALL', 'Trips and posts', 'Everything the club posts'),
          ('TRIPS', 'Trips only', 'New trips and changes to trips you are interested in'),
          ('MUTED', 'Mute for 30 days', 'Posts wait quietly in your feed'),
        ])
          ListTile(
            key: Key('follow_level_$id'),
            minTileHeight: 64,
            leading: Icon(level == id ? Icons.radio_button_checked : Icons.radio_button_off, color: level == id ? AppTheme.primary : AppTheme.text2),
            title: Text(title),
            subtitle: Text(sub),
            selected: level == id,
            onTap: () => Navigator.pop(ctx, id),
          ),
        const Divider(),
        ListTile(
          key: const Key('follow_level_unfollow'),
          minTileHeight: 56,
          leading: Icon(Icons.person_remove_outlined, color: AppTheme.danger),
          title: const Text('Unfollow'),
          onTap: () => Navigator.pop(ctx, 'UNFOLLOW'),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Safety alerts are never muted.', style: AppText.caption.copyWith(color: AppTheme.text2)),
        ),
      ],
    ),
  );
}

/// Report sheets: a post or a comment (reasons incl. "Shows a child or minor") and a community (incl. paid tour).
class FeedReportSheet extends StatefulWidget {
  const FeedReportSheet._({required this.title, required this.reasons, required this.footnote, required this.send, this.offerUnfollow = false});
  final String title;
  final Map<String, String> reasons;
  final String footnote;
  final Future<FeedResult<void>> Function(String reason, String note, bool unfollow) send;
  final bool offerUnfollow;

  static Future<void> showPost(BuildContext context, String postId) {
    final svc = feedServiceOf(context);
    return _show(
      context,
      FeedReportSheet._(
        title: 'Report this post',
        reasons: FeedWords.postReportReasons,
        footnote: 'The CoRoute team reviews it. The rider never sees who reported. Posts showing a minor are hidden at once.',
        send: (r, n, _) async => svc == null ? const FeedResult(error: 'Not signed in.') : svc.reportPost(postId, r, note: n),
      ),
    );
  }

  static Future<void> showComment(BuildContext context, String postId, String commentId) {
    final svc = feedServiceOf(context);
    return _show(
      context,
      FeedReportSheet._(
        title: 'Report this comment',
        reasons: FeedWords.postReportReasons,
        footnote: 'Three reports hide a comment until the team looks.',
        send: (r, _, _) async => svc == null ? const FeedResult(error: 'Not signed in.') : svc.reportComment(postId, commentId, r),
      ),
    );
  }

  static Future<void> showCommunity(BuildContext context, String crewId, String crewName) {
    final svc = feedServiceOf(context);
    return _show(
      context,
      FeedReportSheet._(
        title: 'Report $crewName',
        reasons: FeedWords.crewReportReasons,
        footnote: 'The CoRoute team reviews it. The community never sees who reported.',
        offerUnfollow: true,
        send: (r, n, u) async => svc == null ? const FeedResult(error: 'Not signed in.') : svc.reportCommunity(crewId, r, note: n, unfollow: u),
      ),
    );
  }

  static Future<void> _show(BuildContext context, Widget sheet) => showAppSheet<void>(context, isScrollControlled: true, builder: (_) => sheet);

  @override
  State<FeedReportSheet> createState() => _FeedReportSheetState();
}

class _FeedReportSheetState extends State<FeedReportSheet> {
  String? _reason;
  bool _unfollow = true;
  bool _busy = false;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final r = _reason;
    if (r == null || _busy) return;
    setState(() => _busy = true);
    final res = await widget.send(r, _note.text, widget.offerUnfollow && _unfollow);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.ok) return feedSay(context, res.error!);
    Navigator.pop(context);
    feedSay(context, 'Thanks. The CoRoute team will look at it.');
  }

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    children: [
      AppSheetHeader(title: widget.title),
      RadioGroup<String>(
        groupValue: _reason,
        onChanged: (v) => setState(() => _reason = v),
        child: Column(
          children: [for (final e in widget.reasons.entries) RadioListTile<String>(key: Key('report_reason_${e.key}'), value: e.key, title: Text(e.value), contentPadding: EdgeInsets.zero)],
        ),
      ),
      if (_reason == 'OTHER')
        TextField(
          key: const Key('report_note'),
          controller: _note,
          maxLength: FeedLimits.reportNoteMax,
          decoration: const InputDecoration(labelText: 'What is wrong? (optional)'),
        ),
      if (widget.offerUnfollow)
        SwitchListTile(
          key: const Key('report_unfollow'),
          contentPadding: EdgeInsets.zero,
          value: _unfollow,
          onChanged: (v) => setState(() => _unfollow = v),
          title: const Text('Also unfollow and hide its posts'),
        ),
      const SizedBox(height: 6),
      Text(widget.footnote, style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 12),
      DsButton(key: const Key('report_send'), label: 'Send report', onPressed: _reason == null ? null : _send, loading: _busy),
    ],
  );
}
