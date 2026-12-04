part of 'trip_planner_screen.dart';

// v3.62 wave 3 trip creation (design canvas "CoRoute v3.62 Redesign", boards Trip_OnePage, Trip_KindOptions,
// Trip_WhereOptions, Trip_WhenOptions, Trip_WhoOptions, Trip_MoreOptions, Trip_RideAloneNow; route editing is
// Trips_Route). Only the layout is new: every field still comes from the same State and is sent by the same
// `_review` → `_launch` → `_create` (or `_saveEdit`) path, with the same checks (name, destination, meeting point,
// phone compatibility, bike details, the pre-ride checklist). Shown only with `redesignV362` on.

extension _TripPlannerV362 on _TripPlannerScreenState {
  static const List<RideKind> _chipKinds = [RideKind.together, RideKind.meetup, RideKind.destination, RideKind.commute];

  String _kindChip(RideKind k) => switch (k) {
        RideKind.together => 'Group ride',
        RideKind.meetup => 'Meet up',
        RideKind.destination => 'Meet there',
        RideKind.commute => 'Commute',
        RideKind.long => 'Long trip',
      };

  /// The kind picked on the page. The daily commute has its own screen (saved places), so it opens that.
  void _v362SetKind(RideKind k) {
    if (k == RideKind.commute) {
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(settings: const RouteSettings(name: '/ride/commute'), builder: (_) => commuteScreenFor(context)));
      return;
    }
    // ignore: invalid_use_of_protected_member
    setState(() {
      _v362Kind = k;
      _gather = k.gathers;
      if (!k.hasStops) _stops.clear();
    });
    if (k.asksStart && _start == null) _useCurrentLocationAsStart();
    _scheduleRouteRefresh();
  }

  void _v362MoveStop(int i, int delta) {
    final j = i + delta;
    if (j < 0 || j >= _stops.length) return;
    // ignore: invalid_use_of_protected_member
    setState(() {
      final s = _stops.removeAt(i);
      _stops.insert(j, s);
    });
    _scheduleRouteRefresh();
  }

  Future<void> _v362Kinds() async {
    final k = await Navigator.of(context).push<RideKind>(MaterialPageRoute(builder: (_) => TripKindOptionsScreen(initial: _kind)));
    if (k != null && mounted) _v362SetKind(k);
  }

  Future<void> _v362More() async {
    final limit = await showAppSheet<int>(context, isScrollControlled: true, builder: (_) => _MoreOptionsSheet(speedLimit: _speedLimit, long: _kind == RideKind.long));
    // ignore: invalid_use_of_protected_member
    if (limit != null && mounted) setState(() => _speedLimit = limit);
  }

  /// "Throttle up": the same review and launch as the v3.64 planner.
  Future<void> _v362Go({bool now = false}) async {
    if (now) {
      // ignore: invalid_use_of_protected_member
      setState(() {
        _startNow = true;
        _scheduledAt = null;
      });
    }
    await _review();
  }

  Widget _v362Overlay() => _loadingMessage == null
      ? const SizedBox.shrink()
      : Positioned.fill(
          child: AbsorbPointer(
            child: ColoredBox(
              color: Colors.black54,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    const SizedBox(width: 14),
                    Flexible(child: Text(_loadingMessage!, style: AppText.body)),
                  ]),
                ),
              ),
            ),
          ),
        );

  Widget _v362Section(int n, String title, String sub, List<Widget> children, {Key? key}) => DsCard(
        key: key,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 14, backgroundColor: AppTheme.tint, child: Text('$n', style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w800))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                Text(sub, style: AppText.caption),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          ...children,
        ]),
      );

  Widget _v362PlaceRow({required Key key, required String label, required String? name, required String empty, required VoidCallback onTap, List<Widget> actions = const []}) => MergeSemantics(
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: Radii.mdAll,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: AppText.caption),
                  Text(name == null || name.isEmpty ? empty : name, style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: name == null ? AppTheme.text2 : AppTheme.text)),
                ]),
              ),
              ...actions,
              if (actions.isEmpty) Text('Change', style: AppText.label.copyWith(color: AppTheme.accentText)),
            ]),
          ),
        ),
      );

  List<Widget> _v362Where() {
    final r = _route;
    return [
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('${formatDistance(r.distanceM)} · ${formatDuration(Duration(seconds: r.durationS))}', key: const Key('v362_route_summary'), style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
        ),
      if (_kind.asksStart)
        _v362PlaceRow(key: const Key('v362_start'), label: _kind.gathers ? 'Meeting point' : 'Start', name: _start?.name, empty: _kind.gathers ? 'Pick the meeting point' : 'Finding your location', onTap: _pickStart),
      for (var i = 0; i < _stops.length; i++)
        _v362PlaceRow(
          key: Key('v362_stop_$i'),
          label: 'Stop ${i + 1}',
          name: _stops[i].name,
          empty: 'Stop ${i + 1}',
          onTap: () => _editStop(i),
          actions: [
            if (i > 0) IconButton(key: Key('v362_stop_up_$i'), tooltip: 'Move up', onPressed: () => _v362MoveStop(i, -1), icon: const Icon(Icons.arrow_upward_rounded)),
            if (i < _stops.length - 1) IconButton(key: Key('v362_stop_down_$i'), tooltip: 'Move down', onPressed: () => _v362MoveStop(i, 1), icon: const Icon(Icons.arrow_downward_rounded)),
            IconButton(key: Key('v362_stop_remove_$i'), tooltip: 'Remove from the route', onPressed: () => _removeStop(i), icon: const Icon(Icons.close_rounded)),
          ],
        ),
      _v362PlaceRow(key: const Key('v362_destination'), label: 'Destination', name: _destination?.name, empty: 'Pick a destination', onTap: () => _pickDestination()),
      if (_kind.hasStops) ...[
        if (_stops.length < _TripPlannerScreenState._maxStops)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('v362_add_stop'),
              onPressed: _addStop,
              // v3.62 polish: shared left-aligned style, lines up with the text above.
              style: dsLeadingTextButtonStyle(),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(htT('v362.trip.addStop')),
            ),
          ),
        SwitchListTile(
          key: const Key('v362_round_trip'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Round trip'),
          value: _roundTrip,
          onChanged: (v) {
            // ignore: invalid_use_of_protected_member
            setState(() => _roundTrip = v);
            _scheduleRouteRefresh();
          },
        ),
      ],
    ];
  }

  List<Widget> _v362When() {
    final at = _scheduledAt;
    return [
      HtChoices<bool>(
        values: const [true, false],
        selected: {_startNow},
        label: (v) => v ? 'Now' : 'Later',
        keyOf: (v) => v ? 'v362_when_now' : 'v362_when_later',
        semanticsLabel: 'When',
        onChanged: (v) {
          // ignore: invalid_use_of_protected_member
          setState(() {
            _startNow = v;
            if (v) _scheduledAt = null;
          });
        },
      ),
      if (!_startNow) ...[
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Text(
              at == null
                  ? 'Optional. Without a date it is saved as a draft. Nothing starts until you tap Start ride.'
                  : 'Planned for ${RideLifecycle.whenLabel(at, DateTime.now())}. Nothing starts until you tap Start ride.',
              style: AppText.caption.copyWith(color: AppTheme.text2),
            ),
          ),
          TextButton(
            key: const Key('v362_pick_time'),
            onPressed: _pickStartTime,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(at == null ? 'Pick a day' : 'Change'),
          ),
          if (at != null)
            IconButton(
              tooltip: 'Clear the time',
              // ignore: invalid_use_of_protected_member
              onPressed: () => setState(() => _scheduledAt = null),
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
        ]),
      ],
    ];
  }

  List<Widget> _v362Who() {
    final crews = context.watch<CrewsService?>()?.crews ?? const <CrewSummary>[];
    return [
      HtChoices<bool>(
        values: const [true, false],
        selected: {_v362Alone},
        label: (v) => v ? 'Lone wolf · Just me' : 'Pack ride · With friends',
        keyOf: (v) => v ? 'v362_who_alone' : 'v362_who_pack',
        semanticsLabel: 'Who',
        onChanged: (v) {
          // ignore: invalid_use_of_protected_member
          setState(() {
            _v362Alone = v;
            if (v) _v362CrewId = null;
          });
        },
      ),
      if (!_v362Alone && crews.isNotEmpty && _kind.invitesRiders) ...[
        const SizedBox(height: 10),
        Text(htT('v362.trip.stamp.title'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
        Text(htT('v362.trip.stamp.sub'), style: AppText.caption),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final c in crews.take(8))
              Semantics(
                button: true,
                selected: _v362CrewId == c.crewId,
                label: '${c.name}${_v362CrewId == c.crewId ? ', selected' : ''}',
                excludeSemantics: true,
                onTap: () => _v362PickCrew(c.crewId),
                child: InkWell(
                  key: Key('v362_stamp_${c.crewId}'),
                  onTap: () => _v362PickCrew(c.crewId),
                  borderRadius: BorderRadius.circular(40),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Container(
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: _v362CrewId == c.crewId ? AppTheme.accentText : Colors.transparent, width: 3)),
                      child: ClubStamp(name: c.name, size: 64, tilt: 0),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ],
    ];
  }

  void _v362PickCrew(String id) {
    // ignore: invalid_use_of_protected_member
    setState(() => _v362CrewId = _v362CrewId == id ? null : id);
  }

  Widget buildV362(BuildContext context) {
    if (_editing) return _v362EditRoute();
    if (widget.loneWolfNow && _v362Alone) return _v362AloneNow();
    final crewName = _v362CrewId == null ? null : (context.read<CrewsService?>()?.crews.where((c) => c.crewId == _v362CrewId).firstOrNull?.name);
    return Scaffold(
      key: const Key('trip_v362'),
      backgroundColor: AppTheme.bg,
      body: Stack(children: [
        SafeArea(
          child: ContentWidth(
            maxWidth: 680,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                DsScreenHeader(title: htT('v362.trip.title'), subtitle: htT('v362.trip.sub'), onBack: () => Navigator.of(context).maybePop()),
                const SizedBox(height: 12),
                _v362Section(1, htT('v362.trip.kind.title'), 'Ride kind', key: const Key('v362_kind_section'), [
                  HtChoices<RideKind>(
                    values: _chipKinds,
                    selected: {_kind},
                    label: _kindChip,
                    keyOf: (k) => 'v362_kind_${k.wire}',
                    semanticsLabel: 'Ride kind',
                    onChanged: _v362SetKind,
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    // v3.62 polish: shared left-aligned style, lines up with the text above.
                    child: TextButton(key: const Key('v362_kind_all'), onPressed: _v362Kinds, style: dsLeadingTextButtonStyle(), child: const Text('See all')),
                  ),
                  Text(_kind.subtitle, style: AppText.caption),
                  const SizedBox(height: 10),
                  TextField(
                    key: _nameFieldKey,
                    controller: _name,
                    focusNode: _nameFocus,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      // ignore: invalid_use_of_protected_member
                      if (_nameError != null) setState(() => _nameError = null);
                    },
                    decoration: InputDecoration(labelText: 'Trip name', hintText: 'For example: Sunday ride to Srisailam', errorText: _nameError),
                  ),
                ]),
                const SizedBox(height: 12),
                _v362Section(2, htT('v362.trip.where.title'), 'Start, stops and destination', key: const Key('v362_where_section'), _v362Where()),
                const SizedBox(height: 12),
                _v362Section(3, htT('v362.trip.when.title'), 'When', key: const Key('v362_when_section'), _v362When()),
                const SizedBox(height: 12),
                _v362Section(4, htT('v362.trip.who.title'), 'Who rides with you', key: const Key('v362_who_section'), _v362Who()),
                const SizedBox(height: 12),
                DsCard(
                  key: const Key('v362_more'),
                  onTap: _v362More,
                  semanticsLabel: 'More options. Group speed limit and the pre-ride checklist',
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('More options', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        Text(_speedLimit > 0 ? 'Group speed limit: up to $_speedLimit km/h · checklist' : 'Group speed limit and the pre-ride checklist', style: AppText.caption),
                      ]),
                    ),
                    Icon(Icons.chevron_right_rounded, color: AppTheme.text2),
                  ]),
                ),
                const HtSafetyLine(htEveryRideSafety),
                DsCard(
                  tinted: true,
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    [
                      if (_start != null && _destination != null) '${_start!.name} to ${_destination!.name}' else if (_destination != null) _destination!.name,
                      ?crewName,
                      if (!_startNow && _scheduledAt != null) RideLifecycle.whenLabel(_scheduledAt!, DateTime.now()),
                      if (_stops.isNotEmpty) '${_stops.length} ${_stops.length == 1 ? 'stop' : 'stops'}',
                      if (_roundTrip && _kind.hasStops) 'round trip',
                    ].join(' · ').ifEmpty('Pick where the road goes'),
                    key: const Key('v362_summary'),
                    style: AppText.label.copyWith(color: AppTheme.text),
                  ),
                ),
                const SizedBox(height: 12),
                DsButton(
                  key: const Key('v362_throttle_up'),
                  label: _startNow ? 'Throttle up · Start ride' : 'Throttle up · Create trip',
                  icon: Icons.two_wheeler_rounded,
                  loading: _launching,
                  onPressed: _launching ? null : () => _v362Go(),
                ),
              ],
            ),
          ),
        ),
        _v362Overlay(),
      ]),
    );
  }

  /// Trip_RideAloneNow: "Lone wolf, right now". Where to is optional; the same checks as every ride start.
  Widget _v362AloneNow() => Scaffold(
        key: const Key('trip_v362_alone'),
        backgroundColor: AppTheme.bg,
        body: Stack(children: [
          SafeArea(
            child: ContentWidth(
              maxWidth: 680,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                DsScreenHeader(title: htT('v362.trip.alone.title'), subtitle: htT('v362.trip.alone.sub'), onBack: () => Navigator.of(context).maybePop()),
                const SizedBox(height: 16),
                _v362PlaceRow(key: const Key('v362_destination'), label: 'Where to today? (optional)', name: _destination?.name, empty: 'Just ride', onTap: () => _pickDestination()),
                if (_destination != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('v362_just_ride'),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () {
                        // ignore: invalid_use_of_protected_member
                        setState(() => _destination = null);
                        _scheduleRouteRefresh();
                      },
                      child: const Text('Just ride'),
                    ),
                  ),
                const HtSafetyLine(htEveryRideSafety),
                const SizedBox(height: 8),
                DsButton(key: const Key('v362_alone_go'), label: 'Throttle up · Start ride', icon: Icons.two_wheeler_rounded, loading: _launching, onPressed: _launching ? null : () => _v362Go(now: true)),
                const SizedBox(height: 8),
                Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                  TextButton(
                    key: const Key('v362_alone_friends'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    // ignore: invalid_use_of_protected_member
                    onPressed: () => setState(() => _v362Alone = false),
                    child: const Text('Bring friends instead'),
                  ),
                  TextButton(
                    key: const Key('v362_alone_later'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    // ignore: invalid_use_of_protected_member
                    onPressed: () => setState(() {
                      _v362Alone = false;
                      _startNow = false;
                    }),
                    child: const Text('Plan for later'),
                  ),
                ]),
              ]),
            ),
          ),
          _v362Overlay(),
        ]),
      );

  /// Trips_Route: the saved route, stops in order with arrows, round trip, then "Save route" (the same PATCH).
  Widget _v362EditRoute() {
    final r = _route;
    return Scaffold(
      key: const Key('trip_v362_route'),
      backgroundColor: AppTheme.bg,
      body: Stack(children: [
        SafeArea(
          child: ContentWidth(
            maxWidth: 680,
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              DsScreenHeader(
                title: htT('v362.trips.route.title'),
                subtitle: r == null ? 'Route' : '${formatDistance(r.distanceM)} · ${formatDuration(Duration(seconds: r.durationS))} · ${_stops.length} ${_stops.length == 1 ? 'stop' : 'stops'}',
                onBack: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(height: 12),
              DsCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _v362Where())),
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('${_stops.length} of ${_TripPlannerScreenState._maxStops}. A trip has up to ${_TripPlannerScreenState._maxStops} stops.', style: AppText.caption)),
              const SizedBox(height: 16),
              DsButton(key: const Key('v362_save_route'), label: 'Save route', loading: _launching, onPressed: _launching ? null : _saveEdit),
            ]),
          ),
        ),
        _v362Overlay(),
      ]),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Trip_MoreOptions (the parts the planner sends today): the group speed limit, and the pre-ride checklist screen.
