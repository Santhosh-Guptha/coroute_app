// v3.62 wave 5 boards Rev_PlaceCard and Rev_Report: what riders say about a place, and reporting one review.
//
// Drawn by PlaceRiderReviews (the place card) while `redesignV362` is on; it reuses that widget's loading. Helpful
// votes, the review menu's "Report this review" with a reason, and the top chips need `reviewsV2`.
//
// Gateway gaps (drawn without them, nothing stored): the place reviews list sends no author level, club stamp or
// per-review audience, so the author line is the first name only, as before; it sends no helpful count either, so
// the count shows only after my own vote.
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_poi.dart';
import '../../domain/places/review_v2.dart';
import '../../domain/places/reviews_after_v362.dart';
import '../../domain/social/person_ref.dart';
import '../widgets/person.dart';
import 'rev_kit_v362.dart';

class PlaceReviewsV362 extends StatefulWidget {
  const PlaceReviewsV362({
    super.key,
    required this.poi,
    required this.reviews,
    required this.page,
    required this.loading,
    required this.failed,
    required this.onRate,
    this.nowMs,
  });
  final PlacePoi poi;
  final PlaceReviewService reviews;
  final PlaceReviewsPage? page;
  final bool loading;
  final bool failed;
  final VoidCallback onRate;

  /// Tests pin the clock.
  final int? nowMs;

  @override
  State<PlaceReviewsV362> createState() => _PlaceReviewsV362State();
}

class _PlaceReviewsV362State extends State<PlaceReviewsV362> {
  /// Reviews I marked helpful here, with the count the gateway answered.
  final Map<String, int> _voted = {};

  Future<void> _helpful(PlaceReviewItem r) async {
    if (_voted.containsKey(r.reviewId) || r.votedHelpful) return;
    setState(() => _voted[r.reviewId] = r.helpfulCount + 1);
    final ok = await widget.reviews.markHelpful(r.reviewId);
    if (!ok && mounted) {
      setState(() => _voted.remove(r.reviewId));
      // v3.62 polish: the shared error toast (icon, floating) instead of a hand-built snackbar.
      showAppToast(context, 'Not saved. Try again.', error: true);
    }
  }

