import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/group_message_model.dart';
import '../../data/models/trip_history_model.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/chat_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/friends_service.dart';
import '../../data/services/ride_chat_store.dart';
import '../../data/services/trip_storage_service.dart';
import '../../domain/chat/chat_names.dart';
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../clubs_v362/club_widgets_v362.dart' show ClubStamp;
import '../home/ride_start_view.dart';
import '../layouts_v3/community_chat/cc_layout.dart';
import '../ride/messages_sheet.dart' show RideChatHistory;
import '../rider/rider_home_screen.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';
import 'chat_thread_screen.dart';

/// Chat tab.
///  * v3.60 Messages: chats with friends and communities (text only, kept 90 days; gateway/src/chat.js),
///  * the live ride's chat (opens on the ride screen, where quick replies are safe while moving),
///  * the chats kept on this phone from the last rides (read only).
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  static const String title = 'Chat';
  static const String emptyTitle = 'No chats yet';
  static const String emptyLine = 'Message your friends and communities, or chat with your group during a ride.';

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  List<({String groupId, int count, GroupMessageModel? last})>? _archive;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    context.read<ChatService?>()?.refresh();
    final a = await RideChatStore.archivedRides();
    if (mounted) setState(() => _archive = a);
  }

  /// v3.60: pick a friend to message.
  Future<void> _newChat() async {
    final friends = context.read<FriendsService?>()?.friends ?? const <FriendEntry>[];
    if (friends.isEmpty) {
      showAppToast(context, 'Add friends in Community to message them.');
      return;
    }
    final picked = await showAppSheet<FriendEntry>(
      context,
      title: 'New message',
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
        child: ListView(shrinkWrap: true, children: [
          // v3.62 privacy fix (owner, 5 Dec 2026): the short display name, never the username.
          for (final f in friends)
            ListTile(
              key: Key('chat_pick_${f.username}'),
              minTileHeight: 56,
              leading: UserAvatar(label: ChatNames.person(f.displayName, fallback: 'Rider'), avatarUrl: f.avatarUrl, size: 40),
              title: Text(ChatNames.person(f.displayName, fallback: 'Rider'), maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, f),
            ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    await ChatThreadScreen.openWithFriend(context, username: picked.username, displayName: picked.displayName, avatarUrl: picked.avatarUrl);
    if (mounted) context.read<ChatService?>()?.refresh();
  }

  void _openHistory(String groupId, String title) {
    final me = context.read<AuthService?>()?.currentUserId ?? '';
    showAppSheet<void>(
      context,
      title: title,
      isScrollControlled: true,
      builder: (_) => SingleChildScrollView(child: RideChatHistory(groupId: groupId, myUserId: me)),
    );
  }

  @override
  Widget build(BuildContext context) => CcLayoutScope(builder: (context, layout) => layout == null ? _legacy(context) : _v3(context, layout));

  /// Today's Chat tab (switches off), unchanged apart from the v3.62 short-name fix.
  Widget _legacy(BuildContext context) {
    final convoys = context.watch<ConvoyService?>();
    final gid = convoys?.activeGroupId;
    final live = gid == null ? const <GroupMessageModel>[] : convoys!.visibleMessages(gid);
    final unread = gid == null ? 0 : convoys!.unreadChat(gid);
    final trips = context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[];
    final archive = (_archive ?? const []).where((a) => a.groupId != gid).toList();
    final chatSvc = context.watch<ChatService?>();
    final chats = chatSvc?.chats ?? const <ChatSummary>[];
    final chatOn = context.featureOn(ChatService.friendFlag) || context.featureOn(ChatService.communityFlag);
    final loading = _archive == null;
    final empty = !loading && gid == null && archive.isEmpty && chats.isEmpty;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 680,
          child: AppRefresh(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
              physics: AppScrollBehavior.physics,
              children: [
                Row(children: [
                  Expanded(child: Semantics(header: true, child: Text(ChatListScreen.title, style: AppText.headline.copyWith(fontSize: 28)))),
                  if (chatOn && context.featureOn(ChatService.friendFlag))
                    IconButton.filledTonal(
                      key: const Key('chat_new'),
                      tooltip: 'New message',
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: _newChat,
                      icon: const Icon(Icons.edit_square),
                    ),
                ]),
                const SizedBox(height: Space.s16),
                if (gid != null) ...[
                  const SectionTitle('Live ride'),
                  const SizedBox(height: Space.s8),
                  DsCard(
                    key: const Key('chat_live'),
                    accent: true,
                    onTap: () {
                      RiderHomeScreen.selectTab(context, HomeTab.ride);
                      showAppToast(context, 'Tap Chat on the ride screen.');
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.forum_outlined, color: AppTheme.accentText),
                            const SizedBox(width: 10),
                            Expanded(child: Text(convoys!.activeConvoy?.name.isNotEmpty == true ? convoys.activeConvoy!.name : 'Ride chat', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title)),
                            if (unread > 0) Badge(label: Text(unread > 9 ? '9+' : '$unread')),
                          ],
                        ),
                        const SizedBox(height: Space.s8),
                        if (live.isEmpty)
                          Text('No messages yet. Quick replies: fuel, break, wait for me, I\'m OK.', style: AppText.label)
                        else
                          for (final m in live.reversed.take(2).toList().reversed)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text('${m.senderName}: ${m.text}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: AppTheme.text)),
                            ),
                        const SizedBox(height: Space.s8),
                        Text('Open on the ride screen', style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.s24),
                ],
                // v3.60 Messages: friends and communities.
                if (chatOn && chats.isNotEmpty) ...[
                  const SectionTitle('Messages'),
                  const SizedBox(height: Space.s8),
                  DsCard(
                    key: const Key('chat_messages_list'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(children: [
                      for (var i = 0; i < chats.length; i++)
                        _ChatRow(
                          chat: chats[i],
                          divider: i < chats.length - 1,
                          onTap: () async {
                            await ChatThreadScreen.open(context, chatId: chats[i].chatId, title: chats[i].label, avatarUrl: chats[i].avatarUrl);
                            if (context.mounted) context.read<ChatService?>()?.refresh();
                          },
                        ),
                    ]),
                  ),
                  const SizedBox(height: 4),
                  Text('Text only. Messages are deleted after ${ChatService.keepDays} days.', style: AppText.caption),
                  const SizedBox(height: Space.s24),
                ],
                if (loading)
                  const SkeletonRows(count: 3)
                else if (empty)
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: 280, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                    child: EmptyState(
                      key: const Key('chat_empty'),
                      icon: Icons.forum_outlined,
                      title: ChatListScreen.emptyTitle,
                      message: ChatListScreen.emptyLine,
                      primaryLabel: 'Start a ride',
                      onPrimary: () => RideStartView.startRide(context),
                      secondaryLabel: 'Join with a code',
                      onSecondary: () => showJoinRideSheet(context),
                    ),
                  )
                else if (archive.isNotEmpty) ...[
                  const SectionTitle('Recent rides'),
                  const SizedBox(height: 2),
                  Text('Kept on this phone for your last 10 rides. Read only.', style: AppText.caption),
                  const SizedBox(height: Space.s8),
                  DsCard(
                    key: const Key('chat_archive'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        for (var i = 0; i < archive.length; i++)
                          _ArchiveRow(
                            title: _titleOf(archive[i].groupId, trips),
                            last: archive[i].last,
                            count: archive[i].count,
                            divider: i < archive.length - 1,
                            onTap: () => _openHistory(archive[i].groupId, _titleOf(archive[i].groupId, trips)),
                          ),
                      ],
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

  // ------------------------------------------------------------------ v3.62 Bold / Calm (Chat_Bold / Chat_Calm)

  /// v3.62 Chat layouts (owner-approved 5 Dec 2026). Bold: a gradient hero ("Radio check", Chat, the unread total, a
  /// big New message key) with the live ride as a dark road card on its edge, chat rows with club stamps, recent
  /// rides as picture cards. Calm: today's list with band labels. Same data, actions and keys as today.
  Widget _v3(BuildContext context, AppLayout layout) {
    final convoys = context.watch<ConvoyService?>();
    final gid = convoys?.activeGroupId;
    final live = gid == null ? const <GroupMessageModel>[] : convoys!.visibleMessages(gid);
    final unread = gid == null ? 0 : convoys!.unreadChat(gid);
    final trips = context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[];
    final archive = (_archive ?? const []).where((a) => a.groupId != gid).toList();
    final chatSvc = context.watch<ChatService?>();
    final chats = chatSvc?.chats ?? const <ChatSummary>[];
    final chatOn = context.featureOn(ChatService.friendFlag) || context.featureOn(ChatService.communityFlag);
    final canNew = chatOn && context.featureOn(ChatService.friendFlag);
    final loading = _archive == null;
    final empty = !loading && gid == null && archive.isEmpty && chats.isEmpty;
    final bold = layout == AppLayout.bold;
    final totalUnread = chats.fold<int>(0, (n, c) => n + c.unread);

    final liveCard = gid == null ? null : _liveCard(convoys!, live, unread, dark: bold);
    final chatsCard = chatOn && chats.isNotEmpty ? _chatsCard(chats) : null;
    final keepNote = Text('Text only. Messages are deleted after ${ChatService.keepDays} days.', style: AppText.caption);
    final emptyState = ConstrainedBox(
      constraints: BoxConstraints(minHeight: 280, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: EmptyState(
        key: const Key('chat_empty'),
        icon: Icons.forum_outlined,
        title: ChatListScreen.emptyTitle,
        message: ChatListScreen.emptyLine,
        primaryLabel: 'Start a ride',
        onPrimary: () => RideStartView.startRide(context),
        secondaryLabel: 'Join with a code',
        onSecondary: () => showJoinRideSheet(context),
      ),
    );
    final newButton = canNew ? CcBigAddButton(key: const Key('chat_new'), label: 'New message', onHero: bold, onTap: _newChat) : null;

    final List<Widget> children;
    if (bold) {
      final overlap = liveCard ?? chatsCard;
      children = [
        CcHero(
          key: const Key('chat_hero'),
          kicker: 'Radio check',
          title: ChatListScreen.title,
          sub: ['Friends, crews and trip chats', if (totalUnread > 0) '$totalUnread unread'].join(' · '),
          trailing: newButton,
          overlap: overlap,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (liveCard != null && chatsCard != null) ...[
              const SizedBox(height: Space.s24),
              const SectionTitle('Your chats'),
              const SizedBox(height: Space.s8),
              chatsCard,
            ],
            if (chatsCard != null) ...[const SizedBox(height: 6), keepNote],
            const SizedBox(height: Space.s24),
            if (loading)
              const SkeletonRows(count: 3)
            else if (empty)
              emptyState
            else if (archive.isNotEmpty) ...[
              const SectionTitle('Recent rides'),
              const SizedBox(height: 2),
              Text('Kept on this phone for your last 10 rides. Read only.', style: AppText.caption),
              const SizedBox(height: Space.s8),
              _archivePictures(archive, trips),
            ],
          ]),
        ),
      ];
    } else {
      children = [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Semantics(header: true, child: Text(ChatListScreen.title, style: AppText.headline.copyWith(fontSize: 28, fontWeight: FontWeight.w800)))),
              ?newButton,
            ]),
            if (liveCard != null) ...[const SizedBox(height: Space.s8), const CcBand('Live ride'), liveCard],
            if (chatsCard != null) ...[const SizedBox(height: Space.s8), const CcBand('Chats'), chatsCard, const SizedBox(height: 6), keepNote],
            const SizedBox(height: Space.s16),
            if (loading)
              const SkeletonRows(count: 3)
            else if (empty)
              emptyState
            else if (archive.isNotEmpty) ...[
              const CcBand('Recent rides'),
              Text('Kept on this phone for your last 10 rides. Read only.', style: AppText.caption),
              const SizedBox(height: Space.s8),
              _archiveList(archive, trips),
            ],
          ]),
        ),
      ];
    }
    final list = ListView(key: Key('chat_list_${layout.name}'), padding: const EdgeInsets.only(bottom: 96), physics: AppScrollBehavior.physics, children: children);
    final body = ContentWidth(maxWidth: 680, child: AppRefresh(onRefresh: _load, child: list));
    final page = Scaffold(backgroundColor: AppTheme.bg, body: bold ? body : SafeArea(bottom: false, child: body));
    // Bold: light status-bar icons on the dark gradient.
    return bold ? AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: page) : page;
  }

  void _openLive() {
    RiderHomeScreen.selectTab(context, HomeTab.ride);
    showAppToast(context, 'Tap Chat on the ride screen.');
  }

  /// The live ride's chat: a dark road card on the Bold hero edge, a plain card in Calm. Opens on the ride screen
  /// (quick replies there are safe while moving), as today.
  Widget _liveCard(ConvoyService convoys, List<GroupMessageModel> live, int unread, {required bool dark}) {
    final name = convoys.activeConvoy?.name.isNotEmpty == true ? convoys.activeConvoy!.name : 'Ride chat';
    final fg = dark ? CcHeroColors.on : AppTheme.text;
    final soft = dark ? CcHeroColors.soft() : AppTheme.text2;
    final link = dark ? CcHeroColors.amber : AppTheme.accentText;
    final lines = [for (final m in live.reversed.take(2).toList().reversed) '${ChatNames.person(m.senderName)}: ${m.text}'];
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: AppTheme.success, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text('LIVE RIDE', style: AppText.caption.copyWith(color: dark ? AppTheme.success : AppTheme.success, fontWeight: FontWeight.w800, letterSpacing: 1)),
      ]),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(color: fg, fontWeight: FontWeight.w800))),
        if (unread > 0) Badge(backgroundColor: CcHeroColors.amber, label: Text(unread > 9 ? '9+' : '$unread')),
      ]),
      const SizedBox(height: 4),
      if (lines.isEmpty)
        Text("No messages yet. Quick replies: fuel, break, wait for me, I'm OK.", style: AppText.label.copyWith(color: soft))
      else
        for (final l in lines) Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: soft)),
      const SizedBox(height: Space.s8),
      Text('Open on the ride screen', style: AppText.label.copyWith(color: link, fontWeight: FontWeight.w700)),
    ]);
    final label = '$name, live ride chat. ${unread > 0 ? '$unread unread. ' : ''}Open on the ride screen';
    if (!dark) {
      return DsCard(key: const Key('chat_live'), onTap: _openLive, semanticsLabel: label, child: ExcludeSemantics(child: content));
    }
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: _openLive,
      child: Material(
        key: const Key('chat_live'),
        color: CcHeroColors.road(),
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openLive,
          child: Stack(children: [
            const Positioned.fill(child: CcLaneMarks()),
            Padding(padding: const EdgeInsets.all(16), child: content),
          ]),
        ),
      ),
    );
  }

  Widget _chatsCard(List<ChatSummary> chats) => DsCard(
        key: const Key('chat_messages_list'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (var i = 0; i < chats.length; i++)
            _ChatRow(
              chat: chats[i],
              divider: i < chats.length - 1,
              v3: true,
              onTap: () async {
                await ChatThreadScreen.open(context, chatId: chats[i].chatId, title: chats[i].label, avatarUrl: chats[i].avatarUrl);
                if (mounted) context.read<ChatService?>()?.refresh();
              },
            ),
        ]),
      );

  Widget _archiveList(List<({String groupId, int count, GroupMessageModel? last})> archive, List<TripHistoryModel> trips) => DsCard(
        key: const Key('chat_archive'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (var i = 0; i < archive.length; i++)
            _ArchiveRow(
              title: _titleOf(archive[i].groupId, trips),
              last: archive[i].last,
              count: archive[i].count,
              divider: i < archive.length - 1,
              onTap: () => _openHistory(archive[i].groupId, _titleOf(archive[i].groupId, trips)),
            ),
        ]),
      );

  /// Bold: the last rides' chats as picture cards. The picture is decoration only, never the ride's track.
  Widget _archivePictures(List<({String groupId, int count, GroupMessageModel? last})> archive, List<TripHistoryModel> trips) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      height: 64 + 20 + 62 * scale,
      child: ListView.separated(
        key: const Key('chat_archive'),
        scrollDirection: Axis.horizontal,
        itemCount: archive.length,
        separatorBuilder: (_, _) => const SizedBox(width: Space.s12),
        itemBuilder: (_, i) {
          final a = archive[i];
          final title = _titleOf(a.groupId, trips);
          final l = a.last;
          final preview = l == null ? '' : '${ChatNames.person(l.senderName)}: ${l.text}';
          return Semantics(
            button: true,
            label: '$title. ${a.count} messages.${preview.isEmpty ? '' : ' Last: $preview'}',
            excludeSemantics: true,
            onTap: () => _openHistory(a.groupId, title),
            child: SizedBox(
              width: 200,
              child: DsCard(
                key: Key('chat_archive_${a.groupId}'),
                padding: EdgeInsets.zero,
                onTap: () => _openHistory(a.groupId, title),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.lg)), child: const CcPicture(art: CcArt.road, height: 64)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                      Text('${a.count} messages', maxLines: 1, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  static String _titleOf(String groupId, List<TripHistoryModel> trips) {
    final t = trips.where((t) => t.groupId == groupId).firstOrNull;
    if (t == null) return 'Ride chat';
    final name = t.tripName.trim().isNotEmpty ? t.tripName.trim() : (t.destinationName.trim().isNotEmpty ? t.destinationName.trim() : 'Ride chat');
    final d = DateTime.fromMillisecondsSinceEpoch(t.startTimeEpochMs);
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return t.startTimeEpochMs > 0 ? '$name · ${d.day} ${mo[d.month - 1]}' : name;
  }
}

/// v3.60 a friend or community chat in the list.
class _ChatRow extends StatelessWidget {
  final ChatSummary chat;
  final bool divider;
  final VoidCallback onTap;

  /// v3.62 layouts: crew chats show the club stamp, trip chats a road tile.
  final bool v3;
  const _ChatRow({required this.chat, required this.divider, required this.onTap, this.v3 = false});

  static String _when(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
      return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'am' : 'pm'}';
    }
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${mo[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final c = chat;
    final preview = c.lastPreview.isEmpty ? (c.isCommunity ? 'Community chat' : 'Say hello') : (c.lastMine ? 'You: ${c.lastPreview}' : c.lastPreview);
    return Semantics(
      button: true,
      label: '${c.label}. ${c.unread > 0 ? '${c.unread} unread. ' : ''}$preview',
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: onTap,
      child: InkWell(
        key: Key('chat_row_${c.chatId}'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
          child: Row(
            children: [
              if (v3 && c.isCommunity)
                ClubStamp(name: c.title, photoUrl: c.avatarUrl, size: 44, tilt: 0)
              else if (v3 && c.isTrip)
                Container(width: 44, height: 44, decoration: BoxDecoration(color: CcHeroColors.road(), borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.route_rounded, color: CcHeroColors.amber))
              else
                c.isCommunity && c.avatarUrl == null
                    ? Container(width: 44, height: 44, decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(12)), child: Icon(Icons.groups_rounded, color: AppTheme.accentText))
                    : UserAvatar(label: c.label, avatarUrl: c.avatarUrl, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15, fontWeight: c.unread > 0 ? FontWeight.w800 : null)),
                    Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: c.unread > 0 ? AppTheme.text : null)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(_when(c.lastAt), style: AppText.caption),
                  if (c.unread > 0) Badge(label: Text(c.unread > 99 ? '99+' : '${c.unread}')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArchiveRow extends StatelessWidget {
  final String title;
  final GroupMessageModel? last;
  final int count;
  final bool divider;
  final VoidCallback onTap;
  const _ArchiveRow({required this.title, required this.last, required this.count, required this.divider, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = last;
    final preview = l == null ? '$count messages' : '${l.senderName}: ${l.text}';
    return Semantics(
      button: true,
      label: '$title. $count messages. Last: $preview',
      excludeSemantics: true,
      // v3.60.0 review (a11y): the tap action TalkBack uses (excludeSemantics hides the child's).
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: AppTheme.border)) : null),
          child: Row(
            children: [
              Container(width: 44, height: 44, decoration: BoxDecoration(color: AppTheme.tint, shape: BoxShape.circle), child: Icon(Icons.two_wheeler_rounded, color: AppTheme.accentText)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 15)),
                    Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
                  ],
                ),
              ),
              Text('$count', style: AppText.caption),
              Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}
