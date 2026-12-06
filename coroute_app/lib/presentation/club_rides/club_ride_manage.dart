import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_rides_service.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/club_rides/club_ride_words.dart';
import '../../domain/road_cred/road_cred_levels.dart' show fmtThousands;
import '../feed/early_join_sheet.dart' show EarlyJoinManageRow; // v3.62 early join
import '../pillion_seats/host_pillions_screen.dart';
import '../social/user_avatar.dart';

// v3.62 club-hosted rides: the host's manage screen (canvas ClubRide_Manage): requests inbox (let in / not this time
// with a fixed line), waitlist (offer the seat), roster (lead / middle / sweeper, remove), message riders, edit and
// cancel with notice. The host never sees phone, e-mail or medical details of a rider; a declined rider never sees
// who decided.

class ClubRideManageScreen extends StatefulWidget {
  const ClubRideManageScreen({super.key, required this.crewId, required this.rideId, this.data, this.editFirst = false});
  final String crewId;
  final String rideId;
  final ClubRidePageData? data;

  /// Opens the edit / cancel sheet at once (the ride page's "Edit or cancel").
  final bool editFirst;

  static Future<void> open(BuildContext context, String crewId, String rideId, {ClubRidePageData? data, bool editFirst = false}) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ClubRideManageScreen(crewId: crewId, rideId: rideId, data: data, editFirst: editFirst),
          settings: RouteSettings(name: '/club-ride/$rideId/manage'),
        ),
      );

  @override
  State<ClubRideManageScreen> createState() => _ClubRideManageScreenState();
}

class _ClubRideManageScreenState extends State<ClubRideManageScreen> {
  ClubRideInbox? _inbox;
  String? _error;
  bool _busy = false;
  int _tab = 0;

