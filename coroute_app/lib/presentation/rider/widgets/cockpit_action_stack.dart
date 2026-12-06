import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/config/feature_gates.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ui.dart';
import '../../widgets/sheet_coordinator.dart';
import '../../../data/models/convoy_model.dart';
import '../../../data/models/rider_model.dart';
import '../../../data/models/route_essential.dart';
import '../../../data/models/stop_point_model.dart';
import '../../../data/services/phone_call_service.dart';
import '../../../data/services/route_essentials_service.dart';
import '../../../domain/fuel/group_fuel_consensus.dart';
import '../../../domain/notify/status_text.dart';
import '../../../domain/places/fuel_ahead.dart';
import '../../../domain/places/fuel_match.dart';
import '../../../domain/ride/ride_facts.dart';
import '../../../domain/route/route_plan.dart';
import '../../../domain/tracking/geo_math.dart';
import '../../ride/navigate_to.dart';

/// Floating right-side action stack in the motorcycle cockpit.
///
/// Ergonomically optimized for handlebar phone mounts:
/// - Constrained to prioritize and display at most 1 primary action capsule with
///   horizontal swipe and tap-to-next pagination to prevent covering the map.
/// - Touch targets are upscaled for leather motorcycle gloves (SideFuelButton >= 56 dp,
///   StationRow button >= 48 dp).
/// - Integrates [FeatureGates.isUnlocked] for [Feature.sunlightHudMode] high-contrast outdoor styling.
class CockpitActionStack extends StatefulWidget {
  final ConvoyModel convoy;
  final RiderModel me;
  final RouteEssentialsService? essentialsService;
  final double? estimatedUsableKm;
  final bool fuelNotTracked;
  final bool isLead;
  final Function(RouteEssential station)? onAddStationStop;
  final Future<bool> Function(RouteEssential station)? onAddGroupFuelStop;
  final Function(StopPointModel stop)? onAcceptStopSuggestion;
  final Function(double lat, double lng)? onFocusLocation;
  final VoidCallback? onOpenFuelSheet;
  final VoidCallback? onOpenStopsSheet;
  final BikeFuelType? fuelType;
  final List<FuelStop>? matchedFuelStops;
  final bool Function(String placeId)? isStationClosed;

  const CockpitActionStack({
    super.key,
    required this.convoy,
    required this.me,
    this.essentialsService,
    this.estimatedUsableKm,
    this.fuelNotTracked = false,
    required this.isLead,
    this.onAddStationStop,
    this.onAddGroupFuelStop,
    this.onAcceptStopSuggestion,
    this.onFocusLocation,
    this.onOpenFuelSheet,
    this.onOpenStopsSheet,
    this.fuelType,
    this.matchedFuelStops,
    this.isStationClosed,
  });

  @override
  State<CockpitActionStack> createState() => _CockpitActionStackState();
}

class _CockpitActionStackState extends State<CockpitActionStack> {
  int _currentIndex = 0;
  double _dragOffset = 0;
  bool _isShowingSheet = false;

  void _nextCapsule(int total) {
    if (total <= 1) return;
    setState(() {
      _currentIndex = (_currentIndex + 1) % total;
    });
    HapticFeedback.lightImpact();
  }

