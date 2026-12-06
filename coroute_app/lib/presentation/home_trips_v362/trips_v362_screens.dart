import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/ride/ride_kind.dart';
import '../../domain/trips/trip_plan.dart';
import '../../domain/trips/trips_v362.dart';
import '../commute/commute_screen.dart';
import '../trips/trip_page_screen.dart';
import '../trips/trip_widgets.dart';
import 'ht_widgets_v362.dart';

/// v3.62 wave 3 My trips building blocks (boards Trips_List, Trips_RSVP, Trips_HostMenu, Trip_Created). Shown only with
/// `redesignV362` on; every action calls the existing [TripPlansService] method.

/// The daily commute screen. The v3.57.7 [CommuteScreen] branches its own build on `redesignV362` (Trips_Commute).
Widget commuteScreenFor(BuildContext context) => const CommuteScreen();

/// A trip in the v3.62 list: the date block, "Tomorrow · Group ride · You host", the name, time · km · going · maybe,
/// and the chat badge.
class TripCardV362 extends StatelessWidget {
  const TripCardV362({super.key, required this.trip, required this.onTap, this.now});
  final TripSummary trip;
  final VoidCallback onTap;
  final DateTime? now;

  String get _part {
    if (trip.myRole == TripRole.host) return 'You host';
    if (trip.myRole == TripRole.cohost) return 'Co-host';
    final by = trip.hostFirstName.isEmpty ? 'a rider' : trip.hostFirstName;
    return switch (trip.myRsvp) {
      TripRsvp.going => 'Host $by · You are going',
      TripRsvp.maybe => 'Host $by · You said maybe',
      TripRsvp.declined => "Host $by · You can't go",
      _ => '$by invited you',
    };
  }

  @override
  Widget build(BuildContext context) {
    final n = now ?? DateTime.now();
    final tag = [tripWhenTag(trip, n), trip.rideKind.chip, _part].join(' · ');
    final at = trip.scheduledAt;
    final line = [
      if (at != null) TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(at)).format(context),
      if (trip.distanceKm > 0 && trip.rideKind.asksStart) '${trip.distanceKm.round()} km',
      '${trip.counts.going} going',
      if (trip.counts.maybe > 0) '${trip.counts.maybe} maybe',
    ].join(' · ');
    final badge = TripPlanRules.chatBadge(trip.chatUnread);
    return DsCard(
      key: Key('trip_card_${trip.tripId}'),
      onTap: onTap,
      semanticsLabel: '${trip.name}. $tag. $line${badge.isEmpty ? '' : '. ${trip.chatUnread} unread'}',
      padding: const EdgeInsets.all(14),
      borderColor: trip.status == TripStatus.live ? AppTheme.primary : null,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TripDateBlock(scheduledAt: at, accent: trip.isHostish),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tag, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
            Text(trip.name, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
            Text(line, style: AppText.label),
          ]),
        ),
        if (badge.isNotEmpty) TripChatBadge(label: badge),
      ]),
    );
  }
}

/// Trips_List "Sort the garage of plans": kind and my part. Returns the filter, or null when closed.
class TripsFilterSheet extends StatefulWidget {
  const TripsFilterSheet({super.key, required this.initial, required this.countFor});
  final TripsFilter initial;
  final int Function(TripsFilter f) countFor;

  static Future<TripsFilter?> show(BuildContext context, TripsFilter initial, int Function(TripsFilter f) countFor) =>
      showAppSheet<TripsFilter>(context, isScrollControlled: true, builder: (_) => TripsFilterSheet(initial: initial, countFor: countFor));

  @override
  State<TripsFilterSheet> createState() => _TripsFilterSheetState();
}

