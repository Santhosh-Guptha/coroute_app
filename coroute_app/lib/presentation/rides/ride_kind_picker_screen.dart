import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/feature_flags_service.dart';
import '../../domain/ride/ride_kind.dart';
import '../commute/commute_screen.dart';
import '../trip_planner/trip_planner_screen.dart';
import '../widgets/feature_switch.dart';

/// v3.57.7 "New ride: what kind of ride is it?" (design board 1). Each kind has its own planner, alerts and routing
/// (domain/ride/ride_kind.dart). SOS, crash detection and emergency texts are on in every kind.
class RideKindPickerScreen extends StatelessWidget {
  /// Text shared to CoRoute (a maps link): handed to the planner of the kind picked.
  final String? sharedText;
  const RideKindPickerScreen({super.key, this.sharedText});

  /// v3.62 wave 3: with `redesignV362` on, the one-page planner (Trip_OnePage) opens instead: the kinds are chips on
  /// that page. [loneWolfNow] opens it as "Lone wolf, right now" (Trip_RideAloneNow). Off, nothing changes.
  static Future<void> open(BuildContext context, {String? sharedText, bool loneWolfNow = false}) => context.featureOnNow(FeatureFlagsService.redesignV362Flag)
      ? Navigator.of(context).push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: 'map/planner'),
          builder: (_) => TripPlannerScreen(sharedText: sharedText, loneWolfNow: loneWolfNow),
        ))
      : Navigator.of(context).push(
          MaterialPageRoute<void>(settings: const RouteSettings(name: '/ride/new'), builder: (_) => RideKindPickerScreen(sharedText: sharedText)),
        );

  static IconData iconOf(RideKind k) => switch (k) {
        RideKind.together => Icons.groups_rounded,
        RideKind.meetup => Icons.merge_rounded,
        RideKind.destination => Icons.place_rounded,
        RideKind.commute => Icons.work_outline_rounded,
        RideKind.long => Icons.terrain_rounded,
      };

  void _pick(BuildContext context, RideKind k) {
    if (k == RideKind.commute) {
      Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: '/ride/commute'), builder: (_) => const CommuteScreen()));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      // Round 7: no edge-swipe back over the planner map (see AppMotion.noSwipeRoutePrefix).
      settings: const RouteSettings(name: 'map/planner'),
      builder: (_) => TripPlannerScreen(sharedText: sharedText, rideKind: k),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: DsScreenHeader(title: 'New ride', subtitle: 'Alone or with friends: pick a kind', onBack: () => Navigator.of(context).maybePop()),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: RideKindPolicy.pickerOrder.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final k = RideKindPolicy.pickerOrder[i];
                return DsCard(
                  key: ValueKey('ride_kind_${k.wire}'),
                  onTap: () => _pick(context, k),
                  semanticsLabel: '${k.label}. ${k.subtitle}',
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: i == 0 ? AppTheme.primarySoft : AppTheme.soft, borderRadius: BorderRadius.circular(14)),
                      child: Icon(iconOf(k), color: i == 0 ? AppTheme.primary : AppTheme.text),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(k.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(k.subtitle, style: AppText.label),
                      ]),
                    ),
                    Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                  ]),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Center(child: Text('SOS, crash detection and emergency texts are on in every ride.', style: AppText.caption, textAlign: TextAlign.center)),
          ),
        ]),
      ),
    );
  }
}
