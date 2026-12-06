import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/services/api_client.dart';
import '../../data/services/operators_v2_service.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart' show OsRow;
import 'operator_mode_screen.dart';

/// v3.62 the Profile row "Operator mode": shown only to staff of an operator (owner, manager, trip lead, sweeper /
/// support, mechanic) while operatorsV2 is on. Asks the gateway once per screen (GET /operator/me/mode).
class OperatorModeRow extends StatefulWidget {
  const OperatorModeRow({super.key});
  @override
  State<OperatorModeRow> createState() => _OperatorModeRowState();
}

class _OperatorModeRowState extends State<OperatorModeRow> {
  OperatorsV2Service? _svc;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !OperatorsV2Service.enabled) return;
      final api = context.read<ApiClient?>();
      if (api == null) return;
      setState(() => _svc = OperatorsV2Service.of(api));
      _svc!.loadSeats();
    });
  }

  @override
  Widget build(BuildContext context) {
    final svc = _svc;
    if (svc == null || !OperatorsV2Service.enabled) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: svc,
      builder: (ctx, _) {
        final seats = svc.seats;
        if (seats.isEmpty) return const SizedBox.shrink();
        return OsRow(
          key: const Key('profile_operator_mode'),
          icon: Icons.badge_outlined,
          title: 'Operator mode',
          sub: seats.length == 1 ? '${seats.first.name} · ${seats.first.roleLabel}' : '${seats.length} teams',
          onTap: () => OperatorModeScreen.open(ctx),
        );
      },
    );
  }
}
