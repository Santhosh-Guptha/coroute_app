import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/settings_service.dart';
import 'ride_v362_kit.dart';

/// v3.62 wave 7 sheets for the live ride (boards Ride_EndRide, Ride_Offline, Ride_Layout, Ride_Pack). Layout only:
/// the cockpit passes every safety, end and leave line word for word, and the same callbacks it used before.

/// Board Ride_EndRide: the "End ride?" / "Leave ride?" question as a bottom sheet. Returns true only for the confirm
/// button, like `confirmAction`; closing the sheet or "Keep riding" returns false. [title], [message] and
/// [confirmLabel] are the cockpit's own words. The cockpit's guards (an open SOS blocks ending the ride) still run
/// before this is shown.
Future<bool> showRideConfirmV362(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String message,
  required String confirmLabel,
  String? detail,
  Key? confirmKey,
}) async {
  final ok = await showAppSheet<bool>(
    context,
    isScrollControlled: true,
    builder: (ctx) => RideConfirmV362(
      icon: icon,
      title: title,
      message: message,
      detail: detail,
      confirmLabel: confirmLabel,
      confirmKey: confirmKey,
      onConfirm: () => Navigator.of(ctx).pop(true),
      onKeep: () => Navigator.of(ctx).pop(false),
    ),
  );
  return ok == true;
}

/// The body of [showRideConfirmV362] (public for tests).
class RideConfirmV362 extends StatelessWidget {
  const RideConfirmV362({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.onConfirm,
    required this.onKeep,
    this.detail,
    this.confirmKey,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? detail;
  final String confirmLabel;
  final VoidCallback onConfirm;
  final VoidCallback onKeep;
  final Key? confirmKey;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.s16, Space.s8, Space.s16, Space.s16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: AppTheme.accentSoft, borderRadius: Radii.lgAll),
            child: Icon(icon, color: AppTheme.accentStrong, size: 28),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(title, style: AppText.headline.copyWith(fontSize: 22, fontWeight: FontWeight.w800))),
              if (detail != null && detail!.isNotEmpty) Text(detail!, style: AppText.label.copyWith(color: AppTheme.text2)),
            ]),
          ),
        ]),
        const SizedBox(height: Space.s12),
        Text(message, style: AppText.body.copyWith(color: AppTheme.text2, height: 1.35)),
        const SizedBox(height: Space.s16),
        DsButton(key: confirmKey, label: confirmLabel, tone: DsButtonTone.warn, onPressed: onConfirm),
        const SizedBox(height: Space.s12),
        DsButton(key: const Key('ride_v362_keep_riding'), label: rideT('v362.ride.end.keep'), onPressed: onKeep),
      ]),
    );
  }
}

/// Board Ride_Offline: what still works without a network and what waits for signal. [title], [sub], [still] and
/// [later] are the cockpit's own lines, word for word (including "SOS: calls and texts work with phone signal").
class OfflineExplainerV362 extends StatelessWidget {
  const OfflineExplainerV362({
    super.key,
    required this.title,
    required this.sub,
    required this.stillTitle,
    required this.still,
    required this.laterTitle,
    required this.later,
    required this.doneLabel,
    required this.onDone,
    this.peers = 0,
  });

  final String title;
  final String sub;
  final String stillTitle;
  final List<String> still;
  final String laterTitle;
  final List<String> later;
  final String doneLabel;
  final VoidCallback onDone;

  /// Phones in the nearby link right now (ConvoyService.p2pMeshPeerCount); 0 hides the line.
  final int peers;

  Widget _group(String heading, List<String> lines, {required bool ok}) {
    final color = ok ? AppTheme.accentText : AppTheme.warnText;
    return Container(
      padding: const EdgeInsets.all(Space.s12),
      decoration: BoxDecoration(
        color: ok ? AppTheme.card : AppTheme.warnTint,
        borderRadius: Radii.xlAll,
        border: Border.all(color: ok ? AppTheme.border : AppTheme.warnBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RideKickerV362(heading, color: color),
        const SizedBox(height: Space.s8),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(ok ? Icons.check_circle_rounded : Icons.schedule_rounded, size: 18, color: color),
              const SizedBox(width: Space.s8),
              Expanded(child: Text(l, style: AppText.label.copyWith(color: AppTheme.text, height: 1.3))),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.s16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RideSheetHeadV362(kicker: rideT('v362.ride.offline.kicker'), title: title, sub: sub, onClose: onDone),
        if (peers > 0) ...[
          // A wrapping line, not a HUD pill: a pill's label is one unbroken line and would overflow here.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s8),
            decoration: BoxDecoration(color: AppTheme.primarySoft, borderRadius: Radii.xlAll),
            child: Row(children: [
              Icon(Icons.wifi_tethering_rounded, size: 18, color: AppTheme.primary),
              const SizedBox(width: Space.s8),
              Expanded(child: Text(rideT('v362.ride.offline.link', {'n': peers}), style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text))),
            ]),
          ),
          const SizedBox(height: Space.s12),
        ],
        _group(stillTitle, still, ok: true),
        const SizedBox(height: Space.s12),
        _group(laterTitle, later, ok: false),
        const SizedBox(height: Space.s16),
        DsButton(label: doneLabel, onPressed: onDone),
      ]),
    );
  }
}

