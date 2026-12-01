import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/safety_service.dart';
import '../../domain/fuel/fuel_level.dart';

/// v3.64 fuel round (A1, A3, A5, A6). Small, glove-sized, never blocking: every sheet can be closed.
///
/// [FuelGaugeSheet]: "How much fuel is in the tank?" with one tap (Full / 3/4 / 1/2 / 1/4 / Reserve).
/// Shown at ride start when the level is unknown or stale, and from the cockpit fuel tile ("Set fuel level",
/// "On reserve"). [RefuelAmountSheet]: after a pump stop, how much was put in (₹ or litres).
class FuelGaugeSheet extends StatelessWidget {
  const FuelGaugeSheet({super.key, required this.onPick, this.ev = false, this.title});

  final void Function(GaugeLevel level) onPick;
  final bool ev;
  final String? title;

  /// Shows the sheet once and applies the answer to [safety]. True when a level was set.
  static Future<bool> show(BuildContext context, SafetyService safety, {bool ev = false, String? title}) async {
    final picked = await showModalBottomSheet<GaugeLevel>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => FuelGaugeSheet(ev: ev, title: title, onPick: (l) => Navigator.of(ctx).pop(l)),
    );
    if (picked == null) {
      safety.skipFuelGauge();
      return false;
    }
    return safety.setFuelGauge(picked);
  }

  /// At ride start: asks only when the level is unknown or stale (after loading the saved count).
  static Future<void> maybeAskAtRideStart(BuildContext context, SafetyService safety, {bool ev = false}) async {
    await safety.ensureFuelLoaded();
    if (!context.mounted || !safety.needsFuelGauge || safety.emergencyOpen) return;
    await show(context, safety, ev: ev);
  }

  @override
  Widget build(BuildContext context) {
    final noun = ev ? 'battery' : 'fuel';
    final levels = GaugeLevel.values;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.s16, 0, Space.s16, Space.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title ?? 'How much $noun is in the ${ev ? 'battery' : 'tank'}?', style: AppText.title),
            const SizedBox(height: Space.s4),
            Text('One tap. Look at the ${ev ? 'battery level' : 'fuel gauge'}; this keeps the range honest.',
                style: AppText.caption.copyWith(color: AppTheme.muted)),
            const SizedBox(height: Space.s12),
            Wrap(
              spacing: Space.s8,
              runSpacing: Space.s8,
              children: [
                for (final l in levels)
                  SizedBox(
                    width: l == GaugeLevel.reserve ? double.infinity : 76,
                    height: 56,
                    child: Semantics(
                      button: true,
                      label: l == GaugeLevel.reserve ? 'On reserve' : '${l.label} ${ev ? 'battery' : 'tank'}',
                      child: l == GaugeLevel.reserve
                          ? OutlinedButton.icon(
                              key: const ValueKey('gauge-reserve'),
                              onPressed: () => onPick(l),
                              icon: Icon(Icons.warning_amber_rounded, color: AppTheme.warnText),
                              label: Text(ev ? 'Battery very low' : 'On reserve'),
                            )
                          : ElevatedButton(
                              key: ValueKey('gauge-${l.name}'),
                              onPressed: () => onPick(l),
                              child: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                            ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Space.s8),
            TextButton(
              key: const ValueKey('gauge-skip'),
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Not now'),
            ),
          ],
        ),
      ),
    );
  }
}

/// "How much did you fill?" after a pump stop (A3). Returns litres, or null when skipped.
class RefuelAmountSheet extends StatefulWidget {
  const RefuelAmountSheet({super.key, this.tankL = 0, this.pricePerLitre = 105, this.allowFullToggle = false});
  final double tankL;
  final double pricePerLitre;
  final bool allowFullToggle;

  static Future<double?> show(BuildContext context, {double tankL = 0}) => showModalBottomSheet<double>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: RefuelAmountSheet(tankL: tankL),
        ),
      );

  /// Asks litres or rupees put in at the pump, with an option to mark the tank full
  /// so full-to-full mileage learning keeps accumulating accurate windows.
  static Future<({double litres, bool full})?> showFillAmount(BuildContext context, {double tankL = 0}) =>
      showModalBottomSheet<({double litres, bool full})>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: RefuelAmountSheet(tankL: tankL, allowFullToggle: true),
        ),
      );

  @override
  State<RefuelAmountSheet> createState() => _RefuelAmountSheetState();
}

class _RefuelAmountSheetState extends State<RefuelAmountSheet> {
  bool _rupees = true;
  bool _full = false;
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final v = double.tryParse(_ctrl.text.trim().replaceAll(',', ''));
    final l = litresFromAmount(litres: _rupees ? null : v, rupees: _rupees ? v : null, pricePerLitre: widget.pricePerLitre, tankL: widget.tankL);
    if (l == null) {
      setState(() => _error = 'That amount does not look right.');
      return;
    }
    if (widget.allowFullToggle) {
      Navigator.of(context).pop((litres: l, full: _full));
    } else {
      Navigator.of(context).pop(l);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.s16, 0, Space.s16, Space.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('How much did you fill?', style: AppText.title),
            const SizedBox(height: Space.s12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Rupees')),
                ButtonSegment(value: false, label: Text('Litres')),
              ],
              selected: {_rupees},
              onSelectionChanged: (s) => setState(() => _rupees = s.first),
            ),
            const SizedBox(height: Space.s12),
            TextField(
              key: const ValueKey('refuel-amount'),
              controller: _ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _rupees ? 'Rupees spent on fuel' : 'Litres',
                errorText: _error,
              ),
              onSubmitted: (_) => _save(),
            ),
            if (widget.allowFullToggle) ...[
              const SizedBox(height: Space.s4),
              SwitchListTile(
                key: const ValueKey('refuel-full-toggle'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Filled to full tank'),
                subtitle: const Text('Helps learn your real mileage'),
                value: _full,
                onChanged: (v) => setState(() => _full = v),
              ),
            ],
            const SizedBox(height: Space.s12),
            ElevatedButton(
              key: const ValueKey('refuel-amount-save'),
              style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The cockpit fuel tile's title (A6): the band, "On reserve" or "Set fuel level"; null keeps the old title
/// (no fuel setup at all).
String? fuelTileLabel(SafetyService? safety, {bool ev = false}) {
  if (safety == null) return null;
  final conf = safety.fuelEstimateConfidence;
  final band = safety.fuelRangeBand;
  if (conf == FuelConfidence.unknown || band == null) return safety.needsFuelGaugeAvailable ? (ev ? 'Set battery level' : 'Set fuel level') : null;
  if (safety.fuelOnReserve) return 'On reserve';
  final t = band.text;
  return '${t[0].toUpperCase()}${t.substring(1)} range';
}
