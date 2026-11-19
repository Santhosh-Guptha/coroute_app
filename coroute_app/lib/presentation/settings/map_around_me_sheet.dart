import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/services/map_around_me_service.dart';
import '../../data/services/settings_service.dart';

/// v3.64 B15: Settings > Ride > Offline map: "Download map around me" (on by default, Wi-Fi only) and
/// "Also on mobile data". The map around the rider (about 25 km) is saved in the background after the first
/// sign-in and then about once a month; never during a ride or an SOS.
class MapAroundMeSheet extends StatelessWidget {
  const MapAroundMeSheet({super.key});

  static const String title = 'Offline map';
  static const String rowSubtitle = 'Map around you saved for no-signal areas';

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => const MapAroundMeSheet(),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final svc = context.read<MapAroundMeService?>();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('About 25 km around you, saved in the background on Wi-Fi so the map works where there is no signal. '
              'Refreshed about once a month, never during a ride.', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 8),
          SwitchListTile(
            key: const ValueKey('map_around_me'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Download map around me'),
            value: s.mapAroundMe,
            onChanged: s.setMapAroundMe,
          ),
          SwitchListTile(
            key: const ValueKey('map_around_me_mobile'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Also on mobile data'),
            subtitle: const Text('About 40 to 80 MB'),
            value: s.mapAroundMeMobile,
            onChanged: s.mapAroundMe ? s.setMapAroundMeMobile : null,
          ),
          if (svc != null && s.mapAroundMe)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
                onPressed: () {
                  svc.check(force: true).ignore();
                  Navigator.of(context).pop();
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('Saving the map around you in the background when the rules allow.')),
                  );
                },
                child: const Text('Download now'),
              ),
            ),
        ]),
      ),
    );
  }
}
