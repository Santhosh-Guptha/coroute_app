// v3.62 wave 5 board Rev_StopNudge (and the stay card of Rev_Dark): one card, only when the bike is still.
//
// Drawn in place of the old PlaceReviewPromptBanner while `redesignV362` is on. The service's gate rules are
// unchanged (the prompt exists only when stopped or after the ride, never during an SOS or crash alarm, one at a
// time); the card checks [StopNudgeGate.mayShow] once more before it draws, so it never shows while moving.
// "Later" (switch `reviewsV2`) keeps the place in "Places waiting for your word"; without it the card says "Not now".
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_dwell.dart';
import '../../domain/places/poi_category.dart';
import '../../domain/places/review_later.dart';
import '../../domain/places/review_v2.dart';
import '../map_places/place_review_sheet.dart';
import '../map_places/place_style.dart';
import '../map_places/stop_reason_sheet.dart';
import 'rev_kit_v362.dart';

class StopNudgeCardV362 extends StatefulWidget {
  const StopNudgeCardV362({super.key, required this.prompt, required this.service});
  final PlaceReviewPrompt prompt;
  final PlaceReviewService service;

  /// The card may draw now: the same gate as the service ([StopNudgeGate]), with the service's own inputs.
  static bool mayShow(PlaceReviewService s) => StopNudgeGate.mayShow(
        speedKmh: s.lastSpeedKmh,
        rideEnded: !(s.rideActive?.call() ?? true),
        emergencyOpen: s.emergencyOpen?.call() ?? false,
      );

  @override
  State<StopNudgeCardV362> createState() => _StopNudgeCardV362State();
}

class _StopNudgeCardV362State extends State<StopNudgeCardV362> {
  int _rating = 0;
  final Set<String> _chips = {};
  bool _sending = false;
  String? _error;

  PlaceReviewPrompt get _p => widget.prompt;

  List<(String, String)> _chipList(bool v2) =>
      v2 ? RevChips.v2For(_p.place.category.name) : PlaceReviewSheet.tagsFor(_p.place.category);

  void _later() {
    final svc = widget.service;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final line = svc.saveForLater(_p);
    messenger?.showSnackBar(SnackBar(persist: false, 
      content: Text(line),
      action: SnackBarAction(label: revT('v362.rev.undo'), onPressed: () => svc.removeLater(_p.placeId)),
    ));
  }

  Future<void> _send(bool v2) async {
    if (_rating < 1 || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final chips = v2 ? ReviewChipsV2.toSend(_chips, _p.place.category.name) : _chips.toList();
      await widget.service.submit(place: _p.place, rating: _rating, dwellMin: _p.dwellMin, chips: chips);
      widget.service.answerAfterRide(_p.placeId);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(persist: false, content: Text('Thanks! Your rating helps the riders coming after you.')));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.statusCode == 0 ? 'No connection. Try again when you have signal.' : e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not send your rating. Please try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!StopNudgeCardV362.mayShow(widget.service)) return const SizedBox.shrink();
    final v2 = context.revV2;
    final place = _p.place;
    final isStay = place.category == PoiCategory.stay;
    final name = place.hasName ? place.displayName : place.category.singular;
    final sub = _p.dwellMin > 0 ? '$name · you stopped ${_p.dwellMin} min' : name;
    final pts = reviewPointsOf(context);
    return Semantics(
      container: true,
      label: 'Rate this stop',
      child: Material(
        key: const Key('rev_stop_nudge'),
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(Radii.lg),
        child: Container(
          // Never taller than 60% of the screen: the cockpit stays visible behind it; the rest scrolls.
          constraints: BoxConstraints(maxWidth: 580, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: AppTheme.border, width: 2), boxShadow: dsFloatingShadow()),
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 22, backgroundColor: place.category.color, child: Icon(place.category.icon, color: Colors.white)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Semantics(
                    header: true,
                    child: Text(_p.askReason ? _p.title : revT(isStay ? 'v362.rev.nudge.stay' : 'v362.rev.nudge.title'),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 2),
                  Text(_p.askReason ? _p.message : sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: AppTheme.text2)),
                  if (!_p.askReason) Text(revT('v362.rev.nudge.sub'), style: AppText.caption.copyWith(color: AppTheme.muted)),
                ]),
              ),
              RevRpTag(pts),
            ]),
            if (!_p.askReason) ...[
              const SizedBox(height: Space.s8),
              RevFaces(value: _rating, enabled: !_sending, onChanged: (v) => setState(() => _rating = v)),
              if (_rating == 0)
                Text(revT('v362.rev.nudge.oneTap'), style: AppText.caption.copyWith(color: AppTheme.muted))
              else ...[
                const SizedBox(height: Space.s4),
                RevChips(
                  chips: _chipList(v2),
                  selected: _chips,
                  enabled: !_sending,
                  keyPrefix: 'rev_nudge_chip',
                  onToggle: (id, on) => setState(() => on ? _chips.add(id) : _chips.remove(id)),
                ),
              ],
            ],
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: AppText.caption.copyWith(color: AppTheme.danger))),
            const SizedBox(height: 6),
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 4, children: [
              TextButton(
                key: const Key('rev_nudge_later'),
                onPressed: _sending ? null : (v2 ? _later : widget.service.dismissPrompt),
                style: TextButton.styleFrom(minimumSize: const Size(88, 48)),
                child: Text(v2 ? revT('v362.rev.later') : 'Not now'),
              ),
              FilledButton(
                key: const Key('rev_nudge_send'),
                onPressed: _sending
                    ? null
                    : _p.askReason
                        ? () async {
                            widget.service.dismissPrompt();
                            await openPlaceReviewFlow(context, widget.service, _p);
                          }
                        : (_rating < 1 ? null : () => _send(v2)),
                // v3.62 polish: white-on-teal in dark mode too (theme onPrimary is near-black there).
                style: FilledButton.styleFrom(minimumSize: const Size(120, 48), backgroundColor: AppTheme.brand, foregroundColor: Colors.white),
                child: Text(_p.askReason ? 'Answer' : (_rating < 1 ? revT('v362.rev.nudge.tap') : revT('v362.rev.send'))),
              ),
            ]),
            if (v2 && _rating == 0 && !_p.askReason)
              Text(revT('v362.rev.nudge.laterNote'), textAlign: TextAlign.end, style: AppText.caption.copyWith(color: AppTheme.muted)),
          ])),
        ),
      ),
    );
  }
}
