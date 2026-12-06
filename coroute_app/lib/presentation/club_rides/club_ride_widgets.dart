import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/club_rides/club_ride_words.dart';
import '../../domain/home/home_v3_stories.dart' show AppLayout;
import '../layouts_v3/settings_profile/layouts_v3.dart' show AppLayoutBuilder;
import '../social/community_widgets.dart' show CommunityAvatar;
import '../social/user_avatar.dart';

// v3.62 club-hosted rides (owner-approved 5 Dec 2026; canvases docs/design/v3.62_redesign/ClubRide_*.dc.html):
// the small parts every club ride screen uses. Theme tokens only (light and dark), 48 dp targets, TalkBack on every
// control. Amounts are plain numbers ("About 2,850 per rider"), never a currency sign; riders are short names; no
// positions anywhere.

/// Bold or Calm for a club ride screen: the rider's layout while the new layouts are on, else Calm (today's look).
class ClubRideLayout extends StatelessWidget {
  const ClubRideLayout({super.key, required this.builder});
  final Widget Function(BuildContext context, bool bold) builder;
  @override
  Widget build(BuildContext context) => AppLayoutBuilder(builder: (ctx, l) => builder(ctx, l == AppLayout.bold));
}

/// The cover strip of a card or page: the club cover photo when there is one, else a theme gradient with an icon for
/// the preset art (no ride photo upload in v3.62).
class ClubRideCover extends StatelessWidget {
  const ClubRideCover({super.key, required this.ride, this.height = 120, this.radius = Radii.lg, this.child});
  final ClubRideCardData ride;
  final double height;
  final double radius;
  final Widget? child;

  static IconData artIcon(String art) => switch (art) {
        'hills' => Icons.terrain_rounded,
        'ghat' => Icons.landscape_rounded,
        'coast' => Icons.beach_access_rounded,
        'forest' => Icons.forest_rounded,
        'city' => Icons.location_city_rounded,
        'desert' => Icons.wb_sunny_rounded,
        _ => Icons.two_wheeler_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final url = ride.coverUrl;
    final api = context.read<ApiClient?>();
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(fit: StackFit.expand, children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppTheme.primary, AppTheme.accentText]),
            ),
            child: Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(right: 18), child: Icon(artIcon(ride.coverArt), size: height * 0.5, color: AppTheme.onPrimary.withValues(alpha: 0.35)))),
          ),
          if (url != null && url.startsWith('/api/') && api != null)
            LayoutBuilder(
              builder: (_, c) => AppNetworkImage(api.apiUrlOf(url.substring(4)), headers: api.authHeaders, width: c.maxWidth, height: height, fallback: const SizedBox.shrink()),
            ),
          ?child,
        ]),
      ),
    );
  }
}

/// A small pill on a cover ("Public", "In 5 days").
class ClubRidePill extends StatelessWidget {
  const ClubRidePill(this.text, {super.key, this.strong = false});
  final String text;
  final bool strong;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: strong ? CoRouteBrand.amber : Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(text, style: AppText.caption.copyWith(color: strong ? Colors.black : Colors.white, fontWeight: FontWeight.w700)),
      );
}

/// Seat dots: one dot per seat (up to 30, then a bar), filled for taken seats. TalkBack reads the line.
class ClubRideSeatDots extends StatelessWidget {
  const ClubRideSeatDots({super.key, required this.seats, required this.taken, this.asking = 0, this.waiting = 0});
  final int seats;
  final int taken;
  final int asking;
  final int waiting;

  @override
  Widget build(BuildContext context) {
    final label = ClubRideStateMachine.seatsLabel(seats: seats, taken: taken, asking: asking, waiting: waiting);
    final t = taken.clamp(0, seats);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (seats <= 30)
          Wrap(spacing: 5, runSpacing: 5, children: [
            for (var i = 0; i < seats; i++)
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < t ? AppTheme.primary : Colors.transparent,
                  border: Border.all(color: i < t ? AppTheme.primary : AppTheme.border2, width: 1.5),
                ),
              ),
          ])
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(value: seats == 0 ? 0 : t / seats, minHeight: 10, backgroundColor: AppTheme.tint, color: AppTheme.primary),
          ),
        const SizedBox(height: 6),
        Text(label, style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]),
    );
  }
}