  void _prevCapsule(int total) {
    if (total <= 1) return;
    setState(() {
      _currentIndex = (_currentIndex - 1 + total) % total;
    });
    HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final isSunlightHud = FeatureGates.isUnlocked(Feature.sunlightHudMode);
    final items = <Widget>[];

    // 0. Active SOS Distress Alert (Highest Priority - Gateway or Offline P2P Mesh)
    for (final alert in widget.convoy.activeAlerts) {
      if (alert.userId == widget.me.userId || alert.resolved) continue;
      // v3.62 QA5: "QA Captain" is not just "QA". v3.62 review: the full safety name (as the gateway), never "Chandrase.".
      final safetyName = StatusText.safetyName(alert.userName);
      final who = safetyName.isEmpty ? 'A rider' : safetyName;
      final distM = (widget.me.lat != 0 && widget.me.lng != 0 && alert.lat != 0 && alert.lng != 0)
          ? GeoMath.haversine(widget.me.lat, widget.me.lng, alert.lat, alert.lng)
          : null;
      final distText = distM != null ? ' · ${formatDistanceRounded(distM)} away' : '';
      final isMeshAlert = alert.alertId.startsWith('mesh_');
      final sourceTag = isMeshAlert ? ' (via Bluetooth)' : '';

      items.add(
        _ActionPill(
          icon: Icons.emergency_rounded,
          iconColor: Colors.white,
          accentColor: AppTheme.sos,
          title: 'SOS: $who$sourceTag',
          subtitle: '${alert.alertType}$distText · Tap to locate',
          onTap: () {
            HapticFeedback.heavyImpact();
            if (widget.onFocusLocation != null && alert.lat != 0 && alert.lng != 0) {
              widget.onFocusLocation!(alert.lat, alert.lng);
            }
          },
        ),
      );
      break; // Display top critical alert first
    }

    // 0b. Phone Call in Progress (Safely pauses intercom mic & warns rider)
    final phoneCall = context.watch<PhoneCallService?>();
    if (phoneCall?.isCallActive == true) {
      items.add(
        _ActionPill(
          icon: Icons.phone_in_talk_rounded,
          iconColor: Colors.white,
          accentColor: AppTheme.brand,
          title: 'Call in progress',
          subtitle: 'Intercom mic paused · Safety alerts still play',
          onTap: () {
            HapticFeedback.lightImpact();
          },
        ),
      );
    }

    // 1. Fuel Alert / Nearest Station Check (Forward On-Route Stations Only)
    final usableKm = widget.estimatedUsableKm;
    final essentials = widget.essentialsService;
    final progressM = essentials?.progressM ?? 0;

    // Update essentials with active route line and rider telemetry for forward projection
    essentials?.setRiderTelemetry(
      routeLine: widget.convoy.routeLine,
      headingDeg: widget.me.heading,
      lat: widget.me.lat,
      lng: widget.me.lng,
    );
    final isEv = widget.fuelType == BikeFuelType.ev;
    final expectedCategory = isEv ? 'EV' : 'FUEL';
    final rawEssentialsFuel = essentials?.onRouteStationsAhead(expectedCategory: expectedCategory) ??
        essentials?.upcoming.where((e) => e.category == expectedCategory || (expectedCategory == 'FUEL' && e.category == 'EV' && isEv)).toList() ??
        const <RouteEssential>[];
    final mergedFuel = <RouteEssential>[];
    final seenStations = <String>{};
    bool isClosed(String id) => widget.isStationClosed?.call(id) ?? false;
    for (final s in widget.matchedFuelStops ?? const <FuelStop>[]) {
      if (isClosed(s.poi.id)) continue;
      final coordKey = '${s.poi.lat.toStringAsFixed(4)},${s.poi.lng.toStringAsFixed(4)}';
      if (!seenStations.add(s.poi.id) || !seenStations.add(coordKey)) continue;
      mergedFuel.add(RouteEssential(
        placeId: s.poi.id,
        visitId: s.poi.id,
        name: s.poi.displayName,
        category: expectedCategory,
        source: 'OpenStreetMap',
        lat: s.poi.lat,
        lng: s.poi.lng,
        routePositionM: progressM + s.distanceKm * 1000,
        entryM: s.alongM,
        exitM: s.alongM + s.offM,
        accessDistanceM: s.offM,
        detourDistanceM: s.offM * 2,
        detourDurationS: (s.offM * 2 / 8.33).round(),
        openingHours: s.poi.tags['opening_hours'],
        isCoco: (s.poi.tags['fuel:coco'] == 'yes' || s.poi.tags['coco'] == 'yes'),
        operatorName: s.poi.tags['operator'] ?? s.poi.tags['brand'],
        priority: s.confirmed ? 1 : 2,
      ));
    }
    for (final st in rawEssentialsFuel) {
      if (isClosed(st.placeId)) continue;
      final coordKey = '${st.lat.toStringAsFixed(4)},${st.lng.toStringAsFixed(4)}';
      if (!seenStations.add(st.placeId) || !seenStations.add(coordKey)) continue;
      mergedFuel.add(st);
    }
    final allFuel = mergedFuel;
    final nearestStation = allFuel.isNotEmpty ? allFuel.first : null;
    final fuelAheadM = nearestStation != null
        ? ((nearestStation.routePositionM > progressM)
            ? (nearestStation.routePositionM - progressM)
            : (widget.me.lat != 0 && widget.me.lng != 0
                ? GeoMath.haversine(widget.me.lat, widget.me.lng, nearestStation.lat, nearestStation.lng)
                : nearestStation.accessDistanceM))
        : null;
    final fuelAheadKm = (fuelAheadM != null && fuelAheadM > 0) ? fuelAheadM / 1000 : null;

    // Strict rule: Fuel alert is represented exclusively by the dedicated small red popup
    // (_SideFuelButton) on the right handlebar stack. No upper duplicate card is added to items.
    final isLowFuel = usableKm != null && (usableKm <= 50.0 || (fuelAheadKm != null && fuelAheadKm > usableKm));

    if (!widget.convoy.isSolo) {
  // 1b. Remaining Convoy Members Alert: Display when a teammate is diverting for fuel
      for (final rider in widget.convoy.riders.values) {
        if (rider.userId == widget.me.userId) continue;
        final isDivertingFuel = rider.statusReason == 'FUELING' ||
            (rider.fuelUsableKm != null && rider.fuelUsableKm!.isFinite && rider.fuelUsableKm! >= 0 && rider.fuelUsableKm! <= 30.0);
        if (isDivertingFuel) {
          final who = StatusText.safetyNameOr(rider.name, 'A rider');
          final rangeNote = rider.fuelUsableKm != null ? ' (${rider.fuelUsableKm!.round()} km left)' : '';
          items.add(
            _ActionPill(
              icon: Icons.local_gas_station_rounded,
              iconColor: Colors.white,
              accentColor: AppTheme.warnText,
              title: '$who · going for fuel', // v3.60.0 review (D-3): sentence case
              subtitle: rider.statusMessage.isNotEmpty
                  ? '${rider.statusMessage} · Tap to locate'
                  : 'Refuelling$rangeNote · Tap to locate or regroup',
              onTap: () {
                HapticFeedback.lightImpact();
                if (widget.onFocusLocation != null && rider.lat != 0 && rider.lng != 0) {
                  widget.onFocusLocation!(rider.lat, rider.lng);
                }
              },
            ),
          );
          break; // Display top diverting rider
        }
      }

      // 1c. Group Separation Alert: Moving away from group range (> 1.0 km separation)
      if (widget.me.role != 'LEAD') {
        final leadRider = widget.convoy.riders.values.where((r) => r.role == 'LEAD').firstOrNull;
        if (leadRider != null && leadRider.lat != 0 && widget.me.lat != 0) {
          final gapM = GeoMath.haversine(widget.me.lat, widget.me.lng, leadRider.lat, leadRider.lng);
          if (gapM > 1000) {
            items.add(
              _ActionPill(
                icon: Icons.groups_rounded,
                iconColor: Colors.white,
                accentColor: AppTheme.warnText,
                title: 'GROUP SEPARATION · ${formatDistanceRounded(gapM)}',
                subtitle: 'Group is ahead · Tap to find the lead',
                onTap: () {
                  HapticFeedback.lightImpact();
                  if (widget.onFocusLocation != null) {
                    widget.onFocusLocation!(leadRider.lat, leadRider.lng);
                  }
                },
              ),
            );
          }
        }
      }

      // 1d. Group Fuel Consensus (Tracks bottleneck motorcycle in the pack when alert is active)
      final consensus = GroupFuelConsensus.evaluate(
        convoy: widget.convoy,
        upcomingStations: allFuel,
        progressM: progressM,
      );

      if (consensus != null && (consensus.alertLead || consensus.lowestRangeKm <= 30.0) && consensus.bottleneckUserId != widget.me.userId) {
        final who = StatusText.safetyNameOr(consensus.bottleneckRiderName, 'A rider');
        final st = consensus.recommendedStation;
        final distStr = consensus.distanceToStationKm != null ? ' in ${consensus.distanceToStationKm!.toStringAsFixed(1)} km' : '';
        items.add(
          _ActionPill(
            icon: Icons.local_gas_station_rounded,
            iconColor: Colors.white,
            accentColor: AppTheme.warnText,
            title: 'GROUP FUEL · $who: ${consensus.lowestRangeKm.round()} km left',
            subtitle: st != null
                ? '${st.name}$distStr · Tap to add stop'
                : 'A rider is low on fuel · Tap to find a station',
            onTap: () {
              HapticFeedback.mediumImpact();
              _showFuelQuickSheet(
                context,
                usableKm: consensus.lowestRangeKm,
                stations: allFuel.take(8).toList(),
                progressM: progressM,
                riderLat: widget.me.lat,
                riderLng: widget.me.lng,
                essentialsService: widget.essentialsService,
                onAddStationStop: widget.onAddStationStop,
                onAddGroupFuelStop: widget.onAddGroupFuelStop,
                onOpenFuelSheet: widget.onOpenFuelSheet,
                fuelType: widget.fuelType,
                isStationClosed: widget.isStationClosed,
              );
            },
          ),
        );
      }

      // 2. Stop Suggestions from Convoy Members (Food, Coffee, Rest, etc.)
      final suggestions = widget.convoy.suggestedStops;
      for (final stop in suggestions.take(4)) {
        final IconData stopIcon;
        final Color stopColor;
        switch (stop.category.toUpperCase()) {
          case 'FOOD':
            stopIcon = Icons.restaurant_rounded;
            stopColor = AppTheme.warnText;
            break;
          case 'FUEL':
            stopIcon = Icons.local_gas_station_rounded;
            stopColor = AppTheme.sos;
            break;
          case 'SCENIC':
            stopIcon = Icons.photo_camera_rounded;
            stopColor = AppTheme.brand;
            break;
          default:
            stopIcon = Icons.local_cafe_rounded;
            stopColor = AppTheme.warnText;
            break;
        }

        final who = StatusText.safetyNameOr(stop.suggestedByName, 'A rider');
        final distM = (widget.me.lat != 0 && widget.me.lng != 0)
            ? GeoMath.haversine(widget.me.lat, widget.me.lng, stop.lat, stop.lng)
            : null;
        final distText = distM != null ? ' · ${formatDistanceRounded(distM)}' : '';

        items.add(
          _ActionPill(
            icon: stopIcon,
            iconColor: Colors.white,
            accentColor: stopColor,
            title: '$who: ${stop.name.isEmpty ? stop.category : stop.name}',
            subtitle: '${stop.category} stop suggested$distText · Tap to view',
            onTap: () {
              HapticFeedback.lightImpact();
              if (widget.onFocusLocation != null && stop.lat != 0 && stop.lng != 0) {
                widget.onFocusLocation!(stop.lat, stop.lng);
              }
              if (widget.onOpenStopsSheet != null) {
                widget.onOpenStopsSheet!();
              }
            },
          ),
        );
      }

      // 3. Lead Meeting Points / Meet Here
      final meetingStops = widget.convoy.plannedStops.where((s) => s.category == RoutePlan.meetingCategory);
      for (final meet in meetingStops.take(1)) {
        final distM = (widget.me.lat != 0 && widget.me.lng != 0)
            ? GeoMath.haversine(widget.me.lat, widget.me.lng, meet.lat, meet.lng)
            : null;
        final distText = distM != null ? ' · ${formatDistanceRounded(distM)}' : '';

        items.add(
          _ActionPill(
            icon: Icons.flag_rounded,
            iconColor: Colors.white,
            accentColor: AppTheme.accentText,
            title: 'MEET HERE · ${meet.name}',
            subtitle: 'Group meeting point$distText · Tap to view',
            onNavigate: (meet.lat != 0 || meet.lng != 0) ? () => navigateTo(meet.lat, meet.lng, label: meet.name) : null,
            onTap: () {
              HapticFeedback.lightImpact();
              if (widget.onFocusLocation != null && meet.lat != 0 && meet.lng != 0) {
                widget.onFocusLocation!(meet.lat, meet.lng);
              }
            },
          ),
        );
      }

      // 4. Convoy Rider Stopped with Reason (e.g. Puncture, Rest, Breakdown)
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final rider in widget.convoy.riders.values) {
        if (rider.userId == widget.me.userId || !RideFacts.hasPosition(rider)) continue;
        final isStopped = (nowMs - rider.lastSeenEpochMs < 300000) && rider.speedKmh < 5.0 && rider.statusReason.isNotEmpty;
        if (isStopped) {
          final who = StatusText.safetyNameOr(rider.name, 'A rider');
          final reason = rider.statusReason;
          final distM = (widget.me.lat != 0 && widget.me.lng != 0)
              ? GeoMath.haversine(widget.me.lat, widget.me.lng, rider.lat, rider.lng)
              : null;
          final distText = distM != null ? ' · ${formatDistanceRounded(distM)} away' : '';

          items.add(
            _ActionPill(
              icon: Icons.warning_amber_rounded,
              iconColor: Colors.white,
              accentColor: AppTheme.warnText,
              title: '$who stopped: $reason',
              subtitle: 'Rider stopped$distText · Tap to locate',
              onNavigate: () => navigateTo(rider.lat, rider.lng, label: who),
              onTap: () {
                HapticFeedback.lightImpact();
                if (widget.onFocusLocation != null) {
                  widget.onFocusLocation!(rider.lat, rider.lng);
                }
              },
            ),
          );
          break; // Only show 1 stopped rider alert at a time to prevent overflow
        }
      }

    }