/// Returns the speed limit picked (0 = no limit).
class _MoreOptionsSheet extends StatefulWidget {
  const _MoreOptionsSheet({required this.speedLimit, required this.long});
  final int speedLimit;
  final bool long;
  @override
  State<_MoreOptionsSheet> createState() => _MoreOptionsSheetState();
}

class _MoreOptionsSheetState extends State<_MoreOptionsSheet> {
  late int _limit = widget.speedLimit;
  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppSheetHeader(title: htT('v362.trip.more.title'), subtitle: 'More options · all optional'),
            Text(htT('v362.trip.more.speed'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            HtChoices<int>(
              values: const [0, 60, 80, 100],
              selected: {_limit},
              label: (v) => v == 0 ? 'No limit' : '$v km/h',
              keyOf: (v) => 'v362_speed_$v',
              semanticsLabel: 'Group speed limit',
              onChanged: (v) => setState(() => _limit = v),
            ),
            if (_limit > 0) Text('Riders see "Up to $_limit km/h" on the trip page.', style: AppText.caption),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('v362_more_checklist'),
              onPressed: () => PreRideChecklistScreen.open(context),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.checklist_rounded),
              label: Text(widget.long ? 'Long-tour checklist' : 'Pre-ride checklist'),
            ),
            const SizedBox(height: 12),
            DsButton(key: const Key('v362_more_done'), label: 'Done', onPressed: () => Navigator.pop(context, _limit)),
          ]),
        ),
      );
}

