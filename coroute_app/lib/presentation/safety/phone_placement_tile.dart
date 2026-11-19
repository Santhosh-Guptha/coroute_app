// v3.64 C1: "Where is your phone while riding?" (once; Automatic uses the mount check).
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/phone_placement_store.dart';
import '../../domain/safety/phone_placement.dart';

class PhonePlacementTile extends StatefulWidget {
  const PhonePlacementTile({super.key});

  @override
  State<PhonePlacementTile> createState() => _PhonePlacementTileState();
}

class _PhonePlacementTileState extends State<PhonePlacementTile> {
  @override
  void initState() {
    super.initState();
    PhonePlacementStore.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _pick() async {
    final now = PhonePlacementStore.current.value;
    final picked = await showModalBottomSheet<PhonePlacement>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Crash detection adjusts to where your phone rides. A pocket or backpack cushions a fall, '
                  'so CoRoute listens more closely there.'),
            ),
            for (final p in PhonePlacement.values)
              ListTile(
                key: Key('placement_${p.wire}'),
                minVerticalPadding: 12,
                title: Text(p.label),
                subtitle: p == PhonePlacement.auto ? const Text('Learned from how the phone moves on each ride') : null,
                trailing: p == now ? Icon(Icons.check_rounded, color: AppTheme.brand) : null,
                onTap: () => Navigator.pop(ctx, p),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await PhonePlacementStore.save(picked);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = PhonePlacementStore.current.value;
    return ListTile(
      key: const Key('phone_placement_tile'),
      contentPadding: EdgeInsets.zero,
      minVerticalPadding: 12,
      leading: const Icon(Icons.smartphone_rounded),
      title: const Text('Where is your phone while riding?'),
      subtitle: Text(p.label),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: _pick,
    );
  }
}