  ClubRidesService get _svc => ClubRidesService.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _load();
      if (widget.editFirst && mounted) await _editOrCancel();
    });
  }

  Future<void> _load() async {
    try {
      final i = await _svc.inbox(widget.crewId, widget.rideId);
      if (!mounted) return;
      setState(() {
        _inbox = i;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.statusCode == 403 || e.statusCode == 404 ? 'Only the host and club admins can manage this ride.' : 'Could not load the requests. Try again.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not reach CoRoute. Try again.');
    }
  }

  void _say(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  Future<bool> _run(Future<ClubRideResult> Function() call, {String? done}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final r = await call();
    if (!mounted) return false;
    setState(() => _busy = false);
    if (!r.ok) {
      _say(r.error!);
      return false;
    }
    if (done != null) _say(done);
    await _load();
    return true;
  }

  Future<void> _decline(ClubRideRequest r) async {
    final lines = _inbox?.declineLines ?? const {};
    final pick = await showAppSheet<String>(
      context,
      title: 'Not this time',
      builder: (ctx) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        Text('${r.name} sees one of these lines, never who decided.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        for (final e in lines.entries)
          DsListRow(label: e.value, onTap: () => Navigator.of(ctx).pop(e.key), trailing: Icon(Icons.chevron_right_rounded, color: AppTheme.text2)),
      ]),
    );
    if (pick == null || !mounted) return;
    await _run(() => _svc.decide(widget.crewId, widget.rideId, r.userId, approve: false, line: pick), done: 'Sent. ${r.name} can see other club rides.');
  }

  Future<void> _role(ClubRideRequest r) async {
    const roles = {'LEAD': 'Lead', 'MIDDLE': 'Middle', 'SWEEPER': 'Sweeper', '': 'No role'};
    final pick = await showAppSheet<String>(
      context,
      title: 'Role for ${r.name}',
      builder: (ctx) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        for (final e in roles.entries)
          DsListRow(
            label: e.value,
            onTap: () => Navigator.of(ctx).pop(e.key),
            trailing: (r.role ?? '') == e.key ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
          ),
      ]),
    );
    if (pick == null || !mounted) return;
    await _run(() => _svc.setRole(widget.crewId, widget.rideId, r.userId, pick.isEmpty ? null : pick));
  }

  Future<void> _remove(ClubRideRequest r) async {
    final ok = await confirmAction(context,
        title: 'Remove ${r.name}?', message: 'Their seat goes to the next rider on the waitlist. They get a short note.', confirmLabel: 'Remove', destructive: true);
    if (ok && mounted) await _run(() => _svc.remove(widget.crewId, widget.rideId, r.userId), done: '${r.name} is off the ride.');
  }

  Future<void> _message() async {
    final res = await ClubRideMessageSheet.show(context);
    if (res == null || !mounted) return;
    await _run(() => _svc.message(widget.crewId, widget.rideId, res.$2, to: res.$1), done: 'Sent to the riders.');
  }

  Future<void> _editOrCancel() async {
    final pick = await showAppSheet<String>(
      context,
      title: 'Edit or cancel',
      builder: (ctx) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        DsListRow(icon: Icons.edit_rounded, label: 'Edit the ride', onTap: () => Navigator.of(ctx).pop('edit')),
        DsListRow(icon: Icons.event_busy_rounded, label: 'Cancel the ride', valueColor: AppTheme.warnText, onTap: () => Navigator.of(ctx).pop('cancel'), divider: false),
      ]),
    );
    if (!mounted) return;
    if (pick == 'edit') {
      final d = widget.data;
      if (d == null) return;
      final patch = await ClubRideEditSheet.show(context, d);
      if (patch == null || patch.isEmpty || !mounted) return;
      final ok = await _run(() => _svc.edit(widget.crewId, widget.rideId, patch), done: 'Saved. Riders get a note if the day or meet point changed.');
      if (ok && mounted) Navigator.of(context).maybePop();
    } else if (pick == 'cancel') {
      final res = await ClubRideCancelSheet.show(context);
      if (res == null || !mounted) return;
      final ok = await _run(() => _svc.cancel(widget.crewId, widget.rideId, reason: res.$1, note: res.$2), done: 'The ride is cancelled. Everyone who asked or was in gets a note.');
      if (ok && mounted) Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _inbox;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: DsScreenHeader(
              title: 'Requests and roster',
              subtitle: i?.headline,
              subtitleMaxLines: 2,
              onBack: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (i?.review == 'PENDING')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: DsCard(tinted: true, child: Text('Checking your first public ride. It shows in Explore once the CoRoute team has looked at it.', style: AppText.body)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
            child: FitRow(gap: 10, runGap: 8, children: [
              DsButton(key: const Key('cr_message'), label: 'Message riders', icon: Icons.campaign_rounded, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : _message),
              DsButton(key: const Key('cr_edit_cancel'), label: 'Edit or cancel', icon: Icons.edit_calendar_rounded, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : _editOrCancel),
            ]),
          ),
          // v3.62 pillion seats: the host's Pillions view (every pair, split, check-in).
          if ((widget.data?.pillionSeats ?? false) && PillionSeatsService.pillionOn)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: DsButton(
                key: const Key('cr_manage_pillions'),
                label: 'Pillions',
                icon: Icons.people_alt_outlined,
                tone: DsButtonTone.outline,
                height: 48,
                onPressed: _busy ? null : () => HostPillionsScreen.open(context, widget.crewId, widget.rideId, rideTitle: widget.data?.card.title ?? ''),
              ),
            ),
          // v3.62 early join (agent C, lib/presentation/feed/early_join_sheet.dart): hidden while `communityFeed` is off.
          EarlyJoinManageRow(crewId: widget.crewId, rideId: widget.rideId, startAt: widget.data?.card.startAt),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DsSegment<int>(
              values: const [0, 1, 2],
              selected: _tab,
              label: (t) => switch (t) {
                0 => 'Asking ${i?.asking.length ?? 0}',
                1 => 'Waitlist ${i?.waitlist.length ?? 0}',
                _ => 'In ${i?.roster.length ?? 0}',
              },
              onChanged: (t) => setState(() => _tab = t),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: i == null
                ? (_error == null ? const Center(child: CircularProgressIndicator()) : EmptyState(icon: Icons.inbox_rounded, title: _error!, primaryLabel: 'Try again', onPrimary: _load))
                : RefreshIndicator(onRefresh: _load, child: _list(i)),
          ),
        ]),
      ),
    );
  }

  Widget _list(ClubRideInbox i) {
    final rows = switch (_tab) { 0 => i.asking, 1 => i.waitlist, _ => i.roster };
    if (rows.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 40),
        EmptyState(
          icon: Icons.groups_rounded,
          title: switch (_tab) { 0 => 'No one is asking right now', 1 => 'The waitlist is empty', _ => 'No riders in yet' },
          message: _tab == 0 ? 'Requests show here. Riders get a note when you decide.' : null,
        ),
      ]);
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, n) => _row(rows[n]),
    );
  }

  Widget _row(ClubRideRequest r) {
    final facts = [
      if (r.levelName != null) r.levelName!,
      if (r.km != null) '${fmtThousands(r.km!)} km',
      if (r.rides != null) '${r.rides} rides',
    ].join(' · ');
    final missing = r.check.missing.map((m) => m.title).toList();
    final roleName = switch (r.role) { 'LEAD' => 'Lead', 'MIDDLE' => 'Middle', 'SWEEPER' => 'Sweeper', _ => '' };
    return DsCard(
      key: Key('cr_row_${r.userId}'),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          UserAvatar(label: r.name, avatarUrl: r.avatarUrl, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.name, style: AppText.title),
              Text([r.tag, if (facts.isNotEmpty) facts].join(' · '), style: AppText.caption.copyWith(color: AppTheme.text2)),
            ]),
          ),
          if (roleName.isNotEmpty) DsChip(roleName, color: AppTheme.primary),
        ]),
        if (r.anyway || missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(missing.isEmpty ? 'Asked anyway' : 'Missing: ${missing.join(', ')}', style: AppText.caption.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w600)),
          ),
        if (r.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('"${r.note}"', style: AppText.body)),
        if (r.readyTotal != null && r.readyTotal! > 0)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('Checklist ${r.readyDone ?? 0} of ${r.readyTotal}', style: AppText.caption.copyWith(color: AppTheme.text2))),
        if (r.status == 'HOLD' && r.holdUntil != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('Seat held until ${ClubRideWords.time(r.holdUntil!)}', style: AppText.caption.copyWith(color: AppTheme.accentText))),
        const SizedBox(height: 10),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
        FitRow(gap: 10, runGap: 8, children: switch (_tab) {
          0 => [
              DsButton(key: Key('cr_decline_${r.userId}'), label: 'Not this time', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _decline(r)),
              DsButton(
                key: Key('cr_approve_${r.userId}'),
                label: 'Let in',
                height: 48,
                onPressed: _busy ? null : () => _run(() => _svc.decide(widget.crewId, widget.rideId, r.userId, approve: true), done: '${r.name} is in.'),
              ),
            ],
          1 => [
              DsButton(
                key: Key('cr_promote_${r.userId}'),
                label: r.status == 'HOLD' ? 'Seat offered' : 'Offer a seat',
                height: 48,
                onPressed: _busy || r.status == 'HOLD' ? null : () => _run(() => _svc.promote(widget.crewId, widget.rideId, r.userId), done: 'Seat held for ${r.name} for ${ClubRideLimits.holdHours} hours.'),
              ),
            ],
          _ => [
              DsButton(key: Key('cr_role_${r.userId}'), label: 'Role', icon: Icons.badge_rounded, tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _role(r)),
              DsButton(key: Key('cr_remove_${r.userId}'), label: 'Remove', tone: DsButtonTone.warn, height: 48, onPressed: _busy ? null : () => _remove(r)),
            ],
        }),
      ]),
    );
  }
}

