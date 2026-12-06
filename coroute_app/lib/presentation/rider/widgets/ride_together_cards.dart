import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/places/place_poi.dart';
import '../../../domain/places/poi_category.dart';
import '../../../domain/ride/arrival_board.dart';
import '../../../domain/ride/ride_together.dart';
import '../../../domain/tracking/geo_math.dart';

/// Board 1 (Main): compact group strip sitting cleanly in the Top HUD column
/// below the turn banner without ever overlapping it. Uses teal when together
/// and amber when spread (never red; zero speeds displayed).
class RideTogetherGroupStrip extends StatelessWidget {
  const RideTogetherGroupStrip({
    super.key,
    required this.riderCount,
    this.bikeCount,
    this.spread,
    this.activeMeetPoint,
    this.statusBanner,
    this.onTap,
    this.solo = false,
  });

  /// v3.62 fix C (QA: a lone wolf cockpit said "Group · 1 bike"): "Solo" instead of the group count.
  final bool solo;

  final int riderCount;
  final int? bikeCount;
  final GroupSpreadSummary? spread;
  final ActiveMeetPoint? activeMeetPoint;
  final String? statusBanner;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isStretched = spread?.isStretched ?? false;
    final dotColor = isStretched ? AppTheme.warning : AppTheme.brand;
    final borderColor = isStretched ? AppTheme.warnBorder : AppTheme.border;
    final countText = bikeCount != null
        ? '$bikeCount ${bikeCount == 1 ? 'bike' : 'bikes'}'
        : '$riderCount ${riderCount == 1 ? 'rider' : 'riders'}';
    final label = statusBanner != null && statusBanner!.isNotEmpty
        ? statusBanner!
        : solo
            ? 'Solo'
            : 'Group · $countText'
            '${spread != null ? ' · ${spread!.spreadLabel}' : ''}';

    return Material(
      color: AppTheme.surface.withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 1.2),
      ),
      child: InkWell(
        key: const Key('ride_together_group_strip'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (activeMeetPoint != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Meet: ${activeMeetPoint!.placeName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.accentText,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              if (onTap != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom cockpit overlay card (Boards 2, 3, 5, Split, 7, 8, 10, 11, 12).
/// Only shown when `RideTogetherArbitrator` returns a card (lowest priority
/// below SOS / Calm Alerts / Voice Commands). Never uses red colors and
/// enforces >= 64 px glove-friendly touch targets for every action button.
class RideTogetherBottomCard extends StatelessWidget {
  const RideTogetherBottomCard({
    super.key,
    required this.card,
    required this.isLead,
    this.myLat,
    this.myLng,
    required this.onOwnRoute,
    required this.onRejoinLead,
    required this.onOpenMeetBoard,
    required this.onRideOn,
    required this.onSetSplitMeet,
    required this.onRouteGroupFuel,
    required this.onOpenMeetPicker,
    required this.onDismiss,
  });

  final RideTogetherActiveCard card;
  final bool isLead;
  final double? myLat;
  final double? myLng;
  final VoidCallback onOwnRoute;
  final void Function(MissedTurnState state) onRejoinLead;
  final VoidCallback onOpenMeetBoard;
  final VoidCallback onRideOn;
  final VoidCallback onSetSplitMeet;
  final VoidCallback onRouteGroupFuel;
  final VoidCallback onOpenMeetPicker;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return switch (card.kind) {
      RideTogetherCardKind.followTurn => _FollowLeadCard(
          cue: card.followTurn!,
          onOwnRoute: onOwnRoute,
        ),
      RideTogetherCardKind.missedTurn => _MissedTurnCard(
          state: card.missedTurn!,
          onRejoin: () => onRejoinLead(card.missedTurn!),
          onOwnRoute: onOwnRoute,
        ),
      RideTogetherCardKind.meetPoint => _MeetPointActiveCard(
          meetPoint: card.meetPoint!,
          rows: card.arrivalRows,
          isLead: isLead,
          myLat: myLat,
          myLng: myLng,
          onOpenBoard: onOpenMeetBoard,
          onRideOn: onRideOn,
        ),
      RideTogetherCardKind.split => _GroupSplitCard(
          split: card.split!,
          isLead: isLead,
          onSetMeet: onSetSplitMeet,
          onDismiss: onDismiss,
        ),
      RideTogetherCardKind.leadBehind => _LeadBehindCard(
          notice: card.leadBehind!,
          onSetMeetPoint: onOpenMeetPicker,
          onDismiss: onDismiss,
        ),
      RideTogetherCardKind.rearCalm => _RearCalmCard(
          notice: card.rearCalm!,
          onDismiss: onDismiss,
        ),
      RideTogetherCardKind.roadAhead => _RoadAheadSummaryCard(
          data: card.roadAhead!,
          onDismiss: onDismiss,
        ),
      RideTogetherCardKind.fuelStop => _GroupFuelStopCard(
          data: card.fuelStop!,
          onRouteGroup: onRouteGroupFuel,
          onDismiss: onDismiss,
        ),
    };
  }
}

class _CardShell extends StatelessWidget {
  const _CardShell({
    super.key,
    required this.borderColor,
    required this.backgroundColor,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    required this.actions,
  });

  final Color borderColor;
  final Color backgroundColor;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: AppTheme.shadow,
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 22, color: iconColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: actions[i]),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Widget _gloveButton({
  required Key key,
  required String label,
  required VoidCallback onPressed,
  required Color bg,
  required Color fg,
  Color? borderColor,
}) {
  return ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 64),
    child: borderColor == null
        ? FilledButton(
            key: key,
            onPressed: onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: bg,
              foregroundColor: fg,
              minimumSize: const Size(0, 64),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 15, fontWeight: FontWeight.w700, color: fg),
            ),
          )
        : OutlinedButton(
            key: key,
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: fg,
              backgroundColor: bg,
              minimumSize: const Size(0, 64),
              side: BorderSide(color: borderColor, width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 15, fontWeight: FontWeight.w700, color: fg),
            ),
          ),
  );
}

