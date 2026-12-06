import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/chat_service.dart';
import '../../data/services/club_join_rules_service.dart';
import '../../data/services/communities_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../data/services/plan_features_service.dart';
import '../../data/services/ride_invites_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/club_eligibility.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/road_cred/road_cred_models.dart';
import '../../domain/chat/chat_names.dart';
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../../domain/social/club_fields.dart';
import '../../domain/social/ride_invite_rules.dart';
import '../chat/chat_thread_screen.dart';
import '../invite_share_v362/share_studio_screen.dart';
import '../layouts_v3/community_chat/cc_layout.dart';
import '../invite_share_v362/studio_sources_v362.dart';
import '../road_cred/rew_levels_screen.dart';
import '../road_cred/rew_social_screens.dart';
import '../club_rides/club_ride_sections.dart';
import '../pillion_seats/crew_ride_settings_screen.dart' show CrewRideSettingsScreen;
import '../road_cred/road_cred_widgets.dart';
import '../social/community_widgets.dart';
import '../social/crew_detail_screen.dart';
import '../social/ride_invite_screen.dart';
import '../social/user_avatar.dart';
import '../widgets/feature_switch.dart';
import '../widgets/offline_status.dart';
import 'club_actions.dart';
import 'club_admin_screens.dart';
import 'club_join_screens.dart';
import 'club_members_tab.dart';
import 'club_widgets_v362.dart';
import '../feed/feed_entry.dart' show CommunityPostsRow; // v3.62 community feed

/// The tabs of the club page (Club_Page, Club_RidesTab, Club_MembersTab, Club_ChatTab). Polls keep their own tab
/// (the boards have none; the v3.55 polls must stay reachable).
enum ClubTab { about, rides, members, chat, polls }

/// v3.62 wave 2 club page (boards Club_Page, Club_PageDark and the tabs), behind `redesignV362`. One page for
/// members (the v3.55 crew page's actions, all kept) and for riders who are not in yet (the v3.60 preview: join,
/// ask to join, cancel the request, with the join conditions when `clubJoinRules` is on). Club level, stats,
/// challenges and the Sweeper of the month only with `roadCred` on.
class ClubPageScreen extends StatefulWidget {
  const ClubPageScreen({super.key, required this.crewId, this.initialTab = ClubTab.about});
  final String crewId;
  final ClubTab initialTab;

  static Future<void> open(BuildContext context, String crewId, {ClubTab tab = ClubTab.about}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ClubPageScreen(crewId: crewId, initialTab: tab)));

  @override
  State<ClubPageScreen> createState() => _ClubPageScreenState();
}

class _ClubPageScreenState extends State<ClubPageScreen> {
  late ClubTab _tab = widget.initialTab;
  CrewDetail? _crew;
  CommunityView? _view;
  List<CrewPoll> _polls = const [];
  ClubRoadCred? _cred;
  EligibilityResult? _elig;
  bool _loading = true;
  String? _error;
  bool _busy = false;
  StreamSubscription<String>? _sub;
  Timer? _debounce;