/// The budget card: lines, the per-rider total and the fixed footnote (nothing is collected in CoRoute).
class ClubRideBudgetCard extends StatelessWidget {
  const ClubRideBudgetCard({super.key, required this.lines});
  final List<BudgetLine> lines;

  @override
  Widget build(BuildContext context) {
    final shown = lines.where((l) => l.amount > 0).toList();
    final total = ClubRideBudget.total(shown);
    return DsCard(
      semanticsLabel: total > 0 ? '${ClubRideBudget.perRider(total)}, host estimate. ${ClubRideBudget.footnote}' : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Budget (estimate)', style: AppText.title),
        const SizedBox(height: 8),
        if (shown.isEmpty) Text('The host did not add an estimate.', style: AppText.body.copyWith(color: AppTheme.text2)),
        for (final l in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(child: Text(l.note.isEmpty ? l.kind.label : '${l.kind.label} · ${l.note}', style: AppText.body)),
              Text(ClubRideBudget.amount(l.amount), style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
        if (total > 0) ...[
          Divider(color: AppTheme.border, height: 18),
          Text(ClubRideBudget.perRider(total), style: AppText.title.copyWith(color: AppTheme.accentText)),
        ],
        const SizedBox(height: 6),
        Text(ClubRideBudget.footnote, style: AppText.caption.copyWith(color: AppTheme.text2)),
      ]),
    );
  }
}

/// One condition row: a tick or a gap from CoRoute data, or "You confirm" for what the rider ticks.
class ClubRideConditionRow extends StatelessWidget {
  const ClubRideConditionRow({super.key, required this.row, this.checkKnown = true});
  final ConditionRow row;
  final bool checkKnown;

  @override
  Widget build(BuildContext context) {
    final tick = row.kind == ConditionKind.tick;
    final verdict = !checkKnown && !tick ? 'Checked when you ask' : row.verdict;
    final ok = row.ok && checkKnown;
    final color = tick ? AppTheme.text2 : (ok ? AppTheme.success : AppTheme.warnText);
    return Semantics(
      label: '${row.title}. $verdict',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Icon(tick ? Icons.check_box_outline_blank_rounded : (ok ? Icons.check_circle_rounded : Icons.error_outline_rounded), color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(row.title, style: AppText.body)),
          const SizedBox(width: 8),
          Flexible(child: Text(verdict, textAlign: TextAlign.end, style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w600))),
        ]),
      ),
    );
  }
}

/// A row of small avatars with "Meena and 13 more going".
class ClubRideGoingRow extends StatelessWidget {
  const ClubRideGoingRow({super.key, required this.people, required this.line});
  final List<ClubRidePerson> people;
  final String line;
  @override
  Widget build(BuildContext context) => Semantics(
        label: line,
        excludeSemantics: true,
        child: Row(children: [
          for (final p in people.take(4)) Padding(padding: const EdgeInsets.only(right: 4), child: UserAvatar(label: p.name, avatarUrl: p.avatarUrl, size: 28)),
          if (people.isNotEmpty) const SizedBox(width: 6),
          Expanded(child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2))),
        ]),
      );
}

/// The compact club ride card (club Rides tab, Community "Coming up", Explore). Bold: a tall cover with the title on
/// it; Calm: a plain row card. One TalkBack link for the whole card.
class ClubRideCard extends StatelessWidget {
  const ClubRideCard({super.key, required this.ride, required this.onTap, this.showClub = true, this.now, this.bold});
  final ClubRideCardData ride;
  final VoidCallback onTap;
  final bool showClub;
  final DateTime? now;

  /// Forces a layout (tests, previews); null = the rider's layout.
  final bool? bold;

  @override
  Widget build(BuildContext context) {
    if (bold != null) return _build(context, bold!);
    return ClubRideLayout(builder: _build);
  }

