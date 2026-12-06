import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/local/saved_map_pack_store.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feed_service.dart';
import '../../data/services/garage_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/trips/trip_plan.dart';
import '../account/edit_profile_screen.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../feed/feed_screen.dart' show FeedScreen, FeedTab;
import '../garage/garage_screen.dart';
import '../ride/fuel_sheet.dart';
import '../settings/map_around_me_sheet.dart';
import '../trips/trip_page_screen.dart';
import '../widgets/feature_switch.dart';
import 'device_safety_facts.dart';

/// One unfinished setup task shown in [HomeNextStepsCard].
class NextStepItem {
  final String id;
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final FutureOr<void> Function(BuildContext context) onFix;

  const NextStepItem({
    required this.id,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onFix,
  });
}

/// Compact "Next steps" checklist card on Home when `homeNextSteps` is ON and no ride is active.
/// Shows at most 3 unfinished items from phone state; each item can be fixed in 1 tap or hidden persistently.
class HomeNextStepsCard extends StatefulWidget {
  final bool? emergencyContactSetOverride;
  final bool? medicalIdSetOverride;
  final bool? garageBikeAddedOverride;
  final bool? permissionsOkOverride;
  final TripSummary? plannedTripNeedingMapOverride;
  final bool? fuelSetOverride;

  const HomeNextStepsCard({
    super.key,
    this.emergencyContactSetOverride,
    this.medicalIdSetOverride,
    this.garageBikeAddedOverride,
    this.permissionsOkOverride,
    this.plannedTripNeedingMapOverride,
    this.fuelSetOverride,
  });

  static const String prefsHiddenKey = 'coroute_home_next_steps_hidden_v1';
  static const int maxVisibleItems = 3;

  @override
  State<HomeNextStepsCard> createState() => _HomeNextStepsCardState();
}

class _HomeNextStepsCardState extends State<HomeNextStepsCard> {
  Set<String> _hidden = const {};
  Set<String> _savedPackTripIds = const {};
  DeviceSafetyFacts _facts = DeviceSafetyFacts.last ?? const DeviceSafetyFacts();
  bool _garageLoaded = GarageService.shared.isLoaded;
  int _garageBikeCount = GarageService.shared.bikesNotifier.value.length;

  @override
  void initState() {
    super.initState();
    GarageService.shared.bikesNotifier.addListener(_onGarage);
    unawaited(_loadState());
  }

  @override
  void dispose() {
    GarageService.shared.bikesNotifier.removeListener(_onGarage);
    super.dispose();
  }

  void _onGarage() {
    if (!mounted) return;
    setState(() {
      _garageLoaded = GarageService.shared.isLoaded;
      _garageBikeCount = GarageService.shared.bikesNotifier.value.length;
    });
  }

