import 'package:flutter/material.dart';

import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../domain/home/home_v3_stories.dart';
import '../home_trips_v362/ht_widgets_v362.dart';
import 'home_v3_parts.dart';

/// v3.62 Home v3 story viewer (Home_v3_B notes "NEW TO BUILD"): full-screen cards of the "Pack stories" row. Swipe or
/// use Next / Previous to move; the main button opens the existing screen (ride invite, club, crew poll, patches,
/// Road cred, a friend's profile, the trip). Each card shown counts as opened (seen state on the phone). Emergency
/// stays in the top bar here too. No timer moves the cards on by itself: the rider reads at their own pace.
class HomeStoryViewer extends StatefulWidget {
  const HomeStoryViewer({super.key, required this.stories, this.initial = 0, required this.onOpen, required this.onSeen});
  final List<HomeStory> stories;
  final int initial;

  /// Opens the story's screen (called after the viewer closed).
  final void Function(HomeStory story) onOpen;
  final void Function(HomeStory story) onSeen;

  static Future<void> show(BuildContext context, {required List<HomeStory> stories, int initial = 0, required void Function(HomeStory) onOpen, required void Function(HomeStory) onSeen}) {
    if (stories.isEmpty) return Future.value();
    return Navigator.of(context).push(PageRouteBuilder<void>(
      settings: const RouteSettings(name: 'home/stories'),
      opaque: true,
      transitionDuration: v3NoMotion(context) ? Duration.zero : const Duration(milliseconds: 220),
      reverseTransitionDuration: v3NoMotion(context) ? Duration.zero : const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => HomeStoryViewer(stories: stories, initial: initial.clamp(0, stories.length - 1), onOpen: onOpen, onSeen: onSeen),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  /// The main button of a card.
  static String actionOf(HomeStory s) => switch (s.kind) {
        StoryKind.liveRide => 'Open the ride',
        StoryKind.tripInvite => 'See the invite',
        StoryKind.rideInvite => 'See the invite',
        StoryKind.clubRide => 'Open the club',
        StoryKind.crewPoll => 'Open the crew',
        StoryKind.award => 'Open Road cred',
        StoryKind.friendRide => 'See their profile',
        StoryKind.patch => 'See patches',
        StoryKind.starter => 'Open',
      };

  @override
  State<HomeStoryViewer> createState() => _HomeStoryViewerState();
}

class _HomeStoryViewerState extends State<HomeStoryViewer> {
  late final PageController _pc = PageController(initialPage: widget.initial);
  late int _i = widget.initial;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSeen(widget.stories[_i]);
    });
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final j = _i + delta;
    if (j < 0) return;
    if (j >= widget.stories.length) {
      Navigator.of(context).maybePop();
      return;
    }
    if (v3NoMotion(context)) {
      _pc.jumpToPage(j);
    } else {
      _pc.animateToPage(j, duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
    }
  }

  void _open(HomeStory s) {
    final nav = Navigator.of(context);
    nav.pop();
    widget.onOpen(s);
  }

  @override
  Widget build(BuildContext context) {
    final bg = Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.3)!;
    final n = widget.stories.length;
    return Scaffold(
      key: const Key('story_viewer'),
      backgroundColor: bg,
      body: Container(
        decoration: BoxDecoration(gradient: V3Hero.gradient()),
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ExcludeSemantics(
                child: Row(children: [
                  for (var k = 0; k < n; k++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(color: k <= _i ? Colors.white : Colors.white.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
              child: Row(children: [
                IconButton(
                  key: const Key('story_close'),
                  tooltip: 'Close stories',
                  onPressed: () => Navigator.of(context).maybePop(),
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                ),
                Expanded(child: Text('Story ${_i + 1} of $n', style: AppText.label.copyWith(color: V3Hero.onHeroSoft()))),
                const HtEmergencyButton(),
              ]),
            ),
            Expanded(
              child: PageView.builder(
                key: const Key('story_pages'),
                controller: _pc,
                itemCount: n,
                onPageChanged: (j) {
                  setState(() => _i = j);
                  widget.onSeen(widget.stories[j]);
                },
                itemBuilder: (context, j) => _card(context, widget.stories[j]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('story_prev'),
                    onPressed: _i == 0 ? null : () => _go(-1),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: Colors.white, side: BorderSide(color: V3Hero.glassBorder())),
                    icon: const Icon(Icons.chevron_left_rounded),
                    label: const Text('Previous', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('story_next'),
                    onPressed: () => _go(1),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: Colors.white, side: BorderSide(color: V3Hero.glassBorder())),
                    icon: const Icon(Icons.chevron_right_rounded),
                    label: Text(_i == n - 1 ? 'Done' : 'Next', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, HomeStory s) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
          const SizedBox(height: 12),
          V3StoryRing(story: s, seen: true, size: 120),
          const SizedBox(height: 20),
          Semantics(header: true, child: Text(s.title, textAlign: TextAlign.center, style: AppText.headline.copyWith(color: Colors.white, fontWeight: FontWeight.w800))),
          const SizedBox(height: 4),
          Text(s.caption, textAlign: TextAlign.center, style: AppText.title.copyWith(color: CoRouteBrand.amber, fontWeight: FontWeight.w700)),
          if (s.detail.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(s.detail, key: Key('story_detail_${s.id}'), textAlign: TextAlign.center, style: AppText.body.copyWith(color: V3Hero.onHeroSoft())),
          ],
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('story_open'),
            onPressed: () => _open(s),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Color.lerp(CoRouteBrand.ink, CoRouteBrand.teal, 0.7),
              minimumSize: const Size(200, 52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: Text(HomeStoryViewer.actionOf(s), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ]),
      );
}
