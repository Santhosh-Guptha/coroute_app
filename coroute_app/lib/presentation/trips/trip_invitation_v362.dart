part of 'trip_invitation_screen.dart';

// v3.62 wave 3 invitation, v3.62 wave 4 layout (design canvas "CoRoute v3.62 Redesign", board Invite_Received, after
// Trips_RSVP): the same load and the same answer as the v3.64 screen. "You're on the guest list", the route, when /
// meet at / route, who is going, the ride rules and checklist, the privacy line word for word, and the three answers
// Count me in / Maybe (if the weather plays nice) / Not this time (can't go), sent as going / maybe / declined.
// Shown only with `redesignV362` on.

extension _TripInvitationV362 on _TripInvitationScreenState {
  Widget _v362Fact(String label, String value) => value.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 92, child: Text(label.toUpperCase(), style: AppText.caption.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.6))),
            Expanded(child: Text(value, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
          ]),
        );

  Widget _v362Answer(RsvpChoice c, String sub, {required Key key, bool primary = false, String? title}) {
    final child = Column(mainAxisSize: MainAxisSize.min, children: [
      Text(title ?? c.label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
      if (sub.isNotEmpty) Text(sub, textAlign: TextAlign.center, style: AppText.caption.copyWith(color: primary ? AppTheme.onPrimary : AppTheme.text2)),
    ]);
    final onTap = _busy ? null : () => _answer(c.rsvp);
    return primary
        ? FilledButton(key: key, onPressed: onTap, style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)), child: child)
        : OutlinedButton(key: key, onPressed: onTap, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)), child: child);
  }

  Widget buildV362(BuildContext context) {
    final d = _d;
    final s = d?.summary;
    final now = DateTime.now();
    final route = s == null ? '' : [s.startName, s.destinationName].where((x) => x.isNotEmpty).join(' → ');
    return Scaffold(
      key: const Key('trip_invitation_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 680,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(padding: const EdgeInsets.all(8), child: DsRoundButton(icon: Icons.close_rounded, label: 'Close', size: 48, onTap: () => Navigator.of(context).maybePop())),
            ),
            Expanded(
              child: _loading
                  ? const Padding(padding: EdgeInsets.all(16), child: SkeletonProfile(cards: 2))
                  : d == null || s == null
                      ? const EmptyState(icon: Icons.event_busy_rounded, title: 'This invitation is not available', message: 'The trip may have been cancelled, or the code is wrong.')
                      : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                          Text("You're on the guest list", style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w800)),
                          if (route.isNotEmpty) Text(route, style: AppText.label),
                          const SizedBox(height: 6),
                          Wrap(spacing: 6, runSpacing: 4, children: [DsChip(s.rideKind.chip), DsChip(tripWhenTag(s, now))]),
                          const SizedBox(height: 6),
                          Semantics(header: true, child: Text(s.name, style: AppText.headline.copyWith(fontWeight: FontWeight.w800))),
                          const SizedBox(height: 6),
                          Row(children: [
                            if (d.host != null) ...[PersonAvatar(person: d.host!, size: 40), const SizedBox(width: 10)],
                            Expanded(child: Text('Hosted by ${s.hostFirstName.isEmpty ? 'a rider' : s.hostFirstName}', style: AppText.label)),
                          ]),
                          const SizedBox(height: 12),
                          DsCard(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              _v362Fact('When', TripPlanRules.whenLabel(s.scheduledAt)),
                              _v362Fact('Meet at', d.meetingPoint.isNotEmpty ? d.meetingPoint : s.meetingPointName),
                              _v362Fact('Route', s.distanceKm > 0 ? '${s.distanceKm.round()} km${s.roundTrip ? ' and back' : ''}' : ''),
                              const SizedBox(height: 6),
                              Text(
                                ['${s.counts.going} going', '${s.counts.maybe} maybe', if (d.speedLimitKmh > 0) 'pace up to ${d.speedLimitKmh} km/h'].join(' · '),
                                key: const Key('trip_invitation_counts'),
                                style: AppText.caption,
                              ),
                              if (d.goingFirstNames.isNotEmpty) Text(d.goingFirstNames.take(5).join(', '), style: AppText.caption),
                            ]),
                          ),
                          if (d.checklist.isNotEmpty || d.note.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            DsCard(
                              key: const Key('invite_received_rules'),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('Ride rules and checklist', style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
                                Text(
                                  [if (d.note.isNotEmpty) d.note, ...d.checklist.take(3).map((i) => i.text)].join(', ') + (d.checklist.isNotEmpty ? ' · ${d.checklist.length} items' : ''),
                                  style: AppText.label,
                                ),
                              ]),
                            ),
                          ],
                          const SizedBox(height: 12),
                          DsCard(
                            tinted: true,
                            padding: const EdgeInsets.all(12),
                            child: Text('Saying yes does not share your location. Sharing starts only when the ride starts and you tap Join ride.', key: const Key('invite_received_privacy'), style: AppText.label.copyWith(color: AppTheme.text2)),
                          ),
                          if (s.chatId.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text('Trip chat: read only until you say you are going', style: AppText.caption),
                          ],
                        ]),
            ),
            if (s != null && d != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: s.status != TripStatus.planned
                    ? Text(s.status == TripStatus.live ? 'This ride has started. Ask the host for the code to join.' : 'This trip is over.', style: AppText.body, textAlign: TextAlign.center)
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        _v362Answer(RsvpChoice.countMeIn, '', key: const Key('trip_invitation_going_v362'), primary: true),
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(child: _v362Answer(RsvpChoice.weatherPlaysNice, 'if the weather plays nice', title: 'Maybe', key: const Key('trip_invitation_maybe_v362'))),
                          const SizedBox(width: 8),
                          Expanded(child: _v362Answer(RsvpChoice.notThisTime, "can't go", key: const Key('trip_invitation_cant'))),
                        ]),
                      ]),
              ),
          ]),
        ),
      ),
    );
  }
}