  Future<void> _menu(PlaceReviewItem r, String action) async {
    switch (action) {
      case 'profile':
        await openPersonProfile(context, PersonRef(username: r.authorUsername, displayName: r.firstName, avatarUrl: r.authorAvatar));
      case 'photos':
        await showReviewPhotos(context, widget.reviews, r.photos);
      case 'report':
        final sent = await showReportReviewSheet(context, service: widget.reviews, review: r, placeName: widget.poi.displayName);
        if (sent == true && mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(revT('v362.rev.report.thanks'))));
        }
    }
  }

  Widget _stars(int n, {double size = 14}) => Wrap(
    children: [for (var i = 1; i <= 5; i++) Icon(i <= n ? Icons.star_rounded : Icons.star_outline_rounded, size: size, color: AppTheme.hyperAmber)],
  );

  @override
  Widget build(BuildContext context) {
    final v2 = context.revV2;
    final now = widget.nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final page = widget.page;
    final s = page?.summary;
    final list = page?.reviews ?? const <PlaceReviewItem>[];
    final mine = page?.mine;
    final fresh = ReviewFreshness.line([for (final r in list) r.createdAt], nowMs: now);
    final top = v2 ? TopReviewChips.of([for (final r in list) r.chips]) : const <({String id, String label, int riders})>[];
    return Padding(
      key: const Key('rev_place_card'),
      padding: const EdgeInsets.only(top: Space.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (s != null) ...[
                Text(s.avg.toStringAsFixed(1), style: AppText.title.copyWith(fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(width: Space.s8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (s != null) _stars(s.avg.round(), size: 18),
                    Semantics(
                      header: true,
                      child: Text(
                        s == null ? revT('v362.rev.card.reviews') : '${revT('v362.rev.card.reviews')} · ${s.count} rating${s.count == 1 ? '' : 's'}',
                        style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (fresh.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                key: const Key('rev_fresh'),
                margin: const EdgeInsets.only(top: Space.s4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(999)),
                child: Text(fresh, style: AppText.caption.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w700)),
              ),
            ),
          const SizedBox(height: Space.s8),
          if (widget.loading)
            const Shimmer(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: Space.s8),
                child: SkeletonParagraph(lines: 2),
              ),
            )
          else if (widget.failed)
            Text('Ratings could not load. Check your connection.', style: AppText.caption.copyWith(color: AppTheme.muted))
          else if (s == null)
            Text(revT('v362.rev.card.none'), style: AppText.caption.copyWith(color: AppTheme.muted)),
          for (final c in top)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(Icons.check_circle_outline_rounded, size: 16, color: AppTheme.accentText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(c.label, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  Text(TopReviewChips.ridersLine(c.riders), style: AppText.caption.copyWith(color: AppTheme.text2)),
                ],
              ),
            ),
          if (list.isNotEmpty) ...[
            const SizedBox(height: Space.s8),
            Text(revT('v362.rev.card.recent'), style: AppText.overline),
            const SizedBox(height: Space.s4),
          ],
          for (final r in list.take(3)) _review(r, v2, now),
          if (mine != null && mine.photosPending > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s8),
              child: Text('Your photo appears after a quick check.', style: AppText.caption.copyWith(color: AppTheme.muted)),
            ),
          OutlinedButton.icon(
            key: const ValueKey('placeRate'),
            onPressed: widget.onRate,
            icon: Icon(mine != null ? Icons.edit_rounded : Icons.star_outline_rounded),
            label: Text(mine != null ? 'Update rating' : 'Rate this place'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          ),
          const SizedBox(height: Space.s4),
          Text('First name only, never the account, phone or home.', style: AppText.caption.copyWith(color: AppTheme.muted)),
        ],
      ),
    );
  }

  Widget _review(PlaceReviewItem r, bool v2, int now) {
    final voted = _voted.containsKey(r.reviewId) || r.votedHelpful;
    final count = _voted[r.reviewId] ?? r.helpfulCount;
    final meta = [
      '${r.rating} of 5',
      ReviewFreshness.ago(r.createdAt, nowMs: now),
      if (r.dwellMin > 0) 'stayed ${r.dwellMin} min',
    ].where((x) => x.isNotEmpty).join(' · ');
    return Padding(
      key: ValueKey('rev_item_${r.reviewId}'),
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (r.authorUsername.isNotEmpty) ...[
                PersonAvatar(
                  person: PersonRef(username: r.authorUsername, displayName: r.firstName, avatarUrl: r.authorAvatar),
                  size: 28,
                ),
                const SizedBox(width: Space.s8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.firstName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(meta, style: AppText.caption.copyWith(color: AppTheme.text2)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: ValueKey('rev_menu_${r.reviewId}'),
                tooltip: 'Review menu',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (a) => _menu(r, a),
                itemBuilder: (_) => [
                  if (r.authorUsername.isNotEmpty) PopupMenuItem(value: 'profile', child: Text("Open ${r.firstName}'s profile")),
                  if (r.photos.isNotEmpty) const PopupMenuItem(value: 'photos', child: Text('See photos')),
                  PopupMenuItem(value: 'report', child: Text(revT('v362.rev.report.title'))),
                ],
              ),
            ],
          ),
          if (r.text.isNotEmpty)
            Text(
              r.text,
              style: AppText.body.copyWith(color: AppTheme.text2),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          if (r.chips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text([for (final c in r.chips) ReviewChipsV2.labelFor(c)].join(' · '), style: AppText.caption.copyWith(color: AppTheme.muted)),
            ),
          if (v2)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: ValueKey('rev_helpful_${r.reviewId}'),
                onPressed: voted ? null : () => _helpful(r),
                icon: Icon(voted ? Icons.thumb_up_alt_rounded : Icons.thumb_up_alt_outlined, size: 18),
                label: Text(count > 0 ? '${revT('v362.rev.helpful')} · $count' : revT('v362.rev.helpful')),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              ),
            ),
        ],
      ),
    );
  }
}

