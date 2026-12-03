// v3.62 wave 5: Reviews and After the ride (design canvas "CoRoute v3.62 Redesign", boards Rev_* and After_*).
//
// Pure Dart rules for the screens in lib/presentation/reviews_after_v362/. No Flutter, tested without a device.
//
// Rules pinned here (and by test/presentation/reviews_after_v362/):
//  * never money words; Road points are bragging rights only and come from the gateway's values, never from the
//    boards' sample numbers (a stay review, app feedback and a ride rating earn nothing of their own);
//  * a safety concern is plain and serious: it never earns or loses points and points to "Emergency SOS, press and
//    hold" for anyone hurt or in danger now;
//  * speed is never rewarded and never ranked.
import 'review_v2.dart';

/// The face scale of the stop nudge (Rev_StopNudge): one tap is a rating of 1..5.
class NudgeFaces {
  NudgeFaces._();

  static const List<String> labels = ['Not good', 'Meh', 'Okay', 'Good', 'Loved it'];

  /// "Good" for 4; '' outside 1..5.
  static String labelOf(int rating) => rating >= 1 && rating <= 5 ? labels[rating - 1] : '';
}

/// "Rode here recently" / "Last ridden here: May" (Rev_PlaceCard freshness).
class ReviewFreshness {
  ReviewFreshness._();

  static const Duration recent = Duration(days: 14);

  /// Older than this shows the month of the newest review.
  static const Duration stale = Duration(days: 183);

  static const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// The newest of [createdAts] decides; '' when nothing is known, or between 14 days and 6 months.
  static String line(Iterable<int> createdAts, {required int nowMs}) {
    var newest = 0;
    for (final t in createdAts) {
      if (t > newest) newest = t;
    }
    if (newest <= 0 || newest > nowMs + const Duration(days: 1).inMilliseconds) return '';
    final age = nowMs - newest;
    if (age <= recent.inMilliseconds) return 'Rode here recently';
    if (age > stale.inMilliseconds) return 'Last ridden here: ${_months[DateTime.fromMillisecondsSinceEpoch(newest).month - 1]}';
    return '';
  }

  /// "3 days ago", "last week", "2 months ago" ('' for no time).
  static String ago(int at, {required int nowMs}) {
    if (at <= 0) return '';
    final d = Duration(milliseconds: (nowMs - at).clamp(0, 1 << 52));
    if (d.inDays >= 365) return d.inDays ~/ 365 == 1 ? 'last year' : '${d.inDays ~/ 365} years ago';
    if (d.inDays >= 60) return '${d.inDays ~/ 30} months ago';
    if (d.inDays >= 30) return 'last month';
    if (d.inDays >= 14) return '${d.inDays ~/ 7} weeks ago';
    if (d.inDays >= 7) return 'last week';
    if (d.inDays >= 2) return '${d.inDays} days ago';
    if (d.inDays == 1) return 'yesterday';
    return 'today';
  }
}

/// The top rider chips of a place from its reviews ("Safe bike parking · 23 riders"), most picked first.
class TopReviewChips {
  TopReviewChips._();