  bool get _member => _crew != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sub = context.read<CrewsService?>()?.changes.where((id) => id == widget.crewId).listen((_) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 400), _load);
      });
      _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  bool _on(String id) => context.featureOnNow(id);

  Future<void> _load() async {
    if (!mounted) return;
    final svc = context.read<CrewsService?>();
    final api = context.read<ApiClient?>();
    final rc = _on(FeatureFlagsService.roadCredFlag) ? context.read<RoadCredService?>() : null;
    final jr = _on(FeatureFlagsService.clubJoinRulesFlag) ? context.read<ClubJoinRulesService?>() : null;
    final pollsOn = _on(CrewsService.pollsFlag);
    CrewDetail? crew;
    CommunityView? view;
    String? error;
    var polls = const <CrewPoll>[];
    try {
      if (svc != null) crew = await svc.detail(widget.crewId);
    } on ApiException catch (e) {
      if (e.statusCode != 403 && e.statusCode != 404) error = e.message;
    } catch (_) {
      error = 'Could not load the club. Pull down to try again.';
    }
    if (crew == null && error == null && api != null) {
      try {
        view = await CommunitiesService(api).view(widget.crewId);
      } on ApiException catch (e) {
        error = e.statusCode == 404 ? 'This club is not available.' : e.message;
      } catch (_) {
        error = 'Could not load the club. Pull down to try again.';
      }
    }
    if (crew != null && pollsOn && svc != null) {
      try {
        polls = await svc.polls(widget.crewId);
      } catch (_) {}
    }
    final results = await Future.wait<Object?>([
      if (rc != null && (crew != null || view != null)) rc.clubRoadCred(widget.crewId) else Future<Object?>.value(),
      if (jr != null && (crew != null || view != null)) jr.eligibility(widget.crewId) else Future<Object?>.value(),
    ]);
    if (!mounted) return;
    setState(() {
      _crew = crew;
      _view = view;
      _polls = polls;
      _cred = results[0] as ClubRoadCred?;
      _elig = results[1] as EligibilityResult?;
      _error = crew == null && view == null ? (error ?? 'This club is not available.') : null;
      _loading = false;
    });
  }

  ClubActions get _actions => ClubActions(context, context.read<CrewsService>(), reload: _load);

  String get _name => _crew?.name ?? _view?.summary.name ?? '';
  String? get _photo => _crew?.photoUrl ?? _view?.summary.photoUrl;
  String get _description => _crew?.description ?? _view?.summary.description ?? '';
  int get _riders => _crew != null ? (_crew!.members.isNotEmpty ? _crew!.members.length : _crew!.memberCount) : (_view?.summary.memberCount ?? 0);
  bool get _isPublic => _crew?.isPublic ?? _view?.summary.isPublic ?? false;
  bool get _operatorClub => _crew?.club ?? _view?.summary.club ?? false;

  // v3.62 round 2 club fields (absent, so defaults, while the gateway's `redesignV362` is off).
  ClubLook get _look => _crew?.look ?? _view?.summary.look ?? ClubLook.none;
  ClubHouseRules get _houseRules {
    final c = _crew?.houseRules;
    if (c != null && !c.isEmpty) return c;
    return _view?.summary.houseRules ?? ClubHouseRules.none;
  }
  String get _status => _member ? 'MEMBER' : (_view?.summary.status ?? 'NONE');

  bool _chatOn(BuildContext context) {
    final c = _crew;
    if (c == null) return false;
    final plans = context.watch<PlanFeaturesService?>();
    return context.featureOn(ChatService.communityFlag) && c.members.length <= (plans?.chatMembersMax ?? 50) && c.crewId.length > 3;
  }

  List<ClubTab> _tabs(BuildContext context) {
    final open = _member || (_view?.open ?? false);
    return [
      ClubTab.about,
      if (open && (context.featureOn('crewRides') || context.featureOn(CommunitiesService.ridesFlag))) ClubTab.rides,
      if (open) ClubTab.members,
      if (_chatOn(context)) ClubTab.chat,
      if (_member && context.featureOn(CrewsService.pollsFlag)) ClubTab.polls,
    ];
  }

  String _tabLabel(ClubTab t) => switch (t) {
        ClubTab.about => rcT('v362.club.tab.about'),
        ClubTab.rides => rcT('v362.club.tab.rides'),
        ClubTab.members => rcT('v362.club.tab.members'),
        ClubTab.chat => rcT('v362.club.tab.chat'),
        ClubTab.polls => _polls.where((p) => p.open && p.myVote.isEmpty).isEmpty
            ? rcT('v362.club.tab.polls')
            : '${rcT('v362.club.tab.polls')} (${_polls.where((p) => p.open && p.myVote.isEmpty).length})',
      };

  // ---- joining ----

  /// Join: with conditions (switch `clubJoinRules`) the checklist first (Club_JoinRules), or "Almost there"
  /// (Club_NotYet) when something is missing; else straight in (public) or a request (private).
  Future<void> _startJoin() async {
    if (_operatorClub) {
      showAppToast(context, rcT('v362.club.join.operator'));
      return;
    }
    final jr = _on(FeatureFlagsService.clubJoinRulesFlag) ? context.read<ClubJoinRulesService?>() : null;
    final e = _elig ?? (jr == null ? null : await jr.eligibility(widget.crewId));
    if (!mounted) return;
    if (jr != null && e != null && !e.rules.isEmpty) {
      final done = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => e.qualifies
            ? ClubJoinRulesScreen(crewId: widget.crewId, clubName: _name, photoUrl: _photo, riders: _riders, eligibility: e, isPublic: _isPublic, houseRules: _houseRules, look: _look)
            : ClubNotYetScreen(crewId: widget.crewId, clubName: _name, photoUrl: _photo, eligibility: e, houseRules: _houseRules),
      ));
      if (done != null && mounted) await _load();
      return;
    }
    await _join();
  }

  Future<void> _join() async {
    setState(() => _busy = true);
    final status = await joinClub(context, widget.crewId, houseRules: _houseRules, clubName: _name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (status != null) await _load();
  }

  Future<void> _cancelRequest() async {
    final api = context.read<ApiClient?>();
    if (api == null) return;
    final err = await CommunitiesService(api).cancelRequest(widget.crewId);
    if (!mounted) return;
    if (err != null) showAppToast(context, err, error: true);
    await _load();
  }

  // ---- build ----

  // v3.62 Community layouts (owner-approved 5 Dec 2026, Community_Bold / _Calm club page): Bold = a tall cover with
  // the 96 dp stamp across its edge and 2x2 big numbers; Calm = a short tinted cover, a 76 dp stamp and one stats
  // line. Both put "Open the club chat" in a wide button. Switches off (layout null): today's page.
  @override
  Widget build(BuildContext context) => CcLayoutScope(builder: (context, layout) => _page(context, layout));

  Widget _page(BuildContext context, AppLayout? layout) {
    final tabs = _tabs(context);
    final tab = tabs.contains(_tab) ? _tab : ClubTab.about;
    final credOn = clubCredOn(context);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              key: const Key('club_page_list'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                _hero(credOn, layout),
                if (_loading && _crew == null && _view == null)
                  const Padding(padding: EdgeInsets.all(20), child: SkeletonProfile(cards: 2))
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: KeyedSubtree(key: const Key('club_error'), child: ErrorState(title: _error!, onRetry: _load)),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_crew != null) PendingChangesNote(prefix: '/crews/${_crew!.crewId}'),
                        _stats(credOn, layout),
                        const SizedBox(height: Space.s12),
                        _actionsRow(context, layout),
                        const SizedBox(height: Space.s16),
                        if (tabs.length > 1) ...[
                          ClubTabs<ClubTab>(
                            key: const Key('club_tabs'),
                            values: tabs,
                            selected: tab,
                            label: _tabLabel,
                            keyOf: (t) => 'club_tab_${t.name}',
                            onChanged: (t) => setState(() => _tab = t),
                          ),
                          const SizedBox(height: Space.s16),
                        ],
                        ...switch (tab) {
                          ClubTab.about => _aboutTab(credOn),
                          ClubTab.rides => _ridesTab(),
                          ClubTab.members => [
                              ClubMembersTab(
                                key: const Key('club_members_tab'),
                                crewId: widget.crewId,
                                crewName: _name,
                                crew: _crew,
                                publicMembers: _view?.members ?? const [],
                                onChanged: _load,
                                onMember: _crew == null || !_crew!.isAdmin ? null : (m) => _actions.member(_crew!, m),
                              ),
                            ],
                          ClubTab.chat => _chatTab(),
                          ClubTab.polls => _pollsTab(),
                        },
                        if (_crew != null && tab == ClubTab.about) ..._memberFooter(_crew!),
                        if (credOn) const RcFairPlay(),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The cover band (v3.62 round 2: the club's cover photo with its framing, else the accent gradient from theme
  /// tokens), back, the club level pill, and the stamp in the club's look with the name beside it.
  Widget _hero(bool credOn, [AppLayout? layout]) {
    final level = _cred?.level;
    // v3.62 layouts: cover height and stamp size (today: 140 dp cover, 96 dp stamp).
    final coverH = switch (layout) { null => 140.0, AppLayout.bold => 196.0, AppLayout.calm => 112.0 };
    final stampSize = layout == AppLayout.calm ? 76.0 : 96.0;
    final stampTop = layout == null ? 96.0 : coverH - stampSize / 2;
    // v3.62 QA fix: the line above the name is the club's city. It showed the first join rule ("50 km", the km a
    // rider needs to join) with no label, which read as a distance. The rules stay in the "Who can join" card; with no
    // city the line is left out.
    final city = (_crew?.city ?? _view?.summary.city ?? '').trim();
    final Widget band = switch (layout) {
      // Calm: a plain tinted band.
      AppLayout.calm => ColoredBox(key: const Key('club_cover_band'), color: AppTheme.tint),
      // Bold: the club accent gradient with the hero lane marks.
      AppLayout.bold => Stack(key: const Key('club_cover_band'), fit: StackFit.expand, children: [
          DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: clubAccentColors(_look.accent)))),
          const CcLaneMarks(),
        ]),
      null => DecoratedBox(
          key: const Key('club_cover_band'),
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: clubAccentColors(_look.accent))),
        ),
    };
    final coverUrl = _crew?.cover?.url ?? _view?.summary.coverUrl;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          height: coverH,
          width: double.infinity,
          child: coverUrl == null
              ? band
              : ClubCoverImage(key: const Key('club_cover_image'), url: coverUrl, crop: _crew?.cover?.crop ?? CoverCrop.centre, fallback: band),
        ),
        Positioned(
          left: 10,
          top: 10,
          child: DsRoundButton(
            key: const Key('club_back'),
            icon: Icons.arrow_back_rounded,
            label: 'Back',
            size: 48,
            background: AppTheme.card,
            onTap: () => Navigator.maybePop(context),
          ),
        ),
        if (credOn && level != null)
          Positioned(
            right: 14,
            top: layout == null ? 104 : 14,
            child: Transform.rotate(
              angle: 0.05,
              child: Container(
                key: const Key('club_level_pill'),
                // v3.62 polish: long level names (and large text) ran the pill
                // across the cover; cap it at 60% of the screen, one line.
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.warnBorder)),
                child: Text(
                  rcT('v362.club.levelPill', {'n': level.n, 'name': level.name}),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(fontWeight: FontWeight.w800, color: AppTheme.warnText),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, stampTop, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ClubStamp(key: const Key('club_stamp'), name: _name, photoUrl: _photo, size: stampSize, look: _look),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: stampSize / 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (city.isNotEmpty)
                        Text(city, key: const Key('club_city'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                      Semantics(
                        header: true,
                        child: Text(_name.isEmpty ? 'Club' : _name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(fontSize: 22, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stats(bool credOn, [AppLayout? layout]) {
    final c = credOn ? _cred?.counters : null;
    // v3.62 round 2: the club's Road points total (roadCred), with how many riders keep theirs private.
    final pts = credOn ? _cred?.roadPoints : null;
    if (layout != null) return _statsV3(layout, c, pts);
    final stats = Wrap(
      key: const Key('club_stats'),
      spacing: 24,
      runSpacing: 8,
      children: [
        ClubStat(value: fmtThousands(_riders), label: _riders == 1 ? 'rider' : 'riders'),
        if (c != null) ClubStat(value: fmtThousands(c.groupRides), label: 'group rides'),
        if (c != null) ClubStat(value: fmtThousands(c.km), label: 'club km'),
        if (pts != null) ClubStat(key: const Key('club_points_total'), value: fmtThousands(pts.total), label: rcT('v362.club.points.total')),
      ],
    );
    final hidden = pts?.hiddenLine ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: Space.s12),
      child: hidden.isEmpty
          ? stats
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              stats,
              const SizedBox(height: 6),
              Text(hidden, key: const Key('club_points_hidden'), style: AppText.caption),
            ]),
    );
  }

  /// v3.62 layouts: the same numbers as [_stats]. Bold: 2x2 big-number tiles (Road points in amber). Calm: one line
  /// of four columns (a wrapping row at large text). Same keys as today.
  Widget _statsV3(AppLayout layout, ClubCounters? c, ClubPoints? pts) {
    final items = <(String, String, Key?)>[
      (fmtThousands(_riders), _riders == 1 ? 'rider' : 'riders', null),
      if (c != null) (fmtThousands(c.groupRides), 'group rides', null),
      if (c != null) (fmtThousands(c.km), 'club km', null),
      if (pts != null) (fmtThousands(pts.total), rcT('v362.club.points.total'), const Key('club_points_total')),
    ];
    final hidden = pts?.hiddenLine ?? '';
    final large = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final Widget stats;
    if (layout == AppLayout.bold) {
      stats = LayoutBuilder(
        builder: (context, box) {
          final w = (box.maxWidth - 10) / 2;
          return Wrap(key: const Key('club_stats'), spacing: 10, runSpacing: 10, children: [
            for (final (value, label, key) in items)
              SizedBox(
                key: key,
                width: w,
                child: DsCard(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: CcCount(value: value, label: label, valueColor: key == null ? AppTheme.brand : AppTheme.warnText),
                ),
              ),
          ]);
        },
      );
    } else if (large) {
      stats = Wrap(key: const Key('club_stats'), spacing: 24, runSpacing: 8, children: [
        for (final (value, label, key) in items) ClubStat(key: key, value: value, label: label),
      ]);
    } else {
      stats = Row(key: const Key('club_stats'), children: [
        for (final (value, label, key) in items)
          Expanded(
            key: key,
            child: Semantics(
              container: true,
              label: '$value $label',
              excludeSemantics: true,
              child: Column(children: [
                Text(value, maxLines: 1, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text(label, maxLines: 2, textAlign: TextAlign.center, style: AppText.caption),
              ]),
            ),
          ),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.only(top: Space.s12),
      child: hidden.isEmpty
          ? stats
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              stats,
              const SizedBox(height: 6),
              Text(hidden, key: const Key('club_points_hidden'), style: AppText.caption),
            ]),
    );
  }

  /// Join / Ask to join / Cancel request for riders not in yet; chat, invite and edit for members.
  /// v3.62 layouts: members get "Open the club chat" as a wide button above the round ones.
  Widget _actionsRow(BuildContext context, [AppLayout? layout]) {
    final c = _crew;
    if (c == null) {
      if (_status == 'REQUESTED') {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DsCard(tinted: true, child: Text(rcT('v362.club.requested', {'club': _name}), style: AppText.body)),
          const SizedBox(height: 10),
          DsButton(key: const Key('club_cancel_request'), label: 'Cancel request', tone: DsButtonTone.outline, onPressed: _cancelRequest),
        ]);
      }
      if (_operatorClub || _view == null) return const SizedBox.shrink();
      return DsButton(
        key: const Key('club_join'),
        label: _busy ? 'Please wait…' : (_isPublic ? rcT('v362.club.join.cta') : rcT('v362.club.join.ask')),
        icon: _isPublic ? Icons.group_add_rounded : Icons.lock_open_rounded,
        onPressed: _busy ? null : _startJoin,
      );
    }
    final chatOn = _chatOn(context);
    if (layout != null) {
      final round = _roundActions(c, chatOn: false);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (chatOn)
          DsButton(
            key: const Key('club_open_chat'),
            label: rcT('v362.club.chat.open'),
            icon: Icons.chat_bubble_outline_rounded,
            onPressed: () => ChatThreadScreen.open(context, chatId: 'cc_${c.crewId.substring(3)}', title: c.name, avatarUrl: c.photoUrl),
          ),
        if (chatOn && round.isNotEmpty) const SizedBox(height: 10),
        if (round.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: round),
      ]);
    }
    return Wrap(spacing: 8, runSpacing: 8, children: _roundActions(c, chatOn: chatOn));
  }

  List<Widget> _roundActions(CrewDetail c, {required bool chatOn}) => [
        if (chatOn)
          DsRoundButton(
            key: const Key('club_open_chat'),
            icon: Icons.chat_bubble_outline_rounded,
            label: 'Club chat',
            size: 48,
            onTap: () => ChatThreadScreen.open(context, chatId: 'cc_${c.crewId.substring(3)}', title: c.name, avatarUrl: c.photoUrl),
          ),
        if (c.canInvite) DsRoundButton(key: const Key('club_invite'), icon: Icons.person_add_alt_1_rounded, label: 'Invite friends', size: 48, onTap: () => _actions.invite(c)),
        // v3.62 wave 4: the club share cards (Share_ClubTemplates), in the club look.
        DsRoundButton(key: const Key('club_share_card'), icon: Icons.ios_share_rounded, label: 'Share club card', size: 48, onTap: () => ShareStudioScreen.open(context, StudioInput.club(c))),
        if (c.canManage)
          DsRoundButton(
            key: const Key('club_edit'),
            icon: Icons.edit_outlined,
            label: 'Edit club',
            size: 48,
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ClubEditScreen(crew: c, eligibility: _elig)));
              if (changed == true) await _load();
            },
          ),
        if (c.isAdmin) DsRoundButton(key: const Key('club_settings'), icon: Icons.tune_rounded, label: 'Crew settings', size: 48, onTap: () => _actions.settings(c)),
      ];

  List<Widget> _aboutTab(bool credOn) {
    final cred = credOn ? _cred : null;
    final clubChallenges = cred == null ? const <RoadChallenge>[] : cred.challenges.where((c) => c.scope == ChallengeScope.club).toList();
    RoadAward? sweeper;
    for (final a in cred?.awards ?? const <RoadAward>[]) {
      if (a.id == 'sweeper_of_month') sweeper = a;
    }
    final e = clubJoinRulesOn(context) ? _elig : null;
    final rules = e?.rules;
    return [
      if (cred != null) ...[
        DsCard(
          key: const Key('club_level_card'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewLevelsScreen(crewId: widget.crewId))),
          semanticsLabel: 'Club level ${cred.level.name}. ${cred.level.next?.headline ?? 'Top level'}',
          child: Row(children: [
            LevelRing(level: cred.level, size: 56),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rcT('v362.club.level.title', {'name': cred.level.name}), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                Text(_levelLine(cred), style: AppText.caption),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
          ]),
        ),
        const SizedBox(height: Space.s12),
        if (clubChallenges.isNotEmpty) ...[
          ClubVoice('v362.club.challenges.title', subKey: 'v362.club.challenges.sub'),
          const SizedBox(height: Space.s8),
          for (final ch in clubChallenges.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s8),
              child: DsCard(
                key: Key('club_challenge_${ch.id}'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewChallengesScreen())),
                semanticsLabel: '${ch.title}, ${ch.progressLine}',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ch.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  // v3.62 polish: the column is start-aligned, so the bar got loose
                  // width and collapsed (or filled to its own width); stretch it.
                  SizedBox(width: double.infinity, child: DsProgressBar(key: Key('club_challenge_bar_${ch.id}'), value: ch.fraction, height: 8)),
                  const SizedBox(height: 4),
                  Text([ch.progressLine, if (ch.rewardRp > 0) '+${ch.rewardRp} RP club', if (ch.rewardBadgeName.isNotEmpty) ch.rewardBadgeName].where((s) => s.isNotEmpty).join(' · '), style: AppText.caption),
                ]),
              ),
            ),
          const SizedBox(height: Space.s4),
        ],
        if (sweeper != null) ...[
          DsCard(
            key: const Key('club_sweeper'),
            tinted: true,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewAwardsScreen(crewId: widget.crewId))),
            child: Row(children: [
              Icon(Icons.military_tech_rounded, color: AppTheme.warnText),
              const SizedBox(width: 12),
              Expanded(
                child: sweeper.rider == null || sweeper.rider!.isHidden
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(rcT('v362.club.sweeper.title'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        const HiddenByRider(),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${rcT('v362.club.sweeper.title')}: ${sweeper.rider!.valueOrNull!.shownName}', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        if (sweeper.rider!.valueOrNull!.line.isNotEmpty) Text(sweeper.rider!.valueOrNull!.line, style: AppText.caption),
                      ]),
              ),
            ]),
          ),
          const SizedBox(height: Space.s12),
        ],
      ],
      DsCard(
        key: const Key('club_about_card'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(rcT('v362.club.about.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(_description.isEmpty ? rcT('v362.club.about.empty') : _description, maxLines: 4, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(color: AppTheme.text2)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('club_about_more'),
              // v3.62 polish: shared left-aligned style, lines up with the text above.
              style: dsLeadingTextButtonStyle(),
              // v3.62 audit: wait for the rules page and reload, so house rules accepted there do not show "Accept" again.
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ClubAboutRulesScreen(
                    clubName: _name,
                    photoUrl: _photo,
                    description: _description,
                    isPublic: _isPublic,
                    createdAt: _crew?.createdAt ?? 0,
                    rules: rules,
                    crewId: widget.crewId,
                    houseRules: _houseRules,
                    member: _member,
                    rulesAcceptedAt: _crew?.rulesAcceptedAt ?? 0,
                    rulesAccepted: _crew?.rulesAccepted ?? false,
                    look: _look,
                  ),
                ));
                if (mounted) await _load();
              },
              child: Text(rcT('v362.club.about.more')),
            ),
          ),
        ]),
      ),
      if (rules != null && !rules.isEmpty) ...[
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('club_who_can_join'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rcT('v362.club.who.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final l in rules.previewLines()) DsChip(l)]),
            if (!_member && e != null) ...[
              const SizedBox(height: 6),
              Text(e.qualifies ? rcT('v362.club.who.youQualify') : e.headline, style: AppText.label.copyWith(color: e.qualifies ? AppTheme.accentText : AppTheme.text2)),
            ],
          ]),
        ),
      ],
      // v3.62 community feed: the club's posts and Follow (hidden while `communityFeed` is off).
      if (_name.isNotEmpty) CommunityPostsRow(key: const Key('club_posts_row'), crewId: widget.crewId, crewName: _name),
    ];
  }

  String _levelLine(ClubRoadCred cred) {
    final next = cred.level.next;
    final home = cred.counters.allHomeRate;
    final parts = [
      if (next != null) next.headline else 'Top level',
      if (home != null) '${(home * 100).round()}% all home',
    ];
    return parts.join(' · ');
  }

  List<Widget> _memberFooter(CrewDetail c) => [
        const SizedBox(height: Space.s24),
        DsButton(
          key: const Key('club_leave'),
          label: 'Leave crew',
          icon: Icons.logout_rounded,
          tone: DsButtonTone.outline,
          onPressed: () async {
            if (await _actions.leave(c) && mounted) Navigator.maybePop(context);
          },
        ),
        if (c.isAdmin) ...[
          const SizedBox(height: Space.s12),
          DsButton(
            key: const Key('club_delete'),
            label: 'Delete crew',
            icon: Icons.delete_outline_rounded,
            tone: DsButtonTone.sos,
            onPressed: () async {
              if (await _actions.delete(c) && mounted) Navigator.maybePop(context);
            },
          ),
        ],
      ];

  bool _ownsLiveRide(BuildContext context) {
    final convoys = context.watch<ConvoyService?>();
    final c = convoys?.activeConvoy;
    final me = convoys?.myUserId;
    return c != null && me != null && c.tripStatus != 'ENDED' && c.isTripOwner(me);
  }

  /// v3.62 club-hosted rides: Public is offered to clubs at level 2 and up (the club Road cred level when known).
  bool get _canHostPublic => (_cred?.level.n ?? 1) >= 2;

  /// Club_RidesTab: the v3.60 hosted rides (plan, interested, edit, cancel) and the v3.55 "Start a ride" with the
  /// crew's ride invites, under the riding-voice titles.
  List<Widget> _ridesTab() {
    final c = _crew;
    final clubRides = context.featureOn(CommunitiesService.ridesFlag) && context.featureOn(FeatureFlagsService.clubRidesV2Flag);
    final invites = c == null ? const <RideInvite>[] : (context.watch<RideInvitesService?>()?.pending ?? const <RideInvite>[]).where((i) => i.crewId == c.crewId).toList();
    return [
      ClubVoice('v362.club.rides.title', subKey: 'v362.club.rides.sub'),
      const SizedBox(height: Space.s12),
      // v3.62 club-hosted rides (`communityRides` + `clubRidesV2`; every layout and the switches-off page share this
      // tab). Host = admins and co-admins, as the gateway's create rule (CR.canManage). Public = club level 2+ from
      // the club's Road cred; the gateway still decides (PUBLIC_NOT_ALLOWED), approved operators included.
      if (clubRides) ...[
        ClubRidesSection(key: const Key('club_rides_v2'), crewId: widget.crewId, clubName: _name, canHost: c?.canManage ?? false, canPublic: (c?.canManage ?? false) && _canHostPublic),
        // v3.62 community rides: admins pick who can host and whether new rides have pillion seats.
        if ((c?.canManage ?? false) && PillionSeatsService.communityOn)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('club_ride_settings'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => CrewRideSettingsScreen.open(context, widget.crewId, crewName: _name),
              icon: Icon(Icons.tune_rounded, color: AppTheme.primary),
              label: Text('Ride settings: who can host, pillion seats', style: AppText.label.copyWith(color: AppTheme.primary)),
            ),
          ),
        const SizedBox(height: Space.s16),
      ],
      if (context.featureOn(CommunitiesService.ridesFlag)) ...[
        CommunityRidesSection(key: const Key('club_rides_section'), crewId: widget.crewId, member: _member, hideClubRides: clubRides),
        const SizedBox(height: Space.s16),
      ],
      if (c != null && context.featureOn('crewRides')) ...[
        DsButton(
          key: const Key('club_start_ride'),
          label: _ownsLiveRide(context) ? 'Invite crew to my ride' : rcT('v362.club.rides.host'),
          icon: Icons.two_wheeler_rounded,
          onPressed: () => startRideWithCrew(context, crewId: c.crewId, crewName: c.name),
        ),
        const SizedBox(height: Space.s12),
        for (final i in invites)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s8),
            child: DsCard(
              onTap: () => RideInviteScreen.open(context, i.inviteId),
              semanticsLabel: 'Ride invite from ${i.hostUsername}',
              child: Row(children: [
                UserAvatar(label: i.hostUsername, avatarUrl: i.hostAvatarUrl, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i.rideName.isNotEmpty ? i.rideName : 'Group ride', style: AppText.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${i.hostUsername} invited you', style: AppText.caption.copyWith(color: AppTheme.text2)),
                  ]),
                ),
                const DsChip('Open'),
              ]),
            ),
          ),
      ],
    ];
  }

  /// v3.62 round 2 admin pin: a sheet of the latest club chat messages; the picked one is pinned for everyone.
  Future<void> _pickPin(CrewDetail c) async {
    final chat = context.read<ChatService?>();
    final crews = context.read<CrewsService>();
    var msgs = const <ChatMessage>[];
    try {
      if (chat != null) msgs = (await chat.messages('cc_${c.crewId.substring(3)}')).$2;
    } catch (_) {}
    if (!mounted) return;
    final recent = msgs.where((m) => m.text.trim().isNotEmpty && !m.pending && !m.failed && m.messageId.isNotEmpty).toList().reversed.take(20).toList();
    final picked = await showAppSheet<ChatMessage>(
      context,
      title: rcT('v362.club.chat.pinPick'),
      isScrollControlled: true,
      builder: (sheet) => recent.isEmpty
          ? Padding(padding: const EdgeInsets.all(16), child: Text(rcT('v362.club.chat.pinNone'), key: const Key('club_pin_none'), style: AppText.body))
          : Column(mainAxisSize: MainAxisSize.min, children: [
              for (final m in recent)
                ListTile(
                  key: Key('club_pin_pick_${m.messageId}'),
                  minTileHeight: 48,
                  title: Text(m.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body),
                  subtitle: Text(m.senderLabel, style: AppText.caption), // v3.62 privacy fix: never the username
                  onTap: () => Navigator.pop(sheet, m),
                ),
            ]),
    );
    if (picked == null || !mounted) return;
    final (_, err) = await crews.pinMessage(c.crewId, picked.messageId);
    if (!mounted) return;
    showAppToast(context, err?.message ?? rcT('v362.club.chat.pinnedDone'), error: err != null);
    if (err == null) await _load();
  }

  Future<void> _unpin(CrewDetail c) async {
    final err = await context.read<CrewsService>().unpinMessage(c.crewId);
    if (!mounted) return;
    showAppToast(context, err?.message ?? rcT('v362.club.chat.unpinned'), error: err != null);
    if (err == null) await _load();
  }

  /// v3.62 round 2: the pinned message at the top of the chat tab (redesignV362), with Unpin for the admins.
  Widget _pinnedCard(CrewDetail c, PinnedMessage p) => DsCard(
        key: const Key('club_chat_pinned'),
        tinted: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.push_pin_rounded, size: 20, color: AppTheme.accentText)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.chat.pinned'), style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppTheme.accentText)),
              const SizedBox(height: 2),
              Text(p.text, maxLines: 6, overflow: TextOverflow.ellipsis, style: AppText.body),
              const SizedBox(height: 2),
              Text(ChatNames.person(p.fromName), style: AppText.caption), // v3.62 privacy fix: never the username
            ]),
          ),
          if (c.canManage)
            TextButton(
              key: const Key('club_chat_unpin'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => _unpin(c),
              child: Text(rcT('v362.club.chat.unpin')),
            ),
        ]),
      );

  /// Club_ChatTab: the club chat opens the existing chat screen. v3.62 round 2 (redesignV362): the pinned message
  /// on top, and "Pin a message" for the admins.
  List<Widget> _chatTab() {
    final c = _crew!;
    final pinOn = clubsV362On(context);
    final pinned = pinOn ? c.pinned : null;
    return [
      if (pinned != null) ...[_pinnedCard(c, pinned), const SizedBox(height: Space.s12)],
      DsCard(
        key: const Key('club_chat_card'),
        onTap: () => ChatThreadScreen.open(context, chatId: 'cc_${c.crewId.substring(3)}', title: c.name, avatarUrl: c.photoUrl),
        semanticsLabel: '${rcT('v362.club.chat.title')}. ${rcT('v362.club.chat.open')}',
        child: Row(children: [
          Icon(Icons.radio_rounded, color: AppTheme.accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.chat.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              Text(rcT('v362.club.chat.sub', {'club': c.name, 'n': _riders}), style: AppText.caption),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
        ]),
      ),
      const SizedBox(height: Space.s12),
      DsButton(
        key: const Key('club_chat_open'),
        label: rcT('v362.club.chat.open'),
        icon: Icons.chat_bubble_outline_rounded,
        onPressed: () => ChatThreadScreen.open(context, chatId: 'cc_${c.crewId.substring(3)}', title: c.name, avatarUrl: c.photoUrl),
      ),
      if (pinOn && c.canManage) ...[
        const SizedBox(height: 8),
        DsButton(key: const Key('club_chat_pin'), label: rcT('v362.club.chat.pin'), icon: Icons.push_pin_outlined, tone: DsButtonTone.outline, onPressed: () => _pickPin(c)),
      ],
    ];
  }

  Future<bool> _vote(CrewPoll p, List<String> ids) async {
    final (updated, err) = await context.read<CrewsService>().vote(widget.crewId, p, ids);
    if (err != null) {
      if (mounted) _actions.say(err, error: true); // v3.62 polish: error toast
      return false;
    }
    if (updated != null && mounted) setState(() => _polls = [for (final x in _polls) x.pollId == updated.pollId ? updated : x]);
    return true;
  }

  List<Widget> _pollsTab() {
    final c = _crew!;
    final open = _polls.where((p) => p.open).toList();
    final closed = _polls.where((p) => !p.open).toList();
    return [
      if (c.canCreatePoll) ...[
        DsButton(key: const Key('club_new_poll'), label: 'New poll', icon: Icons.add_rounded, tone: DsButtonTone.outline, onPressed: () => _actions.newPoll(c.crewId)),
        const SizedBox(height: Space.s16),
      ],
      if (_polls.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s16),
          child: Text(c.canCreatePoll ? 'No polls yet. Ask the crew where or when to ride.' : 'No polls yet.', textAlign: TextAlign.center, style: AppText.body.copyWith(color: AppTheme.text2)),
        ),
      for (final p in open) PollCard(poll: p, onVote: (ids) => _vote(p, ids), onMore: () => _actions.pollMenu(c.crewId, p)),
      if (closed.isNotEmpty) ...[
        const SizedBox(height: Space.s8),
        Text('Closed', style: AppText.label.copyWith(color: AppTheme.text2)),
        const SizedBox(height: Space.s8),
        for (final p in closed) PollCard(poll: p, onVote: null, onMore: p.canDelete ? () => _actions.pollMenu(c.crewId, p) : null),
      ],
    ];
  }
}