/// Message riders: who (in / asked / waitlist / all) and a short text, checked with the host-text rules.
class ClubRideMessageSheet extends StatefulWidget {
  const ClubRideMessageSheet({super.key});
  static Future<(String, String)?> show(BuildContext context) =>
      showAppSheet<(String, String)>(context, isScrollControlled: true, title: 'Message riders', builder: (_) => const ClubRideMessageSheet());
  @override
  State<ClubRideMessageSheet> createState() => _ClubRideMessageSheetState();
}

class _ClubRideMessageSheetState extends State<ClubRideMessageSheet> {
  final _text = TextEditingController();
  String _to = 'in';
  String _problem = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
        DsSegment<String>(
          values: const ['in', 'asked', 'waitlist', 'all'],
          selected: _to,
          label: (v) => switch (v) { 'in' => 'Riders in', 'asked' => 'Asking', 'waitlist' => 'Waitlist', _ => 'Everyone' },
          onChanged: (v) => setState(() => _to = v),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('cr_message_text'),
          controller: _text,
          maxLength: ClubRideLimits.messageMax,
          maxLines: 3,
          decoration: InputDecoration(labelText: 'Message', errorText: _problem.isEmpty ? null : _problem),
          onChanged: (v) => setState(() => _problem = ClubRideText.problem(v)),
        ),
        if (_to == 'in' || _to == 'all') Text('Riders who are in also see it in the ride chat.', style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        DsButton(
          key: const Key('cr_message_send'),
          label: 'Send',
          onPressed: _problem.isNotEmpty || _text.text.trim().isEmpty ? null : () => Navigator.of(context).pop((_to, _text.text.trim())),
        ),
      ]);
}

/// Cancel with notice: a fixed reason and an optional short note. Returns (reason, note).
class ClubRideCancelSheet extends StatefulWidget {
  const ClubRideCancelSheet({super.key});
  static Future<(String, String)?> show(BuildContext context) =>
      showAppSheet<(String, String)>(context, isScrollControlled: true, title: 'Cancel the ride', builder: (_) => const ClubRideCancelSheet());

  static const Map<String, String> reasons = {
    'weather': 'Bad weather',
    'road_closed': 'Road closed',
    'few_riders': 'Too few riders',
    'host_unwell': 'Host is unwell',
    'other': 'Something else',
  };

  @override
  State<ClubRideCancelSheet> createState() => _ClubRideCancelSheetState();
}