    final fuelButton = _SideFuelButton(
      isLowFuel: isLowFuel,
      isEv: isEv,
      notTracked: widget.fuelNotTracked,
      usableKm: usableKm,
      nearestStationName: nearestStation?.name,
      nearestStationDistM: fuelAheadM,
      onTap: () {
        HapticFeedback.mediumImpact();
        _showFuelQuickSheet(
          context,
          usableKm: usableKm,
          stations: allFuel.take(8).toList(),
          progressM: progressM,
          riderLat: widget.me.lat,
          riderLng: widget.me.lng,
          essentialsService: widget.essentialsService,
          onAddStationStop: widget.onAddStationStop,
          onAddGroupFuelStop: widget.onAddGroupFuelStop,
          onOpenFuelSheet: widget.onOpenFuelSheet,
          fuelType: widget.fuelType,
          isStationClosed: widget.isStationClosed,
        );
      },
    );

    final count = items.length;
    final activeIdx = count == 0 ? 0 : (_currentIndex % count);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (count > 0) ...[
          if (count > 1) ...[
            Semantics(
              button: true,
              label: 'Switch alert ($count)',
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: isSunlightHud ? AppTheme.card : AppTheme.card.withAlpha(240),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: isSunlightHud ? AppTheme.border.withOpacity(0.9) : AppTheme.border,
                      width: isSunlightHud ? 2 : 1,
                    ),
                  ),
                  elevation: 2,
                  shadowColor: AppTheme.shadow.withOpacity(0.12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _nextCapsule(count),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${activeIdx + 1}/$count',
                              style: AppText.caption.copyWith(
                                fontWeight: FontWeight.w600,
                                color: AppTheme.accentText,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Next',
                              style: AppText.caption.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.text,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(Icons.chevron_right_rounded, size: 16, color: AppTheme.accentText),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          GestureDetector(
            onHorizontalDragUpdate: (details) {
              _dragOffset += details.primaryDelta ?? 0;
            },
            onHorizontalDragEnd: (details) {
              final vel = details.primaryVelocity ?? 0;
              if (vel < -80 || _dragOffset < -40) {
                _nextCapsule(count);
              } else if (vel > 80 || _dragOffset > 40) {
                _prevCapsule(count);
              }
              _dragOffset = 0;
            },
            child: items[activeIdx],
          ),
          const SizedBox(height: Space.s8),
        ],
        fuelButton,
      ],
    );
  }

  void _showFuelQuickSheet(
    BuildContext context, {
    double? usableKm,
    required List<RouteEssential> stations,
    required double progressM,
    double? riderLat,
    double? riderLng,
    RouteEssentialsService? essentialsService,
    Function(RouteEssential station)? onAddStationStop,
    Future<bool> Function(RouteEssential station)? onAddGroupFuelStop,
    VoidCallback? onOpenFuelSheet,
    BikeFuelType? fuelType,
    bool Function(String placeId)? isStationClosed,
  }) {
    if (_isShowingSheet) return;
    _isShowingSheet = true;

    final isSunlightHud = FeatureGates.isUnlocked(Feature.sunlightHudMode);
    final isLow = usableKm != null && usableKm <= 50;
    final isEv = fuelType == BikeFuelType.ev;
    final fuelParam = fuelType?.name ?? 'petrol';
    final screenSize = MediaQuery.sizeOf(context);

    List<RouteEssential> currentStations = stations
        .where((s) => !(isStationClosed?.call(s.placeId) ?? false))
        .toList();

    Future<void> confirmAndRoute(BuildContext sheetCtx, RouteEssential st) async {
      final rawAhead = st.aheadM(progressM);
      final aheadM = rawAhead > 0
          ? rawAhead
          : (riderLat != null && riderLng != null && riderLat != 0 && riderLng != 0
              ? GeoMath.haversine(riderLat, riderLng, st.lat, st.lng)
              : st.accessDistanceM);
      final distStr = formatDistanceRounded(aheadM);
      final detourKm = st.detourDistanceM / 1000;
      final detourNote = detourKm >= 0.3
          ? '~${detourKm < 10 ? detourKm.toStringAsFixed(1) : detourKm.round()} km detour'
          : 'on your route';
      final canGroup = !widget.convoy.isSolo && onAddGroupFuelStop != null;
      final stationLabel = st.name.isEmpty ? (isEv ? 'Charging point' : 'Petrol pump') : st.name;

      final choice = await showDialog<String>(
        context: sheetCtx,
        builder: (dCtx) => AlertDialog(
          title: Text('Route to $stationLabel?'),
          content: Text(
            '$distStr away ($detourNote). Confirm before changing your route.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: const Text('Cancel'),
            ),
            if (canGroup)
              TextButton(
                onPressed: () => Navigator.of(dCtx).pop('group'),
                child: Text(widget.isLead ? 'Add stop for group' : 'Suggest to group'),
              ),
            ElevatedButton(
              onPressed: () => Navigator.of(dCtx).pop('personal'),
              child: const Text('Route just me'),
            ),
          ],
        ),
      );
      if (choice == null || !sheetCtx.mounted) return;
      Navigator.pop(sheetCtx);
      if (choice == 'group') {
        await onAddGroupFuelStop?.call(st);
      } else {
        onAddStationStop?.call(st);
      }
    }

    SheetCoordinator.instance.present<void>(context, key: 'fuel_quick', open: () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: AppScrim.color,
      constraints: BoxConstraints(
        maxWidth: 600,
        maxHeight: screenSize.height * 0.88,
      ),
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheetTop),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            bool isFetchingNearby = essentialsService?.loading ?? false;

            if (currentStations.isEmpty && essentialsService != null && riderLat != null && riderLng != null && riderLat != 0 && riderLng != 0 && !isFetchingNearby) {
              Future.microtask(() async {
                final fetched = await essentialsService.fetchNearbyFuel(lat: riderLat, lng: riderLng, fuelType: fuelParam);
                if (ctx.mounted && fetched.isNotEmpty) {
                  setSheetState(() {
                    currentStations = fetched.where((s) => !(isStationClosed?.call(s.placeId) ?? false)).toList();
                  });
                }
              });
            }

            return SafeArea(
              // Only as tall as its content: the rest of the screen is the
              // scrim, so a tap there closes the sheet.
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.s24, Space.s16, Space.s24, Space.s24),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: AppTheme.border,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: Space.s16),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(Space.s8),
                                decoration: BoxDecoration(
                                  color: (isLow ? AppTheme.sos : AppTheme.brand).withOpacity(0.15),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.local_gas_station_rounded,
                                  color: isLow ? AppTheme.sos : AppTheme.brand,
                                  size: 28,
                                ),
                              ),
                              const SizedBox(width: Space.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isLow ? 'Low fuel' : 'Fuel stations near you',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.title,
                                    ),
                                    Text(
                                      usableKm != null
                                          ? 'Estimated ~${usableKm.round()} km usable range left'
                                          : 'Fuel stations ahead on your route or nearby',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.caption.copyWith(
                                        color: isLow ? AppTheme.sos : AppTheme.accentText,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: Space.s16),
                          const Divider(),
                          const SizedBox(height: Space.s8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                isEv ? 'CHARGING STATIONS NEAR YOU' : 'FUEL STATIONS NEAR YOU',
                                style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppTheme.muted),
                              ),
                              if (riderLat != null && riderLng != null && riderLat != 0 && riderLng != 0)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: isFetchingNearby ? null : () async {
                                    setSheetState(() { isFetchingNearby = true; });
                                    final res = await essentialsService?.fetchNearbyFuel(lat: riderLat, lng: riderLng, fuelType: fuelParam, force: true);
                                    if (ctx.mounted && res != null) {
                                      setSheetState(() {
                                        currentStations = res.where((s) => !(isStationClosed?.call(s.placeId) ?? false)).toList();
                                        isFetchingNearby = false;
                                      });
                                    }
                                  },
                                  icon: isFetchingNearby
                                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.refresh_rounded, size: 14),
                                  label: Text(isFetchingNearby ? 'Searching…' : 'Search again', style: const TextStyle(fontSize: 12)),
                                ),
                            ],
                          ),
                          const SizedBox(height: Space.s8),
                          if (currentStations.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: Space.s16),
                              child: Column(
                                children: [
                                  Icon(Icons.location_searching_rounded, size: 36, color: AppTheme.muted),
                                  const SizedBox(height: 8),
                                  Text(
                                    isFetchingNearby
                                        ? 'Finding fuel stations near you…'
                                        : 'No fuel stations found within 25 km. Tap "Search again" or check your fuel settings.',
                                    textAlign: TextAlign.center,
                                    style: AppText.body.copyWith(color: AppTheme.muted),
                                  ),
                                ],
                              ),
                            )
                          else
                            for (final st in currentStations) ...[
                              _StationRow(
                                station: st,
                                progressM: progressM,
                                riderLat: riderLat,
                                riderLng: riderLng,
                                onAdd: () => confirmAndRoute(ctx, st),
                              ),
                              const SizedBox(height: Space.s8),
                            ],
                          const SizedBox(height: Space.s12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.text,
                                    side: BorderSide(
                                      color: isSunlightHud ? AppTheme.border.withOpacity(0.9) : AppTheme.border,
                                      width: isSunlightHud ? 2 : 1.5,
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: Space.s12, horizontal: Space.s16),
                                    minimumSize: const Size(0, 48),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: () {
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    onOpenFuelSheet?.call();
                                  },
                                  icon: const Icon(Icons.tune_rounded, size: 18),
                                  label: const Text('Fuel settings'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    )).whenComplete(() {
      _isShowingSheet = false;
    });
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color accentColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// 3.55 one-tap hand-off to Google Maps / Mappls turn-by-turn (meeting point, stopped rider).
  final VoidCallback? onNavigate;

  const _ActionPill({
    required this.icon,
    required this.iconColor,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final isSunlightHud = FeatureGates.isUnlocked(Feature.sunlightHudMode);
    return Material(
      color: isSunlightHud ? AppTheme.card : AppTheme.card.withAlpha(245),
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 280, minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSunlightHud ? accentColor : accentColor.withOpacity(0.8),
              width: isSunlightHud ? 2.5 : 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(
                        color: AppTheme.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        color: isSunlightHud ? AppTheme.accentText : AppTheme.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (onNavigate != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Navigate',
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(Icons.navigation_rounded, color: accentColor, size: 24),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    onNavigate!();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  final RouteEssential station;
  final double progressM;
  final double? riderLat;
  final double? riderLng;
  final VoidCallback onAdd;

  const _StationRow({
    required this.station,
    required this.progressM,
    this.riderLat,
    this.riderLng,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final rawAheadM = station.aheadM(progressM);
    final aheadM = (rawAheadM > 0)
        ? rawAheadM
        : (riderLat != null && riderLng != null && riderLat != 0 && riderLng != 0
            ? GeoMath.haversine(riderLat!, riderLng!, station.lat, station.lng)
            : rawAheadM);
    final distStr = formatDistanceRounded(aheadM);
    final isSunlightHud = FeatureGates.isUnlocked(Feature.sunlightHudMode);

    return Container(
      padding: const EdgeInsets.all(Space.s12),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSunlightHud ? AppTheme.border.withOpacity(0.9) : AppTheme.border,
          width: isSunlightHud ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.local_gas_station_rounded, color: AppTheme.brand, size: 22),
          const SizedBox(width: Space.s8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  station.name.isEmpty ? 'Petrol pump' : station.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title.copyWith(fontSize: 14),
                ),
                Text(
                  station.isCoco
                      ? 'COCO · $distStr away'
                      : (station.operatorName != null
                          ? '${station.operatorName} · $distStr away'
                          : (rawAheadM > 0 ? '$distStr ahead on route' : '$distStr near you')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s8),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.brand,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: onAdd,
            icon: const Icon(Icons.navigation_rounded, size: 18),
            label: Text(rawAheadM > 0 ? 'Route me' : 'Route', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

class _SideFuelButton extends StatelessWidget {
  final bool isLowFuel;
  final bool isEv;
  final bool notTracked;
  final double? usableKm;
  final String? nearestStationName;
  final double? nearestStationDistM;
  final VoidCallback onTap;

  const _SideFuelButton({
    required this.isLowFuel,
    this.isEv = false,
    this.notTracked = false,
    required this.usableKm,
    this.nearestStationName,
    this.nearestStationDistM,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final rangeText = usableKm != null
        ? '${usableKm!.round()} km'
        : (notTracked ? 'Not tracked' : (isEv ? 'Charge' : 'Fuel'));
    final isSunlightHud = FeatureGates.isUnlocked(Feature.sunlightHudMode);
    final bgColor = isLowFuel
        ? AppTheme.sos
        : (isSunlightHud ? AppTheme.card : AppTheme.card.withAlpha(245));
    final borderColor = isLowFuel
        ? AppTheme.sos
        : (isSunlightHud ? AppTheme.border.withOpacity(0.9) : AppTheme.border.withOpacity(0.6));
    final iconColor = isLowFuel
        ? Colors.white
        : (usableKm != null && usableKm! <= 100 ? AppTheme.warnText : AppTheme.brand);
    final stationIcon = isEv ? Icons.ev_station_rounded : Icons.local_gas_station_rounded;

    if (!isLowFuel) {
      return Material(
        color: bgColor,
        elevation: 3,
        borderRadius: BorderRadius.circular(28),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: borderColor, width: isSunlightHud ? 2.5 : 2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  stationIcon,
                  size: 20,
                  color: iconColor,
                ),
                const SizedBox(width: 6),
                // v3.62 owner QA: Flexible, so when the stack keeps clear of the SOS button and the control column on a
                // 320 dp phone at large text the label shortens instead of overflowing the chip.
                Flexible(
                  child: Text(
                    rangeText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(
                      color: AppText.body.color,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Unified single small red-colored popup only (Handlebar cockpit ergonomic pill)
    final distText = (nearestStationDistM != null && nearestStationDistM! > 0)
        ? formatDistanceRounded(nearestStationDistM!)
        : null;
    final bunkSubtitle = nearestStationName != null
        ? (distText != null ? '$nearestStationName · $distText' : nearestStationName!)
        : (isEv ? 'Tap for charging points' : 'Tap for fuel stations');

    return Material(
      color: bgColor,
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48, maxWidth: 220, minWidth: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: AppTheme.sos.withOpacity(0.4),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  stationIcon,
                  size: 18,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${isEv ? 'Low battery' : 'Low fuel'} · $rangeText',
                      style: AppText.caption.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                        letterSpacing: 0.3,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 1),
                    Text(
                      bunkSubtitle,
                      style: AppText.caption.copyWith(
                        color: Colors.white.withOpacity(0.85),
                        fontWeight: FontWeight.w600,
                        fontSize: 10,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