/// Board Ride_Layout: the cockpit layout sheet. Only the choice the app has today (which thumb holds the talk and map
/// buttons, `SettingsService.cockpitControlsLeft`) is built, with a small live preview. The SOS button keeps its size
/// and is drawn on the other side, exactly as the cockpit places it.
Future<void> showCockpitLayoutV362(BuildContext context) => showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (ctx) => const CockpitLayoutV362(),
    );

class CockpitLayoutV362 extends StatelessWidget {
  const CockpitLayoutV362({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService?>();
    final left = settings?.cockpitControlsLeft ?? false;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.s16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RideSheetHeadV362(
          kicker: rideT('v362.ride.layout.kicker'),
          title: rideT('v362.ride.layout.title'),
          sub: rideT('v362.ride.layout.sub'),
          onClose: () => Navigator.of(context).maybePop(),
        ),
        Center(child: CockpitLayoutPreviewV362(controlsLeft: left)),
        const SizedBox(height: Space.s16),
        Text(rideT('v362.ride.layout.hand'), style: AppText.title.copyWith(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: Space.s8),
        DsSegment<bool>(
          key: const Key('ride_v362_layout_hand'),
          values: const [true, false],
          selected: left,
          label: (v) => v ? rideT('v362.ride.layout.left') : rideT('v362.ride.layout.right'),
          onChanged: (v) => settings?.setCockpitControlsLeft(v),
        ),
        RideNoteV362(rideT('v362.ride.layout.handNote'), icon: Icons.pan_tool_alt_rounded),
        RideNoteV362(rideT('v362.ride.layout.keep'), icon: Icons.shield_rounded),
      ]),
    );
  }
}

/// A small schematic of the cockpit: the top card, the map buttons, the talk bar and SOS on the side the cockpit uses.
class CockpitLayoutPreviewV362 extends StatelessWidget {
  const CockpitLayoutPreviewV362({super.key, required this.controlsLeft});
  final bool controlsLeft;

  @override
  Widget build(BuildContext context) {
    Widget box(double w, double h, Color c, {Widget? child}) => Container(
          width: w,
          height: h,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
          child: child,
        );
    final column = Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(height: 6), box(26, 26, AppTheme.surfaceAlt)],
    ]);
    final sos = box(40, 40, AppTheme.sos,
        child: const FittedBox(child: Padding(padding: EdgeInsets.all(4), child: Text('SOS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)))));
    final talk = box(72, 26, AppTheme.primarySoft);
    return Semantics(
      label: controlsLeft ? rideT('v362.ride.layout.left') : rideT('v362.ride.layout.right'),
      container: true,
      child: ExcludeSemantics(
        child: Container(
          key: const Key('ride_v362_layout_preview'),
          width: 170,
          height: 240,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AppTheme.map, borderRadius: BorderRadius.circular(22), border: Border.all(color: AppTheme.border2, width: 2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            box(double.infinity, 30, AppTheme.card),
            const Spacer(),
            Align(alignment: controlsLeft ? Alignment.centerLeft : Alignment.centerRight, child: column),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              // The cockpit: SOS sits on the left by default and moves right when the controls move left.
              children: controlsLeft ? [talk, sos] : [sos, talk],
            ),
          ]),
        ),
      ),
    );
  }
}

/// Board Ride_Pack: the head of the group list in the ride sheet ("Round up the pack · 6 riders").
class RidePackHeadV362 extends StatelessWidget {
  const RidePackHeadV362({super.key, required this.riders});
  final int riders;

  @override
  Widget build(BuildContext context) => RideSheetHeadV362(
        key: const Key('ride_v362_pack_head'),
        kicker: rideT('v362.ride.pack.kicker'),
        title: rideT('v362.ride.pack.title'),
        sub: '${rideT('v362.ride.pack.sub', {'n': riders})} · ${rideT('v362.ride.pack.roles')}',
      );
}
