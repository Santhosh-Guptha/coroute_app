part of 'rider_profile_screen.dart';

// v3.62 Profile_Insta (owner, 4 Dec 2026; canvas docs/design/v3.62_redesign/Profile_Insta.dc.html, public artboard):
// another rider's profile as a photo-grid profile, behind `redesignV362`. Layout only: the same load, the same "rides
// together" list and the same actions ([_actionButtons]: add / accept / remove friend, message, invite to a trip,
// block, unblock, report), in the order the gateway sends them; Add friend / Accept and Message move up into the
// buttons row, the rest stay below. The gateway does not send another rider's friend or club count, bikes or rides,
// so the header shows Rides · km (a lock when kept for friends) · Mutual friends · Crews in common, and there is no
// Garage tab. Level and patches come from the Road cred card (privacy applied by the gateway): hidden is a lock and
// "Hidden by rider", never a 0.
// v3.62 "Who sees what" (owner, 4 Dec 2026): rides, km, level, Road points, the patch count, riding since and the city
// are public; the bio unless the rider keeps it for friends. Friends get the items the rider left on (ride stats, the
// ride list, last ride, garage, patches, clubs, rider score); the gateway says which in `visible`. A locked item reads
// "Friends only" for a non-friend and "Hidden by rider" for a friend; never a 0 or a blank.
extension _RiderProfileV362 on _RiderProfileScreenState {
  static String relationLabel(String relation) => switch (relation) {
        'FRIENDS' => 'Friend',
        'PENDING_OUT' => 'Request sent',
        'PENDING_IN' => 'Wants to be friends',
        'BLOCKED' => 'Blocked',
        'SELF' => 'You',
        _ => 'Rider',
      };