/// Trip_KindOptions: every ride kind with what it means; "Lock it in" returns the one picked.
class TripKindOptionsScreen extends StatefulWidget {
  const TripKindOptionsScreen({super.key, required this.initial});
  final RideKind initial;
  @override
  State<TripKindOptionsScreen> createState() => _TripKindOptionsScreenState();
}

class _TripKindOptionsScreenState extends State<TripKindOptionsScreen> {
  late RideKind _k = widget.initial;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: ContentWidth(
            maxWidth: 680,
            child: Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                  DsScreenHeader(title: htT('v362.trip.kind.title'), subtitle: 'Pick a ride kind. You can change it later.', onBack: () => Navigator.of(context).maybePop()),
                  const SizedBox(height: 12),
                  for (final k in RideKindPolicy.pickerOrder) ...[
                    DsCard(
                      key: Key('v362_kind_option_${k.wire}'),
                      onTap: () => setState(() => _k = k),
                      semanticsLabel: '${k.label}. ${k.subtitle}${_k == k ? ', selected' : ''}',
                      borderColor: _k == k ? AppTheme.accentText : null,
                      child: Row(children: [
                        Icon(_k == k ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: AppTheme.accentText),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(k.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                            Text(k.subtitle, style: AppText.caption),
                          ]),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                  ],
                  const HtSafetyLine(htEveryRideSafety),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: DsButton(key: const Key('v362_kind_lock'), label: 'Lock it in · Use ${_k.label}', onPressed: () => Navigator.pop(context, _k)),
              ),
            ]),
          ),
        ),
      );
}
