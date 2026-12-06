import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import 'feed_widgets.dart';

// v3.62 rider feed comments and route answers (canvas RiderFeed_* boards 4 and 5). Report any comment; the writer and
// the post's rider can delete it. Phone numbers, links, handles and asks for money are refused on the phone first.

class FeedCommentsSheet extends StatefulWidget {
  const FeedCommentsSheet({super.key, required this.post, this.onCount});
  final FeedPost post;
  final ValueChanged<int>? onCount;

  static Future<void> show(BuildContext context, FeedPost post, {ValueChanged<int>? onCount}) => showAppSheet<void>(
        context,
        isScrollControlled: true,
        builder: (_) => FeedCommentsSheet(post: post, onCount: onCount),
      );

  @override
  State<FeedCommentsSheet> createState() => _FeedCommentsSheetState();
}

class _FeedCommentsSheetState extends State<FeedCommentsSheet> {
  List<FeedComment>? _list;
  bool _failed = false;
  bool _busy = false;
  String? _problem;
  final _text = TextEditingController();

  bool get _question => widget.post.isQuestion;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final svc = feedServiceOf(context);
    if (svc == null) return setState(() => _list = const []);
    final l = await svc.comments(widget.post.postId);
    if (!mounted) return;
    setState(() {
      _list = l ?? _list;
      _failed = l == null;
    });
    if (l != null) widget.onCount?.call(l.where((c) => !c.hidden).length);
  }

  Future<void> _send() async {
    final svc = feedServiceOf(context);
    final t = _text.text;
    final p = FeedText.problem(t, max: FeedLimits.commentMax, required: true);
    setState(() => _problem = p);
    if (p != null || svc == null || _busy) return;
    setState(() => _busy = true);
    final r = await svc.addComment(widget.post.postId, t);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return setState(() => _problem = r.error);
    _text.clear();
    await _load();
  }

  Future<void> _more(FeedComment c) async {
    final svc = feedServiceOf(context);
    final pick = await showAppSheet<String>(
      context,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        if (!c.mine) ListTile(key: const Key('comment_report'), minTileHeight: 56, leading: const Icon(Icons.flag_outlined), title: const Text('Report this comment'), onTap: () => Navigator.pop(ctx, 'report')),
        if (c.canDelete)
          ListTile(
            key: const Key('comment_delete'),
            minTileHeight: 56,
            leading: Icon(Icons.delete_outline, color: AppTheme.danger),
            title: Text(c.mine ? 'Delete my comment' : 'Delete from my post'),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
      ]),
    );
    if (!mounted || pick == null) return;
    if (pick == 'report') return FeedReportSheet.showComment(context, widget.post.postId, c.commentId);
    if (svc == null) return;
    final r = await svc.deleteComment(widget.post.postId, c.commentId);
    if (!mounted) return;
    if (!r.ok) return feedSay(context, r.error!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppSheetHeader(title: _question ? 'Answers' : 'Comments', subtitle: widget.post.who),
      Flexible(
        child: list == null
            ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            : list.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(_failed ? 'Could not load. Check your internet.' : (_question ? 'No answers yet. Know this road? Help them out.' : 'No comments yet.'), style: AppText.body.copyWith(color: AppTheme.text2)),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = list[i];
                      final who = c.mine ? 'You' : (c.author?.name ?? 'Rider');
                      return Row(key: Key('comment_${c.commentId}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Padding(padding: const EdgeInsets.only(top: 10), child: FeedInitials(who, size: 34)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('$who · ${FeedWords.ago(c.at)}', style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text2)),
                              Text(c.hidden ? 'Hidden after reports. Only you see it.' : c.text, style: AppText.body.copyWith(color: c.hidden ? AppTheme.text2 : AppTheme.text)),
                            ]),
                          ),
                        ),
                        IconButton(tooltip: 'More for this comment', onPressed: () => _more(c), icon: const Icon(Icons.more_vert_rounded)),
                      ]);
                    },
                  ),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const Key('comment_text'),
        controller: _text,
        maxLength: FeedLimits.commentMax,
        minLines: 1,
        maxLines: 4,
        textInputAction: TextInputAction.newline,
        decoration: InputDecoration(labelText: _question ? 'Write an answer' : 'Write a comment', errorText: _problem, errorMaxLines: 3),
      ),
      Text('No phone numbers, links or asks for money.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      DsButton(key: const Key('comment_send'), label: 'Send', icon: Icons.send_rounded, onPressed: _send, loading: _busy, height: 52),
    ]);
  }
}