class _ClubRideCancelSheetState extends State<ClubRideCancelSheet> {
  String? _reason;
  final _note = TextEditingController();
  String _problem = '';

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
        Text('Everyone who asked, is waiting or is in gets a note.', style: AppText.body.copyWith(color: AppTheme.text2)),
        RadioGroup<String>(
          groupValue: _reason,
          onChanged: (v) => setState(() => _reason = v),
          child: Column(children: [
            for (final e in ClubRideCancelSheet.reasons.entries) RadioListTile<String>(key: Key('cr_cancel_${e.key}'), value: e.key, title: Text(e.value, style: AppText.body)),
          ]),
        ),
        TextField(
          controller: _note,
          maxLength: ClubRideLimits.cancelNoteMax,
          maxLines: 2,
          decoration: InputDecoration(labelText: 'A short note (optional)', errorText: _problem.isEmpty ? null : _problem),
          onChanged: (v) => setState(() => _problem = ClubRideText.problem(v)),
        ),
        const SizedBox(height: 8),
        DsButton(
          key: const Key('cr_cancel_send'),
          label: 'Cancel the ride',
          tone: DsButtonTone.warn,
          onPressed: _reason == null || _problem.isNotEmpty ? null : () => Navigator.of(context).pop((_reason!, _note.text.trim())),
        ),
      ]);
}

/// Edit the main things after publishing: name, day and time, seats, weather note. Returns only the changed fields.
class ClubRideEditSheet extends StatefulWidget {
  const ClubRideEditSheet({super.key, required this.data});
  final ClubRidePageData data;
  static Future<Map<String, Object?>?> show(BuildContext context, ClubRidePageData d) =>
      showAppSheet<Map<String, Object?>>(context, isScrollControlled: true, title: 'Edit the ride', builder: (_) => ClubRideEditSheet(data: d));
  @override
  State<ClubRideEditSheet> createState() => _ClubRideEditSheetState();
}

class _ClubRideEditSheetState extends State<ClubRideEditSheet> {
  late final _title = TextEditingController(text: widget.data.card.title);
  late final _weather = TextEditingController(text: widget.data.weatherNote);
  late DateTime _start = widget.data.card.startAt;
  late int _seats = widget.data.card.seats;
  String _problem = '';

  @override
  void dispose() {
    _title.dispose();
    _weather.dispose();
    super.dispose();
  }

  void _check() => setState(() {
        final t = _title.text.trim();
        _problem = t.length < 3 ? 'Give the ride a name.' : (ClubRideText.problem(t).isNotEmpty ? ClubRideText.problem(t) : ClubRideText.problem(_weather.text));
      });

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: _start.isBefore(now) ? now : _start, firstDate: now, lastDate: now.add(const Duration(days: 180)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_start));
    if (time == null || !mounted) return;
    setState(() => _start = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Map<String, Object?> _patch() {
    final d = widget.data;
    return {
      if (_title.text.trim() != d.card.title) 'title': _title.text.trim(),
      if (_start != d.card.startAt) 'startAt': _start.millisecondsSinceEpoch,
      if (_seats != d.card.seats) 'seats': _seats,
      if (_weather.text.trim() != d.weatherNote) 'weatherNote': _weather.text.trim(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final minSeats = widget.data.card.taken.clamp(ClubRideLimits.seatsMin, ClubRideLimits.seatsMax);
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      TextField(controller: _title, maxLength: ClubRideLimits.titleMax, decoration: const InputDecoration(labelText: 'Ride name'), onChanged: (_) => _check()),
      DsListRow(icon: Icons.schedule_rounded, label: 'Day and meet time', value: ClubRideWords.when(_start), onTap: _pickStart),
      Semantics(
        label: 'Seats, $_seats',
        child: Row(children: [
          Expanded(child: Text('Seats', style: AppText.body)),
          IconButton(tooltip: 'Fewer seats', onPressed: _seats > minSeats ? () => setState(() => _seats--) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
          Text('$_seats', style: AppText.title),
          IconButton(tooltip: 'More seats', onPressed: _seats < ClubRideLimits.seatsMax ? () => setState(() => _seats++) : null, icon: const Icon(Icons.add_circle_outline_rounded)),
        ]),
      ),
      TextField(controller: _weather, maxLength: ClubRideLimits.weatherMax, maxLines: 2, decoration: const InputDecoration(labelText: 'Weather and cancel note'), onChanged: (_) => _check()),
      if (_problem.isNotEmpty) Text(_problem, style: AppText.caption.copyWith(color: AppTheme.warnText)),
      Text('A new day or time sends every rider a note.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      DsButton(key: const Key('cr_edit_save'), label: 'Save', onPressed: _problem.isNotEmpty ? null : () => Navigator.of(context).pop(_patch())),
    ]);
  }
}
