import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import 'feed_widgets.dart';

// v3.62 Community notices (canvas CommunityFeed_* board 8, Settings · Notifications): how many community notices a
// day (at most 3, the rider can lower it), the level of each followed community, and the fixed lines: quiet hours
// apply, changes to trips you joined or are interested in always come, safety alerts are never muted.

class CommunityNoticesScreen extends StatefulWidget {
  const CommunityNoticesScreen({super.key});
  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CommunityNoticesScreen(), settings: const RouteSettings(name: '/settings/community-notices')));
  @override
  State<CommunityNoticesScreen> createState() => _CommunityNoticesScreenState();
}

class _CommunityNoticesScreenState extends State<CommunityNoticesScreen> {
  List<FollowedCommunity>? _list;
  int _cap = FeedLimits.noticeCapDefault;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    final r = svc == null ? null : await svc.followedCommunities();
    if (!mounted) return;
    setState(() {
      _list = r?.$1 ?? const [];
      _cap = r?.$2 ?? _cap;
      _failed = r == null && svc != null;
    });
  }

  Future<void> _setCap(int v) async {
    final svc = feedServiceOf(context);
    final old = _cap;
    setState(() => _cap = v);
    if (svc == null) return;
    final r = await svc.setDailyCap(v);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _cap = old);
      feedSay(context, r.error!);
    }
  }

  Future<void> _change(FollowedCommunity f) async {
    final svc = feedServiceOf(context);
    final pick = await FollowLevelSheet.show(context, crewName: f.crew.name, level: f.level);
    if (pick == null || svc == null || !mounted) return;
    final r = pick == 'UNFOLLOW' ? await svc.unfollow(f.crew.crewId) : await svc.follow(f.crew.crewId, level: pick);
    if (!mounted) return;
    if (!r.ok) return feedSay(context, r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      key: const Key('community_notices'),
      appBar: AppBar(title: const Text('Community notices'), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        DsCard(
          key: const Key('notices_safety'),
          tinted: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.health_and_safety_outlined, color: AppTheme.sos),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Safety alerts are never muted. SOS, crash checks and alerts from your ride always come, whatever you pick here.',
                  style: AppText.label.copyWith(color: AppTheme.text)),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Semantics(header: true, child: Text('Community notices a day', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        Text('Per community. Extra posts wait quietly in your feed.', style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        SegmentedButton<int>(
          key: const Key('notices_cap'),
          segments: [for (var i = 0; i <= FeedLimits.noticeCapMax; i++) ButtonSegment(value: i, label: Text(i == 0 ? 'None' : '$i'))],
          selected: {_cap},
          onSelectionChanged: (s) => _setCap(s.first),
        ),
        const SizedBox(height: 12),
        Text('During your quiet hours, community notices arrive silently. Changes to a trip you joined or are interested in (new date, new meet area, cancelled) always come.',
            style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 20),
        Semantics(header: true, child: Text('By community', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        const SizedBox(height: 8),
        if (list == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else if (list.isEmpty)
          Text(_failed ? 'Could not load. Check your internet.' : 'You do not follow any community yet.', style: AppText.body.copyWith(color: AppTheme.text2))
        else
          for (final f in list)
            ListTile(
              key: Key('notices_${f.crew.crewId}'),
              contentPadding: EdgeInsets.zero,
              minTileHeight: 56,
              leading: FeedInitials(f.crew.name, square: true),
              title: Text(f.crew.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(f.level == 'MUTED' && f.mutedUntil != null ? 'Muted until ${FeedWords.day(f.mutedUntil!)}' : FeedWords.levelLabel(f.level)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _change(f),
            ),
      ]),
    );
  }
}