  Future<void> _loadState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hidden = prefs.getStringList(HomeNextStepsCard.prefsHiddenKey)?.toSet() ?? const <String>{};
      final packs = await SavedMapPackStore.loadAll();
      final packTrips = {
        for (final p in packs)
          if (p.tripId != null && p.tripId!.isNotEmpty) p.tripId!,
      };
      if (!GarageService.shared.isLoaded && widget.garageBikeAddedOverride == null) {
        await GarageService.shared.load();
      }
      if (!mounted) return;
      final facts = await DeviceSafetyFacts.load(context);
      if (!mounted) return;
      setState(() {
        _hidden = hidden;
        _savedPackTripIds = packTrips;
        _facts = facts;
        _garageLoaded = GarageService.shared.isLoaded;
        _garageBikeCount = GarageService.shared.bikesNotifier.value.length;
      });
    } catch (_) {}
  }

  Future<void> _hide(String id) async {
    final next = {..._hidden, id};
    setState(() => _hidden = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(HomeNextStepsCard.prefsHiddenKey, next.toList());
    } catch (_) {}
  }

  List<NextStepItem> _buildItems(BuildContext context) {
    final auth = context.watch<AuthService?>();
    final plans = context.watch<TripPlansService?>();

    final emergencySet = widget.emergencyContactSetOverride ?? ((auth?.emergencyContact ?? '').trim().length >= 7);
    final medicalSet = widget.medicalIdSetOverride ??
        ((auth?.bloodGroup ?? '').isNotEmpty || (auth?.medicalNotes ?? '').isNotEmpty || (auth?.allergies ?? '').isNotEmpty);
    final permissionsOk = widget.permissionsOkOverride ?? (!_facts.preRideDue && _facts.nearbyOk);
    final bikeAdded = widget.garageBikeAddedOverride ?? (!_garageLoaded || _garageBikeCount > 0);
    // v3.62 community feed: a rider in no community yet (crew list loaded and empty) is shown Upcoming trips, last.
    final crews = context.watch<CrewsService?>();
    final noCommunity = FeedService.communityOn && crews != null && crews.loaded && crews.crews.isEmpty;

    TripSummary? missingMapTrip = widget.plannedTripNeedingMapOverride;
    if (missingMapTrip == null && plans != null && plans.upcoming.isNotEmpty) {
      for (final t in plans.upcoming) {
        if (!_savedPackTripIds.contains(t.tripId)) {
          missingMapTrip = t;
          break;
        }
      }
    }

    final candidates = <NextStepItem>[
      if (!emergencySet)
        NextStepItem(
          id: 'emergency_contact',
          icon: Icons.contact_phone_outlined,
          title: 'Add emergency & guardian contact',
          subtitle: 'Used for SOS alerts and offline live check-ins.',
          actionLabel: 'Add',
          onFix: (ctx) => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const EditProfileScreen())),
        ),
      if (!medicalSet)
        NextStepItem(
          id: 'medical_id',
          icon: Icons.medical_information_outlined,
          title: 'Add Medical ID',
          subtitle: 'Shows blood group and allergies during SOS.',
          actionLabel: 'Set up',
          onFix: (ctx) => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const EditProfileScreen())),
        ),
      if (!permissionsOk)
        NextStepItem(
          id: 'permissions',
          icon: Icons.health_and_safety_outlined,
          title: 'Check safety permissions',
          subtitle: 'Location, nearby devices, and battery checks.',
          actionLabel: 'Review',
          onFix: (ctx) => PreRidePhoneCheckScreen.open(ctx),
        ),
      if (missingMapTrip != null)
        NextStepItem(
          id: 'planned_offline_map',
          icon: Icons.download_for_offline_outlined,
          title: 'Save offline map for ${missingMapTrip.name}',
          subtitle: 'Keep navigation ready in no-signal zones.',
          actionLabel: 'Save',
          onFix: (ctx) {
            final t = missingMapTrip!;
            if (t.tripId.isNotEmpty) {
              TripPageScreen.open(ctx, t.tripId);
            } else {
              MapAroundMeSheet.show(ctx);
            }
          },
        ),
      if (!bikeAdded)
        NextStepItem(
          id: 'garage_bike',
          icon: Icons.two_wheeler_outlined,
          title: 'Add your bike in Garage',
          subtitle: 'Enables tank range and service reminders.',
          actionLabel: 'Add',
          onFix: (ctx) => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const GarageScreen())),
        ),
      if (widget.fuelSetOverride == false)
        NextStepItem(
          id: 'fuel_range',
          icon: Icons.local_gas_station_outlined,
          title: 'Set tank fuel range',
          subtitle: 'Get timely fuel stop alerts on rides.',
          actionLabel: 'Set',
          onFix: (ctx) => showFuelSheet(ctx, configure: true),
        ),
      if (noCommunity)
        NextStepItem(
          id: 'feed_upcoming_trips',
          icon: Icons.event_rounded,
          title: 'Find rides to join',
          subtitle: 'Upcoming trips from riding communities near you.',
          actionLabel: 'Open',
          onFix: (ctx) => FeedScreen.open(ctx, tab: FeedTab.trips),
        ),
    ];

    return [
      for (final item in candidates)
        if (!_hidden.contains(item.id)) item,
    ].take(HomeNextStepsCard.maxVisibleItems).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (!context.featureOn('homeNextSteps')) return const SizedBox.shrink();
    final activeRideId = context.select<ConvoyService?, String?>((c) => c?.activeGroupId);
    if (activeRideId != null) return const SizedBox.shrink();

    final items = _buildItems(context);
    if (items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: DsCard(
        key: const Key('home_next_steps_card'),
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.checklist_rtl_rounded, size: 18, color: AppTheme.accentText),
                const SizedBox(width: Space.s8),
                Expanded(
                  child: Text(
                    'Next steps',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.title.copyWith(fontSize: 15),
                  ),
                ),
                Text(
                  '${items.length} left',
                  style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: Space.s8),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) Divider(height: 12, color: AppTheme.border),
              _NextStepRow(
                item: items[i],
                onFix: () => items[i].onFix(context),
                onHide: () => _hide(items[i].id),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NextStepRow extends StatelessWidget {
  final NextStepItem item;
  final VoidCallback onFix;
  final VoidCallback onHide;

  const _NextStepRow({
    required this.item,
    required this.onFix,
    required this.onHide,
  });

  @override
  Widget build(BuildContext context) {
    // Stack the buttons under the text at large text, and on narrow cards with enlarged text (320 dp at x1.3 overflowed
    // by 7 px once homeNextSteps became ON by default, 3 Dec 2026).
    return LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final compact = scale >= 1.5 || (scale > 1.1 && box.maxWidth < 300);
      return _build(context, compact);
    });
  }

  Widget _build(BuildContext context, bool compactScale) {
    final body = InkWell(
      onTap: onFix,
      borderRadius: Radii.smAll,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.title,
              // v3.62 QA: titles were cut with "..." at text x1.3: two lines always.
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.body.copyWith(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            Text(
              item.subtitle,
              maxLines: compactScale || MediaQuery.textScalerOf(context).scale(1) > 1.1 ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption,
            ),
          ],
        ),
      ),
    );
    final fixBtn = TextButton(
      key: ValueKey('next_step_fix_${item.id}'),
      onPressed: onFix,
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 10)),
      child: Text(item.actionLabel),
    );
    final hideBtn = TextButton(
      key: ValueKey('next_step_hide_${item.id}'),
      onPressed: onHide,
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppTheme.muted, padding: const EdgeInsets.symmetric(horizontal: 8)),
      child: const Text('Hide'),
    );

    if (compactScale) {
      return Column(
        key: ValueKey('next_step_${item.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Icon(item.icon, size: 20, color: AppTheme.accentText),
              ),
              const SizedBox(width: Space.s12),
              Expanded(child: body),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [hideBtn, fixBtn],
          ),
        ],
      );
    }

    return Row(
      key: ValueKey('next_step_${item.id}'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(item.icon, size: 20, color: AppTheme.accentText),
        const SizedBox(width: Space.s12),
        Expanded(child: body),
        fixBtn,
        hideBtn,
      ],
    );
  }
}