class _FollowLeadCard extends StatelessWidget {
  const _FollowLeadCard({required this.cue, required this.onOwnRoute});

  final FollowTurnCue cue;
  final VoidCallback onOwnRoute;

  @override
  Widget build(BuildContext context) {
    final distText = cue.distanceM < 1000
        ? 'In ${cue.distanceM.round()} m'
        : 'In ${(cue.distanceM / 1000).toStringAsFixed(1)} km';
    return _CardShell(
      key: const Key('rt_follow_lead_card'),
      borderColor: AppTheme.brand,
      backgroundColor: AppTheme.card,
      icon: cue.direction == 'left' ? Icons.turn_left_rounded : Icons.turn_right_rounded,
      iconColor: AppTheme.brand,
      title: '${cue.leadFirstName} turned ${cue.direction}',
      subtitle: distText,
      actions: [
        _gloveButton(
          key: const Key('rt_own_route_btn'),
          label: 'My own route',
          onPressed: onOwnRoute,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _MissedTurnCard extends StatelessWidget {
  const _MissedTurnCard({
    required this.state,
    required this.onRejoin,
    required this.onOwnRoute,
  });

  final MissedTurnState state;
  final VoidCallback onRejoin;
  final VoidCallback onOwnRoute;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      key: const Key('rt_missed_turn_card'),
      borderColor: AppTheme.warnBorder,
      backgroundColor: AppTheme.warnTint,
      icon: state.turnDirection == 'left' ? Icons.turn_left_rounded : Icons.turn_right_rounded,
      iconColor: AppTheme.warnText,
      title: '${state.leadFirstName} went ${state.turnDirection}',
      subtitle: '${state.offTrailM.round()} m off Lead trail',
      actions: [
        _gloveButton(
          key: const Key('rt_rejoin_lead_btn'),
          label: 'Rejoin Lead',
          onPressed: onRejoin,
          bg: AppTheme.brand,
          fg: AppTheme.onPrimary,
        ),
        _gloveButton(
          key: const Key('rt_missed_own_route_btn'),
          label: 'My own route',
          onPressed: onOwnRoute,
          bg: AppTheme.card,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _MeetPointActiveCard extends StatelessWidget {
  const _MeetPointActiveCard({
    required this.meetPoint,
    required this.rows,
    required this.isLead,
    required this.myLat,
    required this.myLng,
    required this.onOpenBoard,
    required this.onRideOn,
  });

  final ActiveMeetPoint meetPoint;
  final List<ArrivalRow> rows;
  final bool isLead;
  final double? myLat;
  final double? myLng;
  final VoidCallback onOpenBoard;
  final VoidCallback onRideOn;

  @override
  Widget build(BuildContext context) {
    final arrived = rows.where((r) => r.state == ArrivalState.arrived).length;
    final total = rows.length;
    String distPart = '';
    if (myLat != null && myLng != null && (myLat != 0 || myLng != 0)) {
      final d = GeoMath.haversine(myLat!, myLng!, meetPoint.lat, meetPoint.lng);
      if (d.isFinite) {
        distPart = d < 1000 ? '${d.round()} m · ' : '${(d / 1000).toStringAsFixed(1)} km · ';
      }
    }
    final sub = meetPoint.fallbackWait
        ? '${distPart}Lead will wait ahead · $arrived/$total here'
        : '$distPart$arrived/$total here';
    return _CardShell(
      key: const Key('rt_meet_active_card'),
      borderColor: AppTheme.brand,
      backgroundColor: AppTheme.card,
      icon: Icons.flag_rounded,
      iconColor: AppTheme.brand,
      title: 'Meet: ${meetPoint.placeName}',
      subtitle: sub,
      actions: [
        _gloveButton(
          key: const Key('rt_meet_board_btn'),
          label: 'Board',
          onPressed: onOpenBoard,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
        if (isLead)
          _gloveButton(
            key: const Key('rt_meet_ride_on_btn'),
            label: 'Ride on',
            onPressed: onRideOn,
            bg: AppTheme.brand,
            fg: AppTheme.onPrimary,
          ),
      ],
    );
  }
}

class _GroupSplitCard extends StatelessWidget {
  const _GroupSplitCard({
    required this.split,
    required this.isLead,
    required this.onSetMeet,
    required this.onDismiss,
  });

  final SplitMeetSuggestion split;
  final bool isLead;
  final VoidCallback onSetMeet;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      key: const Key('rt_split_card'),
      borderColor: AppTheme.warnBorder,
      backgroundColor: AppTheme.card,
      icon: Icons.alt_route_rounded,
      iconColor: AppTheme.warnText,
      title: 'Group split',
      subtitle: 'Regroup ahead: ${split.placeName}',
      actions: [
        if (isLead)
          _gloveButton(
            key: const Key('rt_split_set_meet_btn'),
            label: 'Set meet point',
            onPressed: onSetMeet,
            bg: AppTheme.brand,
            fg: AppTheme.onPrimary,
          ),
        _gloveButton(
          key: const Key('rt_split_dismiss_btn'),
          label: 'OK',
          onPressed: onDismiss,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _LeadBehindCard extends StatelessWidget {
  const _LeadBehindCard({
    required this.notice,
    required this.onSetMeetPoint,
    required this.onDismiss,
  });

  final LeadBehindNotice notice;
  final VoidCallback onSetMeetPoint;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final gapLabel = notice.gapM < 1000
        ? '${notice.gapM.round()} m back'
        : '${(notice.gapM / 1000).toStringAsFixed(1)} km back';
    return _CardShell(
      key: const Key('rt_lead_behind_card'),
      borderColor: AppTheme.warnBorder,
      backgroundColor: AppTheme.card,
      icon: Icons.groups_rounded,
      iconColor: AppTheme.warnText,
      title: '${notice.riderFirstName} falling behind',
      subtitle: gapLabel,
      actions: [
        _gloveButton(
          key: const Key('rt_behind_meet_btn'),
          label: 'Set meet point',
          onPressed: onSetMeetPoint,
          bg: AppTheme.brand,
          fg: AppTheme.onPrimary,
        ),
        _gloveButton(
          key: const Key('rt_behind_ok_btn'),
          label: 'OK',
          onPressed: onDismiss,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _RearCalmCard extends StatelessWidget {
  const _RearCalmCard({required this.notice, required this.onDismiss});

  final RearCalmNotice notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final sub = notice.meetPlaceName != null && notice.meetPlaceName!.isNotEmpty
        ? 'Group knows where you are · Next meet: ${notice.meetPlaceName}'
        : 'Group knows where you are';
    return _CardShell(
      key: const Key('rt_rear_calm_card'),
      borderColor: AppTheme.success,
      backgroundColor: AppTheme.card,
      icon: Icons.verified_user_outlined,
      iconColor: AppTheme.success,
      title: 'No rush',
      subtitle: sub,
      actions: [
        _gloveButton(
          key: const Key('rt_rear_calm_ok_btn'),
          label: 'Got it',
          onPressed: onDismiss,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _RoadAheadSummaryCard extends StatelessWidget {
  const _RoadAheadSummaryCard({required this.data, required this.onDismiss});

  final RoadAheadSummaryCardData data;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      key: const Key('rt_road_ahead_card'),
      borderColor: AppTheme.warnBorder,
      backgroundColor: AppTheme.card,
      icon: Icons.warning_amber_rounded,
      iconColor: AppTheme.warnText,
      title: data.title,
      subtitle: data.subtitle,
      actions: [
        _gloveButton(
          key: const Key('rt_road_ahead_ok_btn'),
          label: 'OK',
          onPressed: onDismiss,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

class _GroupFuelStopCard extends StatelessWidget {
  const _GroupFuelStopCard({
    required this.data,
    required this.onRouteGroup,
    required this.onDismiss,
  });

  final GroupFuelStopCardData data;
  final VoidCallback onRouteGroup;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      key: Key(data.isForLead ? 'rt_fuel_lead_card' : 'rt_fuel_all_card'),
      borderColor: AppTheme.warnBorder,
      backgroundColor: AppTheme.card,
      icon: Icons.local_gas_station_rounded,
      iconColor: AppTheme.warnText,
      title: data.title,
      subtitle: data.subtitle,
      actions: [
        if (data.isForLead)
          _gloveButton(
            key: const Key('rt_fuel_route_group_btn'),
            label: 'Route group',
            onPressed: onRouteGroup,
            bg: AppTheme.brand,
            fg: AppTheme.onPrimary,
          ),
        _gloveButton(
          key: const Key('rt_fuel_dismiss_btn'),
          label: data.isForLead ? 'Not now' : 'OK',
          onPressed: onDismiss,
          bg: AppTheme.surfaceAlt,
          fg: AppTheme.text,
          borderColor: AppTheme.borderStrong,
        ),
      ],
    );
  }
}

/// Board 4 (`MeetSet`): snaps within 300 m to the safest category (FUEL -> FOOD -> REST -> PARKING)
/// or defaults to `"Lead will wait ahead"`, with >= 64 px Set Meet Point button.
Future<MeetPointSnapCandidate?> showMeetPointSetSheet(
  BuildContext context, {
  required double lat,
  required double lng,
  required MeetPointSnapCandidate initialCandidate,
  Iterable<PlacePoi> nearbyPlaces = const [],
}) {
  final options = <MeetPointSnapCandidate>[initialCandidate];
  if (!initialCandidate.fallbackWait) {
    options.add(
      MeetPointSnapCandidate(
        lat: lat,
        lng: lng,
        placeName: MeetPointSnapper.fallbackLabel,
        category: 'LEAD_WAIT',
        fallbackWait: true,
        snappedDistanceM: 0,
      ),
    );
  }
  for (final p in nearbyPlaces) {
    if (p.category != PoiCategory.fuel &&
        p.category != PoiCategory.ev &&
        p.category != PoiCategory.food &&
        p.category != PoiCategory.stay &&
        p.category != PoiCategory.toilet &&
        p.category != PoiCategory.viewpoint) {
      continue;
    }
    final d = GeoMath.haversine(lat, lng, p.lat, p.lng);
    if (d > MeetPointSnapper.snapRadiusM) continue;
    final name = p.displayName;
    final duplicate = options.any((o) => o.placeName == name && !o.fallbackWait);
    if (!duplicate && options.length < 4) {
      options.add(
        MeetPointSnapCandidate(
          lat: p.lat,
          lng: p.lng,
          placeName: name,
          category: switch (p.category) {
            PoiCategory.fuel || PoiCategory.ev => 'FUEL',
            PoiCategory.food => 'FOOD',
            PoiCategory.stay => 'REST',
            PoiCategory.toilet || PoiCategory.viewpoint => 'PARKING',
            _ => 'PARKING',
          },
          fallbackWait: false,
          snappedDistanceM: d,
        ),
      );
    }
  }

  return showModalBottomSheet<MeetPointSnapCandidate>(
    context: context,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      var picked = initialCandidate;
      return StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Set meeting point',
                  style: TextStyle(color: AppTheme.text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  picked.fallbackWait
                      ? 'No fuel, food, rest or parking within 300 m — using Lead will wait ahead.'
                      : 'Snapped within 300 m (${picked.snappedDistanceM.round()} m away · ${picked.category})',
                  style: TextStyle(color: AppTheme.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                for (final opt in options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: picked == opt ? AppTheme.accentSoft : AppTheme.card,
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        leading: Icon(
                          opt.fallbackWait ? Icons.person_pin_circle_rounded : Icons.place_rounded,
                          color: picked == opt ? AppTheme.brand : AppTheme.muted,
                        ),
                        title: Text(
                          opt.placeName,
                          style: TextStyle(color: AppTheme.text, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          opt.fallbackWait ? 'Pin where Lead is waiting' : '${opt.category} · ${opt.snappedDistanceM.round()} m',
                          style: TextStyle(color: AppTheme.muted, fontSize: 12),
                        ),
                        trailing: picked == opt ? Icon(Icons.check_circle_rounded, color: AppTheme.brand) : null,
                        onTap: () => setModalState(() => picked = opt),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                _gloveButton(
                  key: const Key('rt_confirm_meet_btn'),
                  label: 'Set meet point',
                  onPressed: () => Navigator.of(ctx).pop(picked),
                  bg: AppTheme.brand,
                  fg: AppTheme.onPrimary,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Board 6 (`MeetBoard`): shows who has arrived (`<= 150 m`) vs on the way.
/// Asks ONCE before clearing if Lead taps "Ride on" while riders are still en route.
Future<void> showMeetArrivalBoardSheet(
  BuildContext context, {
  required ActiveMeetPoint meetPoint,
  required List<ArrivalRow> rows,
  required bool isLead,
  required VoidCallback onConfirmRideOn,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      var confirmWaitOnce = false;
      final arrived = rows.where((r) => r.state == ArrivalState.arrived).length;
      final enRoute = rows.where((r) => r.state == ArrivalState.riding).length;
      return StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Meet: ${meetPoint.placeName}',
                  style: TextStyle(color: AppTheme.text, fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '$arrived of ${rows.length} arrived',
                  style: TextStyle(color: AppTheme.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => Divider(color: AppTheme.border, height: 1),
                    itemBuilder: (_, idx) {
                      final r = rows[idx];
                      final status = switch (r.state) {
                        ArrivalState.arrived => 'Arrived',
                        ArrivalState.riding => r.distanceM == null
                            ? 'On the way'
                            : 'On the way · ${r.distanceM! < 1000 ? '${r.distanceM!.round()} m' : '${(r.distanceM! / 1000).toStringAsFixed(1)} km'}',
                        ArrivalState.notStarted => 'Offline',
                      };
                      final statusColor = switch (r.state) {
                        ArrivalState.arrived => AppTheme.success,
                        ArrivalState.riding => AppTheme.brand,
                        ArrivalState.notStarted => AppTheme.muted,
                      };
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                r.name,
                                style: TextStyle(color: AppTheme.text, fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                            ),
                            Text(
                              status,
                              style: TextStyle(color: statusColor, fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (confirmWaitOnce) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.warnTint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.warnBorder),
                    ),
                    child: Text(
                      '$enRoute ${enRoute == 1 ? 'rider is' : 'riders are'} still on the way. Tap Ride on again to leave anyway.',
                      style: TextStyle(color: AppTheme.text, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
                if (isLead) ...[
                  const SizedBox(height: 12),
                  _gloveButton(
                    key: const Key('rt_board_ride_on_btn'),
                    label: confirmWaitOnce ? 'Confirm ride on' : 'Ride on',
                    onPressed: () {
                      if (!confirmWaitOnce && MeetPointSnapper.hasEnRouteRiders(rows)) {
                        setModalState(() => confirmWaitOnce = true);
                        return;
                      }
                      Navigator.of(ctx).pop();
                      onConfirmRideOn();
                    },
                    bg: confirmWaitOnce ? AppTheme.warning : AppTheme.brand,
                    fg: AppTheme.onPrimary,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Board 9 (`Spread`): shows distances/gaps ONLY (`"Lead"`, `"420 m behind"`),
/// NEVER showing speeds (`km/h` or `mph`) anywhere.
Future<void> showGroupSpreadSheet(
  BuildContext context, {
  required GroupSpreadSummary summary,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Group spread',
                    style: TextStyle(color: AppTheme.text, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  summary.spreadLabel,
                  style: TextStyle(
                    color: summary.isStretched ? AppTheme.warnText : AppTheme.brand,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: summary.members.length,
                separatorBuilder: (_, _) => Divider(color: AppTheme.border, height: 1),
                itemBuilder: (_, idx) {
                  final m = summary.members[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m.firstName,
                            style: TextStyle(color: AppTheme.text, fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          m.gapLabel,
                          style: TextStyle(
                            color: m.isLead ? AppTheme.brand : AppTheme.muted,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
