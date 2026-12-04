part of 'trip_page_screen.dart';

// v3.62 wave 3 trip page (design canvas "CoRoute v3.62 Redesign", boards Trips_Page, Trips_RSVP, Trips_HostMenu,
// Trips_Cancelled, Trips_Dark). The same State, the same actions and the same checks as the v3.64 page, in the new
// layout. Shown only with `redesignV362` on. Points lines from the boards are not drawn: the gateway sends no point
// values for trips.

extension _TripPageV362 on _TripPageScreenState {
  Future<void> _v362Rsvp(TripSummary s, TripDetail? d) async {
    final c = await TripRsvpSheet.show(context, s, prefs: d?.prefs);
    if (c == null || !mounted) return;
    await _run(
      (x) => x.rsvp(s.tripId, c.rsvp),
      ok: switch (c) {
        RsvpChoice.countMeIn => 'You are going. We will remind you the evening before and 1 hour before.',
        RsvpChoice.weatherPlaysNice => 'Saved as maybe. We ask again the evening before.',
        RsvpChoice.notThisTime => '${s.hostFirstName.isEmpty ? 'The host' : s.hostFirstName} was told.',
      },
    );
  }

  Future<void> _v362HostTools(TripSummary s, TripDetail? d) async {
    final pick = await TripHostToolsSheet.show(context, [
      ('rename', 'Rename', false),
      ('meet', 'Meeting point', false),
      if (d != null && s.status == TripStatus.planned) ('route', 'Edit route', false),
      ('time', 'Change time', false),
      ('message', 'Message riders', false),
      if (s.myRole == TripRole.host) ('cohost', 'Make co-host', false),
      if (s.joinCode.isNotEmpty) ('share', 'Share invite link', false),
      if (s.scheduledAt != null && d != null) ('calendar', 'Send to a calendar app', false),
      if (s.scheduledAt != null && s.counts.going == 0 && s.counts.invited == 0) ('draft', 'Remove the date', false),
      ('cancel', 'Cancel trip', true),
    ]);
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'rename':
        await _rename(s);
      case 'meet':
        await _meetingPoint(s, d?.meetingPoint ?? '');
      case 'route':
        if (d != null) await _editRoute(d);
      case 'time':
        await _changeTime(s);
      case 'message':
        await _message(s);
      case 'cohost':
        if (d != null) await _cohost(d);
      case 'share':
        await shareTripInvite(context, s);
      case 'calendar':
        if (d != null) await _calendar(d);
      case 'draft':
        await _run((x) => x.changeTime(s.tripId, null), ok: 'Saved as a draft.');
      case 'cancel':
        await _cancel(s);
    }
  }

  Widget _v362Line(IconData icon, String label, String value, {Widget? action}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: AppTheme.accentText),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: AppText.caption),
              Text(value, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
          ?action,
        ]),
      );

  /// v3.62 audit: "My trips" goes back to the My trips already open under this page instead of stacking a second
  /// one (pushReplacement did); with none open, it opens My trips on top.
  void _v362ToMyTrips() {
    final nav = Navigator.of(context);
    if (_v362MyTripsOpen(nav)) {
      // Never pops the first route, even if the look-up were wrong.
      nav.popUntil((r) => r.settings.name == '/my-trips' || r.isFirst);
    } else {
      nav.push(MaterialPageRoute<void>(builder: (_) => const MyTripsScreen(), settings: const RouteSettings(name: '/my-trips')));
    }
  }

  /// True when a My trips page of [nav] (routes kept alive under this one) is in the stack. Navigator has no public
  /// route list, so this looks for the screen in [nav]'s element tree; a nested navigator's copy does not count.
  static bool _v362MyTripsOpen(NavigatorState nav) {
    var found = false;
    void visit(Element e) {
      if (found) return;
      if (e.widget is MyTripsScreen && e.findAncestorStateOfType<NavigatorState>() == nav) {
        found = true;
        return;
      }
      e.visitChildElements(visit);
    }

    nav.context.visitChildElements(visit);
    return found;
  }

  /// Trips_Cancelled: who cancelled, the chat is read only, the calendar entry is gone.
  Widget _v362Cancelled(TripSummary s, TripDetail? d) => DsCard(
        key: const Key('trip_v362_cancelled'),
        warning: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.status == TripStatus.cancelled ? 'Cancelled' : 'Not started', style: AppText.overline.copyWith(color: AppTheme.warnText)),
          Text(
            s.status == TripStatus.cancelled ? '${s.hostFirstName.isEmpty ? 'The host' : s.hostFirstName} cancelled this trip' : 'Nobody started this ride',
            style: AppText.title.copyWith(fontWeight: FontWeight.w800),
          ),
          if (d != null && d.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(d.note, style: AppText.body)),
          const SizedBox(height: 8),
          if (s.status == TripStatus.cancelled) Text('Your calendar entry was removed.', style: AppText.label),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('trip_v362_my_trips'),
                onPressed: _v362ToMyTrips,
                style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('My trips'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: DsButton(key: const Key('trip_v362_plan'), label: 'Plan a trip', height: 48, onPressed: () => RideKindPickerScreen.open(context))),
          ]),
        ]),
      );

  Widget buildV362(BuildContext context, TripPlansService svc, TripDetail? d, TripSummary s) {
    final now = DateTime.now();
    final acts = TripPlanRules.actionsFor(s, now);
    final host = s.isHostish;
    final declutter = context.featureOn('declutterMerge');
    final myUserId = context.read<AuthService>().currentUserId ?? '';
    final over = s.status == TripStatus.cancelled || s.status == TripStatus.notStarted;
    final tminus = tripTMinus(s, now);
    final c = s.counts;
    final meet = (d?.meetingPoint ?? '').isNotEmpty ? d!.meetingPoint : s.meetingPointName;
    final route = [
      if (s.startName.isNotEmpty && s.destinationName.isNotEmpty) '${s.startName} to ${s.destinationName}${s.roundTrip ? ' and back' : ''}' else if (s.destinationName.isNotEmpty) s.destinationName,
      if (s.distanceKm > 0) '${s.distanceKm.round()} km',
    ].join(' · ');
    return Scaffold(
      key: const Key('trip_page_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Row(children: [
                // v3.62 polish: the shared round back button of the design kit.
                const DsBackButton(key: Key('trip_v362_back')),
                const Spacer(),
                if (s.joinCode.isNotEmpty && !over)
                  IconButton(key: const Key('trip_v362_share'), tooltip: 'Share invite link', onPressed: () => shareTripInvite(context, s), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.ios_share_rounded)),
                if (host && acts.isNotEmpty)
                  IconButton(key: const Key('trip_v362_host_tools'), tooltip: 'More options', onPressed: () => _v362HostTools(s, d), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.more_vert_rounded)),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
                  Text([tripWhenTag(s, now), s.rideKind.chip, host ? 'You host' : 'Host ${s.hostFirstName.isEmpty ? 'a rider' : s.hostFirstName}'].join(' · '),
                      style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                  Semantics(header: true, child: Text(s.name, key: const Key('trip_v362_name'), style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
                  if (tminus != null) Text(tminus, key: const Key('trip_v362_tminus'), style: AppText.label),
                  const SizedBox(height: 12),
                  PendingChangesNote(prefix: '/trips/${s.tripId}'),
                  if (over) ...[_v362Cancelled(s, d), const SizedBox(height: 12)],
                  if (TripPlanRules.timePassed(s, now)) ...[_timePassedCard(s), const SizedBox(height: 12)],
                  DsCard(
                    key: const Key('trip_v362_plan_card'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _v362Line(Icons.event_rounded, 'When', s.scheduledAt == null ? 'No date yet' : TripPlanRules.whenLabel(s.scheduledAt),
                          action: host && !over && s.status == TripStatus.planned
                              ? TextButton(key: const Key('trip_set_date'), onPressed: _busy ? null : () => _changeTime(s), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: Text(s.scheduledAt == null ? 'Set' : 'Change'))
                              : null),
                      if (meet.isNotEmpty) _v362Line(Icons.place_outlined, 'Meet at', meet),
                      if (route.isNotEmpty)
                        _v362Line(Icons.route_rounded, 'Route', route,
                            action: host && d != null && s.status == TripStatus.planned
                                ? TextButton(key: const Key('trip_v362_route'), onPressed: _busy ? null : () => _editRoute(d), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Route'))
                                : null),
                      if (d != null && d.speedLimitKmh > 0) _v362Line(Icons.speed_rounded, 'Group speed limit', 'Up to ${d.speedLimitKmh} km/h'),
                      if (d != null && d.note.isNotEmpty && !over) _v362Line(Icons.notes_rounded, 'Word to the pack', d.note),
                    ]),
                  ),
                  if (!over) ...[
                    const SizedBox(height: 12),
                    HtCard(
                      key: const Key('trip_v362_pack'),
                      title: htT('v362.trips.pack.title'),
                      sub: s.riderLimit > 0 ? 'limit ${s.riderLimit}' : null,
                      trailing: host && acts.contains(TripAction.invite)
                          ? TextButton(key: const Key('trip_invite'), onPressed: () => TripInviteSheet.show(context, s), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Invite'))
                          : null,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Expanded(child: HtStat(value: '${c.going}', label: 'Going')),
                          Expanded(child: HtStat(value: '${c.maybe}', label: 'Maybe')),
                          Expanded(child: HtStat(value: '${c.invited}', label: 'Invited')),
                        ]),
                        // v3.62 wave 4: Invite_Status ("Who's riding").
                        if (d != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              key: const Key('trip_v362_whos_riding'),
                              onPressed: () => InviteStatusScreen.open(context, s.tripId),
                              // v3.62 polish: shared left-aligned style, lines up with the text above.
                              style: dsLeadingTextButtonStyle(),
                              child: const Text("Who's riding"),
                            ),
                          ),
                      ]),
                    ),
                  ],
                  if (acts.contains(TripAction.rsvp)) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('trip_v362_cant_go'),
                          onPressed: _busy ? null : () => _run((x) => x.rsvp(s.tripId, TripRsvp.declined)),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                          child: const Text("Can't go"),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DsButton(
                          key: const Key('trip_v362_rsvp'),
                          label: switch (RsvpChoice.of(s.myRsvp)) { null => 'Are you in?', final c => c.label },
                          height: 48,
                          onPressed: _busy ? null : () => _v362Rsvp(s, d),
                        ),
                      ),
                    ]),
                  ],
                  // v3.62 polish: the pack card above already has the limit and counts.
                  if (!over && (c.declined > 0 || (d?.riders ?? const <TripRider>[]).any((x) => x.rsvp == TripRsvp.going || x.rsvp == TripRsvp.maybe || x.rsvp == TripRsvp.invited)))
                    ...[const SizedBox(height: 12), _ridersCard(s, d, packShown: true)],
                  if (s.chatAccess != TripChatAccess.none) ...[const SizedBox(height: 12), _chatRow(s)],
                  if (!over) ...[
                    const SizedBox(height: 12),
                    if (host && d != null && s.status == TripStatus.planned)
                      TripReadinessCard(
                        detail: d,
                        onEdit: () => declutter ? PreRideChecklistScreen.open(context, tripId: s.tripId, userKey: myUserId) : TripChecklistEditScreen.open(context, s.tripId),
                      )
                    else if (d != null && d.checklist.isNotEmpty && s.imIn)
                      ChecklistProgressCard(
                        key: const Key('trip_my_checklist'),
                        readiness: d.myReadiness,
                        onTap: () => declutter ? PreRideChecklistScreen.open(context, tripId: s.tripId, userKey: myUserId) : TripChecklistScreen.open(context, s.tripId),
                      ),
                  ],
                  if (s.imIn && s.status == TripStatus.planned && d != null) ...[const SizedBox(height: 12), TripCalendarRow(trip: s, onShareIcs: () => _calendar(d))],
                  if (s.status == TripStatus.planned && s.imIn && s.rideKind.asksStart && (d?.headingOpen(now) ?? acts.contains(TripAction.heading))) ...[const SizedBox(height: 12), _headingCard(s, svc)],
                  if (!host && d != null && acts.contains(TripAction.reminders)) ...[const SizedBox(height: 12), _remindersCard(d)],
                  if (!host && (acts.contains(TripAction.late) || acts.contains(TripAction.leave))) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      if (acts.contains(TripAction.late))
                        Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _late(s), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Running late'))),
                      if (acts.contains(TripAction.late) && acts.contains(TripAction.leave)) const SizedBox(width: 8),
                      if (acts.contains(TripAction.leave))
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _busy ? null : () => _leave(s),
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: StatusColors.critical),
                            child: const Text('Leave trip'),
                          ),
                        ),
                    ]),
                  ],
                ]),
              ),
            ),
            _bottomBar(s, acts, d),
          ]),
        ),
      ),
    );
  }
}