class _TripsFilterSheetState extends State<TripsFilterSheet> {
  late TripsFilter _f = widget.initial;
  @override
  Widget build(BuildContext context) {
    final n = widget.countFor(_f);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppSheetHeader(title: htT('v362.trips.filter.title'), subtitle: 'Filter and sort My trips'),
            Text('Ride kind', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            HtChoices<RideKind?>(
              values: const [null, ...RideKind.values],
              selected: {_f.kind},
              label: (k) => k == null ? 'All kinds' : k.chip,
              keyOf: (k) => 'trips_filter_kind_${k?.wire ?? 'all'}',
              semanticsLabel: 'Ride kind',
              onChanged: (k) => setState(() => _f = _f.copyWith(kind: k, clearKind: k == null)),
            ),
            const SizedBox(height: 12),
            Text('My part', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            HtChoices<TripPart>(
              values: TripPart.values,
              selected: {_f.part},
              label: (p) => p.label,
              keyOf: (p) => 'trips_filter_part_${p.name}',
              semanticsLabel: 'My part',
              onChanged: (p) => setState(() => _f = _f.copyWith(part: p)),
            ),
            const SizedBox(height: 16),
            // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
            FitRow(gap: 8, runGap: 8, children: [
              OutlinedButton(
                key: const Key('trips_filter_clear'),
                onPressed: () => setState(() => _f = TripsFilter.none),
                style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('Clear'),
              ),
              DsButton(key: const Key('trips_filter_show'), label: n == 1 ? 'Show 1 trip' : 'Show $n trips', onPressed: () => Navigator.pop(context, _f)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Trips_RSVP "Saddle up?": the three answers in the riding voice (sent as going / maybe / declined) and, when the trip
/// detail is loaded, the reminder switches (the trip's existing prefs). Returns the answer picked, or null.
class TripRsvpSheet extends StatefulWidget {
  const TripRsvpSheet({super.key, required this.trip, this.prefs});
  final TripSummary trip;
  final TripPrefs? prefs;

  static Future<RsvpChoice?> show(BuildContext context, TripSummary trip, {TripPrefs? prefs}) =>
      showAppSheet<RsvpChoice>(context, isScrollControlled: true, builder: (_) => TripRsvpSheet(trip: trip, prefs: prefs));

  @override
  State<TripRsvpSheet> createState() => _TripRsvpSheetState();
}

class _TripRsvpSheetState extends State<TripRsvpSheet> {
  late RsvpChoice _c = RsvpChoice.of(widget.trip.myRsvp) ?? RsvpChoice.countMeIn;
  late TripPrefs? _p = widget.prefs;

  Future<void> _setPrefs(TripPrefs p) async {
    setState(() => _p = p);
    final r = await context.read<TripPlansService>().setPrefs(widget.trip.tripId, p);
    if (mounted) await handleTripResult(context, r);
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.trip.hostFirstName.isEmpty ? 'the host' : widget.trip.hostFirstName;
    final p = _p;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppSheetHeader(title: htT('v362.trips.rsvp.title'), subtitle: 'Tell $host if you are riding.'),
            Semantics(
              label: 'Your answer',
              container: true,
              child: RadioGroup<RsvpChoice>(
                groupValue: _c,
                onChanged: (v) => setState(() => _c = v ?? _c),
                child: Column(children: [
                  for (final c in RsvpChoice.values)
                    RadioListTile<RsvpChoice>(
                      key: Key('rsvp_${c.name}'),
                      value: c,
                      contentPadding: EdgeInsets.zero,
                      title: Text(c.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      subtitle: Text(c.sub, style: AppText.caption),
                    ),
                ]),
              ),
            ),
            if (p != null && _c != RsvpChoice.notThisTime) ...[
              const Divider(),
              DsSwitchRow(label: 'Remind me the evening before', value: p.remindEve, onChanged: (v) => _setPrefs(p.copyWith(remindEve: v))),
              DsSwitchRow(label: 'Remind me 1 hour before', value: p.remind1h, divider: false, onChanged: (v) => _setPrefs(p.copyWith(remind1h: v))),
            ],
            const SizedBox(height: 12),
            DsButton(
              key: const Key('rsvp_save'),
              label: switch (_c) { RsvpChoice.countMeIn => "I'm going", RsvpChoice.weatherPlaysNice => 'Maybe', RsvpChoice.notThisTime => "Can't go" },
              onPressed: () => Navigator.pop(context, _c),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Trips_HostMenu "Host tools": a full-height list of the host's actions (48 dp rows). Returns the action key.
class TripHostToolsSheet extends StatelessWidget {
  const TripHostToolsSheet({super.key, required this.actions});

  /// (key, label, danger) in order.
  final List<(String, String, bool)> actions;

  static Future<String?> show(BuildContext context, List<(String, String, bool)> actions) =>
      showAppSheet<String>(context, isScrollControlled: true, builder: (_) => TripHostToolsSheet(actions: actions));

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const AppSheetHeader(title: 'Host tools', subtitle: 'You host'),
              for (final (key, label, danger) in actions)
                InkWell(
                  key: Key('host_tool_$key'),
                  onTap: () => Navigator.pop(context, key),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
                    child: Text(label, style: AppText.body.copyWith(color: danger ? AppTheme.sos : AppTheme.text, fontWeight: danger ? FontWeight.w700 : FontWeight.w500)),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// Trip_Created "It's on": the plan at a glance, the join code (copy), invite the pack, then the trip page.
class TripCreatedScreen extends StatelessWidget {
  const TripCreatedScreen({super.key, required this.tripId, required this.initial});
  final String tripId;
  final TripSummary initial;

  static Future<void> replace(BuildContext context, String tripId, {required TripSummary initial}) => Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => TripCreatedScreen(tripId: tripId, initial: initial), settings: RouteSettings(name: '/trip/$tripId/created')),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.watch<TripPlansService?>()?.summary(tripId) ?? initial;
    final at = t.scheduledAt;
    return Scaffold(
      key: const Key('trip_created_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            DsScreenHeader(title: 'Trip created', onBack: () => Navigator.of(context).maybePop(), backLabel: 'Close'),
            const SizedBox(height: 8),
            Semantics(header: true, child: Text(htT('v362.trip.created.title'), style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
            const SizedBox(height: 12),
            DsCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(t.rideKind.chip, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
                Text(t.name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
                if (t.startName.isNotEmpty || t.destinationName.isNotEmpty)
                  Text([if (t.startName.isNotEmpty) t.startName, if (t.destinationName.isNotEmpty) t.destinationName].join(' to ') + (t.roundTrip ? ', round trip' : ''), style: AppText.label),
                const SizedBox(height: 10),
                Text(at == null ? 'No date yet: saved as a draft.' : TripPlanRules.whenLabel(at), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
            if (t.joinCode.isNotEmpty) ...[
              const SizedBox(height: 12),
              DsCard(
                key: const Key('trip_created_code'),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Join code', style: AppText.caption),
                      Text(t.joinCode, style: AppText.headline.copyWith(fontWeight: FontWeight.w800, letterSpacing: 2)),
                    ]),
                  ),
                  OutlinedButton(
                    key: const Key('trip_created_copy'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: t.joinCode));
                      if (context.mounted) showAppToast(context, 'Code copied.');
                    },
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: const Text('Copy code'),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 12),
            if (t.joinCode.isNotEmpty)
              DsButton(key: const Key('trip_created_rally'), label: htT('v362.trip.created.rally'), icon: Icons.ios_share_rounded, onPressed: () => shareTripInvite(context, t)),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('trip_created_page'),
              onPressed: () => Navigator.of(context).pushReplacement(TripPageScreen.route(tripId)),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text('See trip page'),
            ),
          ]),
        ),
      ),
    );
  }
}
