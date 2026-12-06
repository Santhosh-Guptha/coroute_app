import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../club_rides/club_ride_widgets.dart' show ClubRideLayout;
import 'pillion_widgets.dart';

// v3.62 community-hosted rides (owner, 6 Dec 2026; canvases CommunityRide_*): the crew admin's ride settings ("Who can
// host a ride", pillion seats on new rides) and the card a crew admin sees on a member's ride waiting for a check.

class CrewRideSettingsScreen extends StatefulWidget {
  const CrewRideSettingsScreen({super.key, required this.crewId, this.crewName = '', this.service});
  final String crewId;
  final String crewName;
  final PillionSeatsService? service;

  static Future<void> open(BuildContext context, String crewId, {String crewName = ''}) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CrewRideSettingsScreen(crewId: crewId, crewName: crewName),
        settings: RouteSettings(name: '/crew/$crewId/ride-settings'),
      ));

  @override
  State<CrewRideSettingsScreen> createState() => _CrewRideSettingsScreenState();
}

class _CrewRideSettingsScreenState extends State<CrewRideSettingsScreen> {
  CommunityRideSettings? _s;
  bool _loading = true;
  bool _busy = false;

  PillionSeatsService get _svc => widget.service ?? PillionSeatsService.of(context.read<ApiClient>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final s = await _svc.settings(widget.crewId);
    if (!mounted) return;
    setState(() {
      _s = s;
      _loading = false;
    });
  }

  Future<void> _save({HostedBy? hostedBy, bool? pillionSeats}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await _svc.saveSettings(widget.crewId, hostedBy: hostedBy, pillionSeats: pillionSeats);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(r.ok ? 'Saved.' : r.error!)));
    if (r.ok) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : s == null
                ? EmptyState(icon: Icons.tune_rounded, title: 'Ride settings could not be loaded.', primaryLabel: 'Try again', onPrimary: _load, secondaryLabel: 'Back', onSecondary: () => Navigator.of(context).maybePop())
                : ClubRideLayout(builder: (ctx, bold) => _page(ctx, s, bold)),
      ),
    );
  }

  Widget _page(BuildContext context, CommunityRideSettings s, bool bold) {
    final word = s.kind == CommunityKind.crew ? 'crew' : 'club';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
      DsScreenHeader(title: 'Ride settings', subtitle: widget.crewName.isEmpty ? null : widget.crewName, subtitleMaxLines: 2, onBack: () => Navigator.of(context).maybePop()),
      ...pillionSection(bold, Icons.flag_outlined, 'Who can host a ride', [
        RadioGroup<HostedBy>(
          groupValue: s.hostedBy,
          onChanged: (v) => _busy || v == null ? null : _save(hostedBy: v),
          child: Column(children: [
            for (final h in HostedBy.values)
              RadioListTile<HostedBy>(
                key: Key('crs_host_${h.id}'),
                value: h,
                contentPadding: EdgeInsets.zero,
                title: Text(h.label, style: AppText.body),
                subtitle: Text(h.hint, style: AppText.caption.copyWith(color: AppTheme.text2)),
              ),
          ]),
        ),
        PillionInfoLine('Only admins can make a ride public. Public rides need a level 2 $word, and the first one is checked by a person.'),
        const PillionInfoLine('Rides share cost estimates only. CoRoute never collects money; a paid tour can be reported.'),
      ]),
      ...pillionSection(bold, Icons.event_seat_outlined, 'Pillion seats', [
        DsSwitchRow(
          key: const Key('crs_pillions'),
          label: 'Pillion seats on new rides',
          subtitle: 'Riders can offer the seat behind them. The bike\'s rider says yes or no; the host sees every pair.',
          value: s.pillionSeats,
          divider: false,
          onChanged: (v) => _busy ? null : _save(pillionSeats: v),
        ),
      ]),
    ]);
  }
}

/// A crew admin's card on a member's ride waiting for a check: Check and publish / Ask for a change. The host sees
/// "Waiting for an admin" (or the admin's note).
class CrewCheckCard extends StatefulWidget {
  const CrewCheckCard({super.key, required this.crewId, required this.rideId, required this.state, this.note = '', this.canManage = false, this.onDone, this.service});
  final String crewId;
  final String rideId;
  final CrewCheck state;
  final String note;
  final bool canManage;
  final VoidCallback? onDone;
  final PillionSeatsService? service;

  @override
  State<CrewCheckCard> createState() => _CrewCheckCardState();
}

class _CrewCheckCardState extends State<CrewCheckCard> {
  bool _busy = false;
  PillionSeatsService get _svc => widget.service ?? PillionSeatsService.of(context.read<ApiClient>());

  Future<void> _decide(bool approve) async {
    var note = '';
    if (!approve) {
      final n = await showAppSheet<String>(context, isScrollControlled: true, title: 'Ask for a change', builder: (_) => const _ChangeNoteSheet());
      if (n == null || !mounted) return;
      note = n;
    }
    setState(() => _busy = true);
    final r = await _svc.crewCheck(widget.crewId, widget.rideId, approve: approve, note: note);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(r.ok ? (approve ? 'Published to the crew.' : 'Sent to the host.') : r.error!)));
    if (r.ok) widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.state.waiting) return const SizedBox.shrink();
    final head = widget.state == CrewCheck.changes ? 'An admin asked for a change' : 'Waiting for an admin';
    final body = widget.canManage
        ? 'A member hosts this ride. Only you and the host see it until an admin publishes it.'
        : 'Only you and the admins see this ride until an admin publishes it.';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DsCard(
        key: const Key('crs_check_card'),
        warning: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(head, style: AppText.title.copyWith(fontSize: 16)),
          const SizedBox(height: 4),
          Text(body, style: AppText.body.copyWith(color: AppTheme.text2)),
          if (widget.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('"${widget.note}"', style: AppText.body)),
          if (widget.canManage && widget.state == CrewCheck.pending) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              DsButton(key: const Key('crs_check_ok'), label: 'Check and publish', height: 48, loading: _busy, onPressed: _busy ? null : () => _decide(true)),
              DsButton(key: const Key('crs_check_change'), label: 'Ask for a change', tone: DsButtonTone.outline, height: 48, onPressed: _busy ? null : () => _decide(false)),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _ChangeNoteSheet extends StatefulWidget {
  const _ChangeNoteSheet();
  @override
  State<_ChangeNoteSheet> createState() => _ChangeNoteSheetState();
}

class _ChangeNoteSheetState extends State<_ChangeNoteSheet> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ClubRideText.problem(_c.text);
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      TextField(
        key: const Key('crs_check_note'),
        controller: _c,
        maxLength: 140,
        maxLines: 3,
        decoration: InputDecoration(labelText: 'What should change?', errorText: p.isEmpty ? null : p, errorMaxLines: 3),
        onChanged: (_) => setState(() {}),
      ),
      DsButton(key: const Key('crs_check_send'), label: 'Send to the host', onPressed: p.isNotEmpty || _c.text.trim().isEmpty ? null : () => Navigator.of(context).pop(_c.text.trim())),
    ]);
  }
}