  /// [chipsPerReview]: the chip ids of each review. The old `good_value` counts as "Worth the stop". At most [max].
  static List<({String id, String label, int riders})> of(Iterable<List<String>> chipsPerReview, {int max = 3}) {
    final counts = <String, int>{};
    final order = <String>[];
    for (final list in chipsPerReview) {
      final seen = <String>{};
      for (final raw in list) {
        final id = raw == ReviewChipsV2.legacyGoodValue ? ReviewChipsV2.worthStop.id : raw;
        if (id.isEmpty || !seen.add(id)) continue;
        if (!counts.containsKey(id)) order.add(id);
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    order.sort((a, b) {
      final c = counts[b]!.compareTo(counts[a]!);
      return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
    });
    return [
      for (final id in order.take(max)) (id: id, label: ReviewChipsV2.labelFor(id), riders: counts[id]!),
    ];
  }

  /// "23 riders" / "1 rider".
  static String ridersLine(int n) => n == 1 ? '1 rider' : '$n riders';
}

/// My reviews order (Rev_MyReviews).
enum MyReviewsSort {
  newest('Newest first'),
  mostHelpful('Most helpful');

  const MyReviewsSort(this.label);
  final String label;

  List<MyPlaceReview> apply(Iterable<MyPlaceReview> list) {
    final out = [...list];
    switch (this) {
      case MyReviewsSort.newest:
        out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case MyReviewsSort.mostHelpful:
        out.sort((a, b) {
          final c = b.helpfulCount.compareTo(a.helpfulCount);
          return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        });
    }
    return out;
  }
}

/// My reviews totals: "14 places rated", "44 helpful votes".
class MyReviewsTotals {
  const MyReviewsTotals({required this.places, required this.helpful});
  final int places;
  final int helpful;

  static MyReviewsTotals of(Iterable<MyPlaceReview> list) {
    final live = [for (final r in list) if (r.status != 'DELETED') r];
    return MyReviewsTotals(places: live.map((r) => r.placeId.isEmpty ? r.reviewId : r.placeId).toSet().length, helpful: live.fold(0, (a, r) => a + r.helpfulCount));
  }

  /// "14 reviews · 44 helpful votes".
  String get line => '$places ${places == 1 ? 'review' : 'reviews'} · $helpful helpful ${helpful == 1 ? 'vote' : 'votes'}';
}

/// "Card 2 of 3" in the ride wrap-up (Rev_PendingReviews, After_Wrapup).
String wrapUpCardLabel(int index, int count) => 'Card ${index + 1} of $count';

/// "2 of 3 reviewed".
String reviewedLine(int done, int total) => '$done of $total reviewed';

/// The kinds of the v3.62 feedback screen (Rev_AppFeedback). A separate list from the old screen's
/// `FeedbackCategory`, so the old screen keeps its three chips while the switch is off. Each maps onto a topic the
/// gateway already takes (`general|bug|idea|ride|places|other`; gateway/src/engagement.js FEEDBACK_TOPICS).
enum FeedbackKindV362 {
  problem('bug', 'Report a problem', 'What happened, and on which screen?'),
  safetyIdea('idea', 'Suggest a safety feature', 'What would make your rides safer?'),
  placeData('places', 'Place data is wrong', 'What is wrong with the place?'),
  // The gateway has no safety topic yet: a safety concern goes as `ride` with a plain first line the team can see.
  safetyConcern('ride', 'Safety concern', 'What happened?');

  const FeedbackKindV362(this.topic, this.label, this.hint);
  final String topic;
  final String label;
  final String hint;

  /// "You may reply by e-mail" starts on for a safety concern only (the rider can turn it off).
  bool get replyByDefault => this == FeedbackKindV362.safetyConcern;

  /// The plain line at the top of a safety concern (never playful, never points).
  static const String safetyHelpLine = 'If someone is hurt or in danger now, use Emergency SOS, press and hold.';
  static const String safetyBody = 'Tell us what happened and where, in your own words. A person reads each one.';
  static const String safetyNoPoints = 'Safety concerns never earn or lose points.';

  /// The message as sent: a safety concern starts with "Safety concern:", wrong place data names the place and the
  /// problems picked.
  String messageFor(String text, {String place = '', Set<PlaceDataIssue> issues = const {}}) {
    final t = text.trim();
    switch (this) {
      case FeedbackKindV362.safetyConcern:
        return 'Safety concern: $t';
      case FeedbackKindV362.placeData:
        final head = [
          if (place.trim().isNotEmpty) 'Place: ${place.trim()}',
          if (issues.isNotEmpty) 'Wrong: ${[for (final i in PlaceDataIssue.values) if (issues.contains(i)) i.label].join(', ')}',
        ].join('. ');
        return head.isEmpty ? t : (t.isEmpty ? '$head.' : '$head. $t');
      case FeedbackKindV362.problem:
      case FeedbackKindV362.safetyIdea:
        return t;
    }
  }
}

/// What is wrong with a place (Rev_AppFeedback, "Place data is wrong").
enum PlaceDataIssue {
  closed('Closed for good'),
  pin('Wrong pin'),
  name('Wrong name'),
  hours('Wrong hours');

  const PlaceDataIssue(this.label);
  final String label;
}

/// The sections of the v3.62 journey page the rider can hide or move (After_Customise). Map and stats and the safety
/// recap are always shown and are not in this list.
enum JourneySectionV362 {
  rewards('Patches and Road points'),
  details('Ride details');

  const JourneySectionV362(this.label);
  final String label;
}

/// After_Customise: kept on this phone only.
class JourneyPrefsV362 {
  const JourneyPrefsV362({this.order = JourneySectionV362.values, this.hidden = const {}});
  final List<JourneySectionV362> order;
  final Set<JourneySectionV362> hidden;

  static const JourneyPrefsV362 defaults = JourneyPrefsV362();
  static const String prefsKey = 'journey_prefs_v362';

  bool get isDefault => hidden.isEmpty && _sameOrder(order, JourneySectionV362.values);

  static bool _sameOrder(List<JourneySectionV362> a, List<JourneySectionV362> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// The sections to show, in order.
  List<JourneySectionV362> get shown => [for (final s in order) if (!hidden.contains(s)) s];

  JourneyPrefsV362 toggle(JourneySectionV362 s) => JourneyPrefsV362(order: order, hidden: hidden.contains(s) ? ({...hidden}..remove(s)) : {...hidden, s});

  /// Moves [s] one place up (-1) or down (+1).
  JourneyPrefsV362 move(JourneySectionV362 s, int by) {
    final list = [...order];
    final i = list.indexOf(s);
    final j = i + by;
    if (i < 0 || j < 0 || j >= list.length) return this;
    list
      ..removeAt(i)
      ..insert(j, s);
    return JourneyPrefsV362(order: list, hidden: hidden);
  }

  String encode() => '${order.map((s) => s.name).join(',')}|${hidden.map((s) => s.name).join(',')}';

  /// Unknown names are dropped; missing sections are added at the end, so a newer app never loses one.
  static JourneyPrefsV362 decode(String? raw) {
    if (raw == null || !raw.contains('|')) return defaults;
    JourneySectionV362? byName(String n) {
      for (final s in JourneySectionV362.values) {
        if (s.name == n) return s;
      }
      return null;
    }

    final parts = raw.split('|');
    final order = <JourneySectionV362>[];
    for (final n in parts[0].split(',')) {
      final s = byName(n);
      if (s != null && !order.contains(s)) order.add(s);
    }
    for (final s in JourneySectionV362.values) {
      if (!order.contains(s)) order.add(s);
    }
    final hidden = {for (final n in parts[1].split(',')) ?byName(n)};
    return JourneyPrefsV362(order: order, hidden: hidden);
  }
}