/// POST /communities/:id/join with the plain answers: "Welcome in" (MEMBER), "Request sent" (REQUESTED; also when
/// the conditions are not met and the admins allow approval), or the gateway's reason (a 403 `not_eligible`).
/// Returns the status, or null when refused.
///
/// v3.62 round 2 (switch `redesignV362`): when the club asks riders to accept its house rules, the rules sheet comes
/// first ([accepted] when the rider already ticked them on Club_JoinRules) and the join sends `{acceptRules: true}`.
/// A 409 RULES_NOT_ACCEPTED (rules added since the page loaded) shows the sheet with the gateway's rules and tries
/// once more. With the switch off this is the v3.60 join, unchanged.
Future<String?> joinClub(BuildContext context, String crewId, {ClubHouseRules houseRules = ClubHouseRules.none, String clubName = '', bool accepted = false}) async {
  final api = context.read<ApiClient?>();
  if (api == null) return null;
  final crews = context.read<CrewsService?>();
  String? status;
  if (!clubsV362OnNow(context)) {
    final (s, err) = await CommunitiesService(api).join(crewId);
    if (!context.mounted) return null;
    if (err != null) {
      showAppToast(context, err, error: true);
      return null;
    }
    status = s;
  } else {
    var accept = accepted;
    if (!accept && houseRules.mustAccept) {
      accept = await showHouseRulesAccept(context, houseRules, clubName: clubName);
      if (!accept || !context.mounted) return null;
    }
    var out = await CommunitiesService(api).joinClub(crewId, acceptRules: accept);
    if (!context.mounted) return null;
    if (out.needsRules && !accept) {
      final rules = out.error?.houseRules ?? houseRules;
      if (rules.isEmpty) {
        showAppToast(context, out.error!.message, error: true);
        return null;
      }
      if (!await showHouseRulesAccept(context, rules, clubName: clubName) || !context.mounted) return null;
      out = await CommunitiesService(api).joinClub(crewId, acceptRules: true);
      if (!context.mounted) return null;
    }
    if (out.error != null) {
      showAppToast(context, out.error!.message, error: true);
      return null;
    }
    status = out.status;
  }
  crews?.refresh().ignore();
  showAppToast(context, status == 'MEMBER' ? rcT('v362.club.join.welcome') : rcT('v362.club.join.sent'));
  return status;
}
