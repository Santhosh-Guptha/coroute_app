import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ui/ui.dart';
import '../../data/services/private_places_store.dart';
import '../../domain/privacy/hide_ride_ends.dart';

/// v3.62 part D (item 16): asked once per rider, before a route / ride card is made, when the rider has no privacy
/// zone. "Hide start and end" adds a zone around [start] (the raw, untrimmed first point of the ride) through
/// PrivatePlacesStore.shared (per rider); "Not now" (or closing the sheet) is remembered too. True when a zone was
/// added, so the caller builds the card after it (the card then leaves the zone off). Never throws.
Future<bool> maybeAskHideRideEnds(BuildContext context, {required (double, double)? start}) async {
  try {
    final store = PrivatePlacesStore.shared;
    await store.load(); // empty until loaded: never ask a rider who has zones
    final rider = store.riderId;
    final prefs = await SharedPreferences.getInstance();
    final asked = rider != null && prefs.getBool(HideRideEnds.keyFor(rider)) == true;
    if (!HideRideEnds.shouldAsk(riderId: rider, hasZones: store.places.isNotEmpty, asked: asked, start: start)) return false;
    await prefs.setBool(HideRideEnds.keyFor(rider!), true); // once, whatever the answer
    if (!context.mounted) return false;
    final hide = await showAppSheet<bool>(
      context,
      title: 'Hide where your ride starts and ends?',
      isScrollControlled: true,
      builder: (ctx) => const SingleChildScrollView(child: HideRideEndsSheet()),
    );
    if (hide != true || start == null) return false;
    if (store.riderId != rider) return false; // signed out / switched rider meanwhile
    final ok = await store.add(HideRideEnds.zoneAt(start));
    if (ok && context.mounted) showAppToast(context, 'Ride start hidden. Change it in Privacy zones.');
    return ok;
  } catch (_) {
    return false;
  }
}

/// The sheet body (pops true for "Hide start and end", false for "Not now").
class HideRideEndsSheet extends StatelessWidget {
  const HideRideEndsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        key: const Key('hide_ride_ends_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Cards already leave off the first and last 500 m. A privacy zone around where this ride started also hides '
            'that area on every card, track and live map. You can change it any time in Privacy zones.',
            style: AppText.body,
          ),
          const SizedBox(height: 16),
          DsButton(
            key: const Key('hide_ride_ends_yes'),
            label: 'Hide start and end',
            icon: Icons.shield_outlined,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: 8),
          DsButton(
            key: const Key('hide_ride_ends_not_now'),
            label: 'Not now',
            tone: DsButtonTone.outline,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}