/// The approved photos of one review, full width (loaded with the review service's headers).
Future<void> showReviewPhotos(BuildContext context, PlaceReviewService service, List<String> photos) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => SizedBox(
      height: 320,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: photos.length,
        separatorBuilder: (_, _) => const SizedBox(width: Space.s8),
        itemBuilder: (_, i) => ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AppNetworkImage(
            service.photoUrl(photos[i]),
            headers: service.photoHeaders,
            width: 280,
            height: 300,
            fallback: Container(
              width: 280,
              height: 300,
              color: AppTheme.soft,
              child: Icon(Icons.image_not_supported_outlined, color: AppTheme.muted),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Rev_Report: "What is wrong with it?" (reasons with `reviewsV2` on) and an optional note. True when sent.
Future<bool?> showReportReviewSheet(BuildContext context, {required PlaceReviewService service, required PlaceReviewItem review, String placeName = ''}) {
  return showAppSheet<bool>(
    context,
    isScrollControlled: true,
    builder: (_) => ReportReviewSheetV362(service: service, review: review, placeName: placeName),
  );
}

class ReportReviewSheetV362 extends StatefulWidget {
  const ReportReviewSheetV362({super.key, required this.service, required this.review, this.placeName = ''});
  final PlaceReviewService service;
  final PlaceReviewItem review;
  final String placeName;

  @override
  State<ReportReviewSheetV362> createState() => _ReportReviewSheetV362State();
}

class _ReportReviewSheetV362State extends State<ReportReviewSheetV362> {
  ReviewReportReason? _reason;
  final TextEditingController _note = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send(bool v2) async {
    if (_sending || (v2 && _reason == null)) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.service.reportReview(widget.review.reviewId, reason: _reason, note: _note.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.statusCode == 0 ? 'No connection. Try again when you have signal.' : e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not send. Try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v2 = context.revV2;
    final r = widget.review;
    return SingleChildScrollView(
      key: const Key('rev_report'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.placeName.isNotEmpty) Text(widget.placeName, style: AppText.overline),
          Text('${r.firstName} · ${r.rating} of 5', style: AppText.label),
          if (r.text.isNotEmpty)
            Text(
              r.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppTheme.text2),
            ),
          const SizedBox(height: Space.s12),
          RevHeading(revT('v362.rev.report.title'), sub: 'The CoRoute team checks every report. ${r.firstName} is not told who sent it.'),
          if (v2) ...[
            const SizedBox(height: Space.s12),
            Text(
              'What is wrong with it?',
              style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text),
            ),
            RadioGroup<ReviewReportReason>(
              groupValue: _reason,
              onChanged: (v) => setState(() => _reason = v),
              child: Column(
                children: [
                  for (final x in ReviewReportReason.values)
                    RadioListTile<ReviewReportReason>(
                      key: ValueKey('rev_report_${x.wire}'),
                      value: x,
                      enabled: !_sending,
                      contentPadding: EdgeInsets.zero,
                      title: Text(x.label),
                    ),
                ],
              ),
            ),
            TextField(
              key: const Key('rev_report_note'),
              controller: _note,
              enabled: !_sending,
              maxLength: PlaceReviewService.maxTextChars,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Anything the team should know? (optional)'),
            ),
          ],
          const SizedBox(height: Space.s8),
          Text('One report per rider. Reporting never takes points from you.', style: AppText.caption.copyWith(color: AppTheme.muted)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error!, style: AppText.caption.copyWith(color: AppTheme.danger)),
            ),
          const SizedBox(height: Space.s12),
          FitRow(
            gap: Space.s12,
            children: [
              DsButton(
                key: const Key('rev_report_cancel'),
                label: 'Cancel',
                tone: DsButtonTone.outline,
                onPressed: _sending ? null : () => Navigator.of(context).pop(false),
              ),
              DsButton(
                key: const Key('rev_report_send'),
                label: _sending ? 'Sending…' : 'Send report',
                onPressed: _sending || (v2 && _reason == null) ? null : () => _send(v2),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