  Widget _build(BuildContext context, bool bold) {
    final date = ClubRideWords.when(ride.startAt, end: ride.endAt);
    final tag = ride.cancelled ? 'Cancelled' : ClubRideWords.countdown(ride.startAt, now ?? DateTime.now());
    final status = _statusChip(ride);
    final semantics = ride.semantics(date: date);
    return Semantics(
      key: Key('club_ride_card_${ride.rideId}'),
      button: true,
      link: true,
      label: [semantics, if (status.isNotEmpty) status].join('. '),
      excludeSemantics: true,
      onTap: onTap,
      child: bold ? _bold(context, date, tag, status) : _calm(date, tag, status),
    );
  }

  static String _statusChip(ClubRideCardData r) => switch (r.myStatus) {
        'IN' => 'You are in',
        'ASKED' => 'Asked',
        'WAITLIST' => 'On the waitlist',
        'HOLD' => 'Seat held for you',
        _ => r.review == 'PENDING' ? 'Checking your first public ride' : '',
      };

  Widget _bold(BuildContext context, String date, String tag, String status) {
    // v3.62 wiring (Explore at 360 dp, text x2.0): the cover grows with the text, the pills wrap, and the title takes
    // what is left of the cover instead of overflowing it.
    final grow = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.7);
    return DsCard(
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClubRideCover(
          ride: ride,
          height: 132 * grow,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 6, runSpacing: 6, children: [
                ClubRidePill(ride.audienceTag),
                if (tag.isNotEmpty) ClubRidePill(tag, strong: true),
              ]),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(ride.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline.copyWith(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (showClub && ride.clubName.isNotEmpty) Text(ride.clubName, style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
            Text(date, style: AppText.title),
            if (ride.route.isNotEmpty) Text(ride.route, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (ride.spotsLine.isNotEmpty) DsChip(ride.spotsLine, warning: ride.full),
              if (ride.pillionLine.isNotEmpty) DsChip(ride.pillionLine),
              if (ride.budgetTotal > 0) DsChip(ClubRideBudget.cardLine(ride.budgetTotal)),
              if (ride.aboutKm != null) DsChip(ClubRideWords.away(ride.aboutKm)),
              if (status.isNotEmpty) DsChip(status, color: AppTheme.primary),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _calm(String date, String tag, String status) {
    return DsCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 52,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(Radii.md)),
          child: Column(children: [
            Text(ClubRideWords.day(ride.startAt).split(' ').first.toUpperCase(), style: AppText.overline.copyWith(color: AppTheme.accentText)),
            Text('${ride.startAt.day}', style: AppText.title.copyWith(fontSize: 20)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(ride.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title)),
              if (tag.isNotEmpty) Text(tag, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
            ]),
            if (showClub && ride.clubName.isNotEmpty) Text('${ride.clubName} · ${ride.audienceTag}', style: AppText.caption.copyWith(color: AppTheme.text2)),
            Text(date, style: AppText.body),
            if (ride.route.isNotEmpty) Text(ride.route, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 6),
            Text(
              [ride.spotsLine, ride.pillionLine, if (ride.budgetTotal > 0) ClubRideBudget.cardLine(ride.budgetTotal), if (ride.aboutKm != null) ClubRideWords.away(ride.aboutKm)].where((e) => e.isNotEmpty).join(' · '),
              style: AppText.caption.copyWith(color: ride.full ? AppTheme.warnText : AppTheme.text2),
            ),
            if (status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: DsChip(status, color: AppTheme.primary)),
          ]),
        ),
      ]),
    );
  }
}

/// A person row on the page (lead, sweeper, host): avatar, short name, role.
class ClubRidePersonRow extends StatelessWidget {
  const ClubRidePersonRow({super.key, required this.person, required this.role});
  final ClubRidePerson person;
  final String role;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$role: ${person.name}',
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            UserAvatar(label: person.name, avatarUrl: person.avatarUrl, size: 36),
            const SizedBox(width: 10),
            Expanded(child: Text(person.name, style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
            Text(role, style: AppText.caption.copyWith(color: AppTheme.text2)),
          ]),
        ),
      );
}

/// The club mark next to a host line.
class ClubRideClubMark extends StatelessWidget {
  const ClubRideClubMark({super.key, required this.ride, this.size = 36});
  final ClubRideCardData ride;
  final double size;
  @override
  Widget build(BuildContext context) => CommunityAvatar(name: ride.clubName.isEmpty ? 'Club' : ride.clubName, photoUrl: ride.clubPhotoUrl, size: size);
}