  Widget _buildV362(BuildContext context) {
    final svc = context.read<FriendsService>();
    final p = _p;
    final credOn = osCredOn(context);
    if (p != null && credOn && !_cardAsked && p.relation != 'BLOCKED') {
      _cardAsked = true;
      final name = p.username;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadCardV362(name);
      });
    }
    // v3.62 Bold / Calm layouts (owner, 5 Dec 2026; canvas Profile_Bold / Profile_Calm, friend view): Bold draws the
    // head as the teal hero (full screen only, not the sheet); both add the "Everyone sees ..." line over the tabs.
    return AppLayoutBuilder(builder: (context, layout) {
      final bold = layout == AppLayout.bold && !widget.asSheet && !_loading && p != null;
      final list = ListView(
        key: const Key('rider_profile_v362'),
        padding: bold
            ? const EdgeInsets.only(bottom: 28)
            : (widget.asSheet ? const EdgeInsets.fromLTRB(16, 0, 16, 24) : const EdgeInsets.fromLTRB(16, 8, 16, 28)),
        children: [
          if (bold)
            ..._publicBodyV362(context, p, svc, credOn, layoutsOn: true, bold: true)
          else ...[
            if (!widget.asSheet || p != null)
              ProfileTopBarV362(
                key: const Key('pf_public_top_bar'),
                title: p == null ? osT('v362.pf.public.title') : '@${p.username}',
                onBack: widget.asSheet ? null : () => Navigator.maybePop(context),
              ),
            const SizedBox(height: Space.s8),
            if (_loading)
              const SkeletonProfile(cards: 1)
            else if (p == null)
              DsCard(child: Text("This rider's profile isn't available.", style: AppText.body))
            else
              ..._publicBodyV362(context, p, svc, credOn, layoutsOn: layout != null),
          ],
        ],
      );
      if (widget.asSheet) return Material(color: AppTheme.bg, child: list);
      return Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(child: ContentWidth(maxWidth: 640, child: list)),
      );
    });
  }

  List<Widget> _publicBodyV362(BuildContext context, RiderProfile p, FriendsService svc, bool credOn, {bool layoutsOn = false, bool bold = false}) {
    final display = (p.displayName ?? '').isNotEmpty ? p.displayName! : p.username;
    final card = credOn && p.relation != 'BLOCKED' ? _card : null;
    final level = card?.level;
    final shownLevel = level?.valueOrNull;
    final badges = card?.badges;
    final acts = _actionsOf(p);
    final chatOn = context.featureOn('friendChat');
    final promoted = <String>{
      if (acts.contains('add_friend')) 'add_friend',
      if (acts.contains('accept_friend')) 'accept_friend',
      if (acts.contains('message') && chatOn) 'message',
    };
    final friend = p.relation == 'FRIENDS';
    final shownBadges = badges?.valueOrNull ?? const <RiderBadge>[];
    void openCard() => RewRiderCardScreen.open(context, p.username);

    final relationPill = ProfilePillV362(key: const Key('pf_public_relation'), text: relationLabel(p.relation), icon: friend ? Icons.how_to_reg_rounded : Icons.person_outline_rounded);
    final credPill = credOn && p.relation != 'BLOCKED'
        ? ProfilePillV362(
            key: const Key('pf_public_cred'),
            text: level == null ? osT('v362.pf.public.cred') : (shownLevel?.title ?? 'Level · $hiddenByRider'),
            icon: Icons.military_tech_rounded,
            locked: level?.isHidden ?? false,
            semanticLabel: level == null
                ? '${osT('v362.pf.public.cred')}. Open'
                : (shownLevel == null ? 'Level: hidden by rider. Open Road cred' : '${shownLevel.title}. Open Road cred'),
            onTap: openCard,
          )
        : null;
    final stats = ProfileStats.public(
      trips: p.hasStats ? (p.trips ?? 0) : null,
      km: p.hasStats ? (p.totalKm ?? 0) : null,
      mutualFriends: p.mutualFriends,
      crewsInCommon: p.crewsInCommonCount,
    );
    final avatarLabel = "$display's profile picture${shownLevel == null ? '' : ', ${shownLevel.title}'}";

    final head = bold
        ? <Widget>[
            // v3.62 Profile · Bold, friend view: only what today's view shows (rider since, bio, city; never the bike,
            // the garage is a friends item).
            ProfileBoldHeroV3(
              key: const Key('pf_public_header'),
              topBar: HeroTopBarV3(key: const Key('pf_public_top_bar'), title: '@${p.username}', onBack: () => Navigator.maybePop(context)),
              avatar: ProfileAvatarRingV362(key: const Key('pf_public_avatar'), label: display, avatarUrl: p.avatarUrl, level: shownLevel, size: 120, semanticLabel: avatarLabel),
              name: Semantics(
                header: true,
                child: Text(display, key: const Key('pf_public_card'), maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: ProfileBoldText.name),
              ),
              lines: [
                if (p.memberSince.isNotEmpty) Text('Rider since ${p.memberSince}', textAlign: TextAlign.center, style: ProfileBoldText.line),
                ProfileAboutV362(key: const Key('pf_public_about'), bio: p.bio, city: p.city, bioKey: const Key('pf_public_bio'), cityKey: const Key('pf_public_city'), onHero: V3Hero.onHero),
              ],
              pills: [relationPill, ?credPill],
              stats: stats,
            ),
          ]
        : <Widget>[
      ProfileHeaderV362(
        key: const Key('pf_public_header'),
        avatar: ProfileAvatarRingV362(
          key: const Key('pf_public_avatar'),
          label: display,
          avatarUrl: p.avatarUrl,
          level: shownLevel,
          semanticLabel: avatarLabel,
        ),
        stats: stats,
      ),
      const SizedBox(height: Space.s12),
      Semantics(
        header: true,
        child: Text(display, key: const Key('pf_public_card'), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 18)),
      ),
      if (p.memberSince.isNotEmpty) Text('Rider since ${p.memberSince}', style: AppText.label.copyWith(color: AppTheme.text2)),
      ProfileAboutV362(key: const Key('pf_public_about'), bio: p.bio, city: p.city, bioKey: const Key('pf_public_bio'), cityKey: const Key('pf_public_city')),
      const SizedBox(height: Space.s8),
      Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [relationPill, ?credPill]),
          ];
    final rest = <Widget>[
      if (promoted.isNotEmpty) ...[
        if (!bold) const SizedBox(height: Space.s12),
        FitRow(children: [
          if (promoted.contains('add_friend'))
            DsButton(
              key: const Key('pf_add_friend'),
              label: 'Add friend',
              icon: Icons.person_add_alt_1_rounded,
              height: 48,
              fontSize: 15,
              onPressed: _busy ? null : () => _run(() async => (await svc.sendRequest(p.username, byCode: false)).error, 'Request sent'),
            ),
          if (promoted.contains('accept_friend'))
            DsButton(
              key: const Key('pf_accept_friend'),
              label: 'Accept request',
              height: 48,
              fontSize: 15,
              onPressed: _busy ? null : () => _run(() async => (await svc.sendRequest(p.username, byCode: false)).error, 'You are now friends'),
            ),
          if (promoted.contains('message'))
            DsButton(
              key: const Key('profile_message'),
              label: 'Message',
              icon: Icons.chat_bubble_outline_rounded,
              // v3.62 Profile · Bold: Message is the filled button on top.
              tone: bold ? DsButtonTone.brand : DsButtonTone.outline,
              height: 48,
              fontSize: 15,
              onPressed: () => ChatThreadScreen.openWithFriend(context, username: p.username, displayName: p.displayName, avatarUrl: p.avatarUrl),
            ),
        ]),
      ],
      if (!p.hasStats && p.relation != 'SELF' && p.relation != 'BLOCKED') ...[
        const SizedBox(height: Space.s8),
        Text(
          p.publicStats ? 'Ride totals are shown to friends only.' : '${_totalsName(p.displayName)} keeps ride totals for friends.',
          key: const Key('pf_public_totals_hidden'),
          style: AppText.caption.copyWith(color: AppTheme.text2),
        ),
      ],
      const SizedBox(height: Space.s16),
      ProfileHighlightsRowV362(key: const Key('pf_public_highlights'), children: [
        for (final b in shownBadges.take(8))
          ProfileHighlightV362(
            key: Key('pf_public_hl_${b.id}'),
            label: b.displayName,
            semanticLabel: '${b.displayName}, ${b.tier.label} patch. Open Road cred',
            ring: tierColor(b.tier),
            fill: tierTint(b.tier),
            onTap: openCard,
          ),
        for (final c in p.crewsInCommon) ProfileHighlightV362(label: c, semanticLabel: 'Crew in common: $c', initials: avatarInitials(c)),
        // v3.62 their public clubs (a friends item), not already shown as a crew in common.
        if (p.shows(FriendItem.clubs, hasData: p.clubs != null))
          for (final c in (p.clubs ?? const <({String crewId, String name})>[]).where((c) => !p.crewsInCommon.contains(c.name)))
            ProfileHighlightV362(key: Key('pf_public_club_${c.crewId}'), label: c.name, semanticLabel: '${c.name} club', initials: avatarInitials(c.name)),
      ]),
      const SizedBox(height: Space.s12),
      ProfileTabsV362(
          key: const Key('pf_public_tabs'),
          segmented: bold,
          // v3.62 layouts: "Everyone sees ride totals, level and city. Friends see what <name> allows." (new text).
          header: layoutsOn ? WhoSeesLineV3(name: display) : null,
          tabs: [
        ProfileTabSpec(id: 'rides', label: 'Rides', icon: Icons.route_rounded, build: (context) => _publicRidesV362(context, p)),
        if (card != null)
          ProfileTabSpec(
            id: 'patches',
            label: 'Patches',
            icon: Icons.military_tech_outlined,
            build: (context) => badges == null || badges.isHidden
                ? ProfileNoteV362(key: const Key('pf_public_patches_hidden'), text: 'Patches: ${friend ? hiddenByRider : ProfileLock.friendsOnly.label}', locked: true)
                : shownBadges.isEmpty
                    ? ProfileNoteV362(text: '$display has no patches yet.')
                    : PatchGrid(badges: shownBadges, onTap: (_) => openCard()),
          ),
        ProfileTabSpec(id: 'garage', label: 'Garage', icon: Icons.two_wheeler_rounded, build: (context) => _publicGarageV362(context, p)),
      ]),
      const SizedBox(height: Space.s24),
      ..._actionButtons(p, svc, skip: promoted),
    ];
    if (!bold) return [...head, ...rest];
    return [...head, for (final w in rest) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: w)];
  }

  /// The note for a friends item this viewer does not get: "Friends only" for a non-friend, "Hidden by rider" for a
  /// friend (the rider turned it off).
  Widget _lockedV362(RiderProfile p, String what, Key key) {
    final lock = p.relation == 'FRIENDS' ? ProfileLock.riderHidden : ProfileLock.friendsOnly;
    return ProfileNoteV362(key: key, locked: true, text: '$what: ${lock.label}');
  }

  /// Rides tab (v3.62 "Who sees what"): for friends, the ride stats (hours, longest and average ride, km per month,
  /// rider score), the last ride, their recent rides and the rides we were both on, each as the rider allows. Tiles
  /// carry km and date only: never a place or a speed. A non-friend sees one "Friends only" note.
  Widget _publicRidesV362(BuildContext context, RiderProfile p) {
    if (p.relation != 'FRIENDS') {
      return ProfileNoteV362(
        key: const Key('pf_public_rides_locked'),
        locked: true,
        text: 'Ride stats and rides show here once you and ${p.username} are friends.',
      );
    }
    final list = _together;
    final statsOn = p.shows(FriendItem.rideStats, hasData: p.hasFriendStats);
    final scoreOn = p.shows(FriendItem.riderScore, hasData: p.score != null);
    final lastOn = p.shows(FriendItem.lastRide, hasData: p.lastRide != null);
    final ridesOn = p.shows(FriendItem.rideList, hasData: true);
    String km(double? v) => '${ProfileStats.thousands(v ?? 0)} km';
    final last = p.lastRide;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (statsOn || scoreOn) ...[
        ProfileMilesV362(key: const Key('pf_public_ride_stats'), cells: [
          // v3.62 QA6: no "0 h in the saddle" when the gateway left the hours out (stats from part of the rides only).
          if (statsOn && p.ridingHours != null) ('${p.ridingHours!.round()} h', 'in the saddle'),
          if (statsOn && p.longestTripKm != null) (km(p.longestTripKm), 'longest ride'),
          if (statsOn && p.avgTripKm != null) (km(p.avgTripKm), 'average ride'),
          if (scoreOn) (p.score == null ? '-' : '${p.score}', 'rider score'),
        ]),
        if (statsOn && (p.monthly ?? const []).isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          Semantics(header: true, child: Text('Monthly distance', style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: Space.s8),
          ProfileMonthBarsV362(key: const Key('pf_public_months'), months: [for (final m in p.monthly!) (m.month, m.km)]),
        ],
        const SizedBox(height: Space.s12),
      ],
      if (!statsOn) ...[_lockedV362(p, 'Ride stats', const Key('pf_public_stats_hidden')), const SizedBox(height: Space.s12)],
      if (lastOn && last != null) ...[
        OsRow(
          key: const Key('pf_public_last_ride'),
          icon: Icons.history_rounded,
          title: 'Last ride · ${km(last.km)}',
          sub: profileTileDate(last.endedAt),
        ),
        const SizedBox(height: Space.s8),
      ],
      if (!ridesOn)
        _lockedV362(p, 'Rides', const Key('pf_public_rides_hidden'))
      else ...[
        if ((p.rides ?? const []).isNotEmpty) ...[
          Semantics(header: true, child: Text('Recent rides', style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: Space.s8),
          ProfileTileGridV362(key: const Key('pf_public_recent'), children: [
            for (final r in p.rides!) ProfileRideTileV362(title: r.name.isNotEmpty ? r.name : 'Ride', km: r.km, date: profileTileDate(r.endedAt)),
          ]),
          const SizedBox(height: Space.s12),
        ],
        Semantics(header: true, child: Text('Rides together · $_togetherCount', style: AppText.label.copyWith(fontWeight: FontWeight.w700))),
        const SizedBox(height: Space.s8),
        if (list == null)
          const SkeletonRows(count: 2)
        else if (list.isEmpty)
          ProfileNoteV362(text: 'No rides together yet. Start one and invite ${p.username}.')
        else
          ProfileTileGridV362(key: const Key('rides_together'), children: [
            for (final r in list)
              ProfileRideTileV362(
                title: (r['name']?.toString() ?? '').isNotEmpty ? r['name'].toString() : ((r['to']?.toString() ?? '').isNotEmpty ? r['to'].toString() : 'Ride'),
                km: r['myKm'] is num ? (r['myKm'] as num).toDouble() : 0,
                date: profileTileDate(r['endedAt'] is num ? (r['endedAt'] as num).toInt() : 0),
              ),
          ]),
      ],
    ]);
  }

  /// Garage tab (a friends item): their bike (model and engine size; never the number plate).
  Widget _publicGarageV362(BuildContext context, RiderProfile p) {
    if (p.relation != 'FRIENDS') return _lockedV362(p, 'Garage', const Key('pf_public_garage_locked'));
    if (!p.shows(FriendItem.garage, hasData: p.garage != null)) return _lockedV362(p, 'Garage', const Key('pf_public_garage_locked'));
    final bikes = p.garage ?? const <({String model, int cc})>[];
    if (bikes.isEmpty) return ProfileNoteV362(key: const Key('pf_public_garage_empty'), text: '${p.username} has not added a bike yet.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final b in bikes)
        OsRow(key: const Key('pf_public_garage'), icon: Icons.two_wheeler_rounded, title: b.model, sub: b.cc > 0 ? '${b.cc} cc' : null),
    ]);
  }
}
