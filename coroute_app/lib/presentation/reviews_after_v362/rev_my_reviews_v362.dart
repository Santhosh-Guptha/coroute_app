// v3.62 wave 5 board Rev_MyReviews: "My word on the road", my place reviews with their helpful votes, delete with a
// 10 s undo, and the Trusted reviewer patch (switch `roadCred`, from my Road cred badges).
//
// Opened from the review points row (switch `reviewsV2`). Gateway gaps, not drawn: "Edit" (my reviews carry no place
// position to rate again), "Who sees it" per review (no endpoint) and "RP from reviews" (no total per reason).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/place_review_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/places/review_v2.dart';
import '../../domain/places/reviews_after_v362.dart';
import '../../domain/road_cred/badges.dart';
import '../road_cred/road_cred_widgets.dart';
import 'rev_kit_v362.dart';

class MyReviewsScreenV362 extends StatefulWidget {
  const MyReviewsScreenV362({super.key, required this.service});
  final PlaceReviewService service;

  /// The gateway's badge id for helpful reviews (gateway/src/road_cred.js).
  static const String trustedBadgeId = 'trusted_reviewer';

  static Future<void> open(BuildContext context, PlaceReviewService service) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MyReviewsScreenV362(service: service)));

  @override
  State<MyReviewsScreenV362> createState() => _MyReviewsScreenV362State();
}

class _MyReviewsScreenV362State extends State<MyReviewsScreenV362> {
  List<MyPlaceReview>? _list;
  MyReviewsSort _sort = MyReviewsSort.newest;

  /// Reviews deleted in this visit, hidden until the gateway's list no longer has them.
  final Set<String> _gone = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.service.myReviews();
    if (mounted) setState(() => _list = list);
  }

  Future<void> _delete(MyPlaceReview r) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final cred = context.revCred;
    setState(() => _gone.add(r.reviewId));
    final at = await widget.service.deleteReview(r.reviewId);
    if (!mounted) return;
    if (at == null) {
      setState(() => _gone.remove(r.reviewId));
      // v3.62 polish: the shared error toast (icon, floating) instead of a hand-built snackbar.
      showAppToast(context, 'Not deleted. Try again.', error: true);
      return;
    }
    messenger
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(persist: false, 
        key: const Key('rev_deleted_snack'),
        duration: ReviewUndo.window,
        content: Text(cred ? '${revT('v362.rev.deleted')} Its Road points go back.' : revT('v362.rev.deleted')),
        action: SnackBarAction(
          label: revT('v362.rev.undo'),
          onPressed: () async {
            final ok = await widget.service.restoreReview(r.reviewId, deletedAtMs: at);
            if (!mounted) return;
            if (ok) {
              setState(() => _gone.remove(r.reviewId));
              unawaited(_load());
            } else {
              messenger.showSnackBar(const SnackBar(persist: false, content: Text('Too late to undo.')));
            }
          },
        ),
      ));
  }

  RiderBadge? _trusted(BuildContext context) {
    if (!context.revCred) return null;
    RoadCredService? rc;
    try {
      rc = context.watch<RoadCredService?>();
    } catch (_) {
      rc = null;
    }
    for (final b in rc?.summary?.badges ?? const <RiderBadge>[]) {
      if (b.id == MyReviewsScreenV362.trustedBadgeId) return b;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final shown = list == null ? const <MyPlaceReview>[] : _sort.apply([for (final r in list) if (!_gone.contains(r.reviewId) && r.status != 'DELETED') r]);
    final totals = MyReviewsTotals.of(shown);
    final trusted = _trusted(context);
    return RcPage(
      key: const Key('rev_my_reviews'),
      title: revT('v362.rev.mine.title'),
      subtitle: revT('v362.rev.mine.sub'),
      onRefresh: _load,
      children: [
        if (trusted != null) _patch(trusted),
        if (list == null)
          const RcLoading()
        else if (shown.isEmpty)
          RcEmpty(icon: Icons.rate_review_outlined, title: revT('v362.rev.mine.empty.title'), message: revT('v362.rev.mine.empty.sub'))
        else ...[
          Row(children: [
            Expanded(child: _stat('${totals.places}', 'places rated')),
            const SizedBox(width: Space.s8),
            Expanded(child: _stat('${totals.helpful}', 'helpful votes')),
          ]),
          const SizedBox(height: Space.s12),
          RcFilter<MyReviewsSort>(
            values: MyReviewsSort.values,
            selected: _sort,
            label: (s) => s.label,
            semanticsLabel: 'Sort my reviews',
            onChanged: (s) => setState(() => _sort = s),
          ),
          const SizedBox(height: Space.s8),
          for (final r in shown) _row(r),
        ],
      ],
    );
  }

  Widget _stat(String value, String label) => DsCard(
        padding: const EdgeInsets.all(Space.s12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: AppText.title.copyWith(fontSize: 24, fontWeight: FontWeight.w800)),
          Text(label, style: AppText.caption.copyWith(color: AppTheme.text2)),
        ]),
      );

  Widget _patch(RiderBadge b) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s12),
        child: DsCard(
          key: const Key('rev_trusted_patch'),
          padding: const EdgeInsets.all(Space.s12),
          child: Row(children: [
            PatchTile(badge: b, size: 56, showHint: false),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${revT('v362.rev.mine.trusted').toUpperCase()} · ${b.tier.label.toUpperCase()}', style: AppText.overline),
                Text(b.earned ? 'Earned. Riders found your reviews helpful.' : (b.total > 0 ? '${b.done} of ${b.total} helpful votes' : b.hint),
                    style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
          ]),
        ),
      );

  Widget _row(MyPlaceReview r) => Padding(
        key: ValueKey('rev_mine_${r.reviewId}'),
        padding: const EdgeInsets.only(bottom: Space.s8),
        child: DsCard(
          padding: const EdgeInsets.fromLTRB(Space.s12, Space.s12, Space.s4, Space.s4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(r.placeName.isEmpty ? 'A stop' : r.placeName, style: AppText.body.copyWith(fontWeight: FontWeight.w800))),
              if (r.helpfulLine.isNotEmpty)
                Padding(padding: const EdgeInsets.only(right: Space.s8), child: Text(r.helpfulLine, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700))),
            ]),
            Text(r.summaryLine, style: AppText.caption.copyWith(color: AppTheme.text2)),
            if (r.photosPending > 0) Text('Your photo appears after a quick check.', style: AppText.caption.copyWith(color: AppTheme.muted)),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: ValueKey('rev_delete_${r.reviewId}'),
                onPressed: () => _delete(r),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Delete'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppTheme.danger),
              ),
            ),
          ]),
        ),
      );
}
