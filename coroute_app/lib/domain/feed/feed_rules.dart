// v3.62 community feed + rider feed: pure rules and words (owner, 6 Dec 2026; canvases CommunityFeed_* / RiderFeed_*).
// No Flutter. The gateway (gateway/src/feed_store.js, event_cards.js) enforces the same limits; the phone checks first
// so the rider sees why before anything is sent. Never speed, racing or money words.

import 'dart:math' as math;

import '../club_rides/club_ride_rules.dart' show ClubRideText;
import '../explore/explore_config.dart' show RouteSharing;
import '../privacy/private_places.dart';
import '../profile/text_guard_v362.dart';

class FeedLimits {
  FeedLimits._();
  static const int textMax = 500;
  static const int commentMax = 300;
  static const int reportNoteMax = 300;
  static const int photosMax = 4;
  static const int noticeCapMax = 3;
  static const int noticeCapDefault = 3;
  static const int crewNotifiedPerDay = 3;

  /// Points sent for a ride post (the gateway simplifies again to 300).
  static const int routePointsMax = 1500;

  /// Early join (owner, 6 Dec 2026).
  static const Duration earlyWindowMax = Duration(hours: 48);
  static const double earlySeatShareMax = 0.6;
}

/// Why a text is refused on the phone (null = fine). Same rules as the gateway's feedText.
class FeedText {
  FeedText._();
  static final RegExp _link = RegExp(r'(https?://|www\.|\.(com|in|net|org|io|me|ly)\b)', caseSensitive: false);
  static final RegExp _email = RegExp(r'[^\s@]+@[^\s@]+\.[a-z]{2,}', caseSensitive: false);
  static final RegExp _handle = RegExp(r'(^|\s)@\S');

  static String? problem(String raw, {int max = FeedLimits.textMax, bool required = false}) {
    final v = raw.trim();
    if (v.isEmpty) return required ? 'Write something first.' : null;
    if (v.runes.length > max) return 'Up to $max characters.';
    if (_link.hasMatch(v) || _email.hasMatch(v)) return 'Please leave out links and e-mail addresses.';
    if (ClubRideText.asksForMoney(v)) return 'Posts cannot ask for money. Nothing is collected in CoRoute.';
    if (TextGuard.hasPhoneLike(v)) return 'Please leave out phone numbers.';
    if (TextGuard.hasContactHandle(v) || _handle.hasMatch(v)) return 'Please leave out contact handles.';
    return null;
  }
}

/// The route a ride post carries: everything near the rider's private places and the first / last kilometre are cut on
/// the phone (the gateway cuts more of each end again), then thinned. Empty = too short to post.
class FeedRoutePrep {
  FeedRoutePrep._();

  static List<(double, double)> prepare(List<(double, double)> track, List<PrivatePlace> places, {int max = FeedLimits.routePointsMax}) {
    final kept = PrivatePlaces.trim(places, track, (p) => p);
    final ends = RouteSharing.trimEnds(kept);
    if (ends.length < 2) return const [];
    return RouteSharing.thin(ends, max: max);
  }

  /// [[lat, lng], ...] with 5 decimals for the request body.
  static List<List<double>> payload(List<(double, double)> pts) {
    double r5(double v) => (v * 1e5).roundToDouble() / 1e5;
    return [for (final p in pts) [r5(p.$1), r5(p.$2)]];
  }

  static double km(List<(double, double)> pts) {
    var m = 0.0;
    for (var i = 1; i < pts.length; i++) {
      m += PrivatePlaces.distanceM(pts[i - 1].$1, pts[i - 1].$2, pts[i].$1, pts[i].$2);
    }
    return m / 1000;
  }
}

/// Early join on the host side (canvas board 7).
class EarlyJoinRules {
  EarlyJoinRules._();
  static int maxSeats(int seats) => (seats * FeedLimits.earlySeatShareMax).floor();

  /// Null = fine, else the words to show.
  static String? problem({required DateTime opensAt, required DateTime everyoneAt, required int seats, required int earlySeats, required Set<String> groups, DateTime? startAt, DateTime? now}) {
    final t = now ?? DateTime.now();
    if (!everyoneAt.isAfter(opensAt)) return '"Open to everyone" must be after early join opens.';
    if (everyoneAt.difference(opensAt) > FeedLimits.earlyWindowMax) return 'Early join can be at most 48 hours before everyone.';
    if (opensAt.isBefore(t.subtract(const Duration(minutes: 5)))) return 'Early join cannot open in the past.';
    if (startAt != null && !everyoneAt.isBefore(startAt)) return 'Open the ride to everyone before it starts.';
    final max = maxSeats(seats);
    if (max < 1) return 'This ride has too few seats for early join.';
    if (earlySeats < 1 || earlySeats > max) return 'Early join seats: 1 to $max (at most 60 % of the seats).';
    if (groups.isEmpty) return 'Pick who can join early.';
    return null;
  }

  static const Map<String, String> groupLabels = {
    'followers': 'Followers',
    'interested': 'Interested riders',
    'past_riders': 'Past riders of the club',
    'members': 'Members only',
  };

  /// "followers, interested riders and past riders"
  static String groupWords(Iterable<String> groups) {
    const w = {'followers': 'followers', 'interested': 'interested riders', 'past_riders': 'past riders', 'members': 'members'};
    final list = [for (final g in groups) ?w[g]];
    if (list.isEmpty) return 'some riders';
    if (list.length == 1) return list.first;
    return '${list.sublist(0, list.length - 1).join(', ')} and ${list.last}';
  }
}

/// Plain words for feeds and trip cards.
class FeedWords {
  FeedWords._();
  static const List<String> _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static const List<String> _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// "2 h", "yesterday", "3 d", "6 Dec".
  static String ago(DateTime at, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final d = t.difference(at);
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inHours < 24) return '${d.inHours} h';
    if (d.inDays == 1) return 'yesterday';
    if (d.inDays < 7) return '${d.inDays} d';
    return '${at.day} ${_mon[at.month - 1]}';
  }

  /// "Sat 13 Dec"
  static String day(DateTime t) => '${_wd[t.weekday - 1]} ${t.day} ${_mon[t.month - 1]}';

  /// "SAT" / "13" / "DEC" for the date tile.
  static (String, String, String) tile(DateTime t) => (_wd[t.weekday - 1].toUpperCase(), '${t.day}', _mon[t.month - 1].toUpperCase());

  /// "Wed 17 Dec, 8 pm"
  static String when(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute == 0 ? '' : ':${t.minute.toString().padLeft(2, '0')}';
    return '${day(t)}, $h$m ${t.hour < 12 ? 'am' : 'pm'}';
  }

  static String kindLabel(String kind, int days) => switch (kind) {
        'long' => days > 1 ? 'Long ride · $days days' : 'Long ride',
        'meetup' => 'Meet-up',
        'destination' => 'Destination ride',
        _ => days > 1 ? '$days days' : 'Day ride',
      };

  static const Map<String, String> kindChoices = {'together': 'Day ride', 'long': 'Long ride', 'meetup': 'Meet-up', 'destination': 'Destination'};

  static String crewPostKind(String kind) => switch (kind) { 'TRIP' => 'New trip', 'PHOTOS' => 'Photos', _ => 'Update' };
  static String riderPostKind(String kind) => switch (kind) { 'RIDE' => 'Finished ride', 'PHOTOS' => 'Photos', 'QUESTION' => 'Route question', _ => 'Post' };

  static String audience(String? a) => a == 'public' ? 'Public' : 'Followers and friends';

  static String levelLabel(String? level) => switch (level) { 'ALL' => 'Trips and posts', 'MUTED' => 'Muted', _ => 'Trips only' };

  static String interested(int n) => n == 1 ? '1 interested' : '$n interested';

  static String seatsLeft(int? left) => left == null ? '' : left <= 0 ? 'Full' : left == 1 ? '1 seat left' : '$left seats left';

  static String pillionFree(int? n) => n == null || n <= 0 ? '' : n == 1 ? '1 pillion seat open' : '$n pillion seats open';

  static String duration(int? min) {
    if (min == null || min <= 0) return '';
    final h = min ~/ 60, m = min % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m min';
  }

  static String km(num? km) => km == null ? '' : '${km >= 100 ? km.round() : (km * 10).round() / 10} km';

  static const Map<String, String> postReportReasons = {
    'SPAM': 'Spam or repeated posts',
    'MINOR': 'Shows a child or minor',
    'UNSAFE': 'Unsafe riding shown',
    'MONEY': 'Asks for money or a paid tour',
    'HATE': 'Hate or harassment',
    'NOT_MINE': 'Someone else\'s photo or plate',
    'OTHER': 'Something else',
  };

  static const Map<String, String> crewReportReasons = {
    'SPAM': 'Spam or repeated posts',
    'PAID_TOUR': 'This is a paid tour',
    'MONEY': 'Asks for money',
    'UNSAFE': 'Unsafe riding shown',
    'IMPERSONATION': 'Pretends to be another club',
    'HATE': 'Hate or harassment',
    'OTHER': 'Something else',
  };

  /// The gateway's `reason` of a refused feed text.
  static String reasonText(String? reason) => switch (reason) {
        'MONEY' => 'Posts cannot ask for money. Nothing is collected in CoRoute.',
        'NUMBER' => 'Please leave out phone numbers.',
        'LINK' => 'Please leave out links and e-mail addresses.',
        'CONTACT' => 'Please leave out contact handles.',
        'LANGUAGE' => 'Please change the wording.',
        'TOO_LONG' => 'This text is too long.',
        'DUPLICATE' => 'You posted the same text in the last day.',
        _ => 'Please change this text.',
      };

  /// Initials for an avatar placeholder ("Deccan Riders Club" -> "DR").
  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    final a = parts.first.characters1;
    final b = parts.length > 1 ? parts[1].characters1 : '';
    return (a + b).toUpperCase();
  }
}

extension on String {
  String get characters1 => isEmpty ? '' : String.fromCharCode(runes.first);
}

/// A rectangle (0..1 of the photo) the rider blurs before upload (number plates, faces). Pure maths for the blur tool.
class BlurBox {
  const BlurBox(this.left, this.top, this.width, this.height);
  final double left, top, width, height;

  static const double minSide = 0.04;

  BlurBox clamp() {
    final w = width.clamp(minSide, 1.0), h = height.clamp(minSide, 1.0);
    return BlurBox(left.clamp(0.0, 1.0 - w), top.clamp(0.0, 1.0 - h), w, h);
  }

  BlurBox moved(double dx, double dy) => BlurBox(left + dx, top + dy, width, height).clamp();
  BlurBox resized(double dw, double dh) => BlurBox(left, top, width + dw, height + dh).clamp();

  /// A new plate-sized box in the lower middle of the photo (where plates usually are).
  static BlurBox plate(int index) => BlurBox(0.35 + (index % 3) * 0.05, 0.62 + (index % 3) * 0.05, 0.28, 0.1).clamp();

  /// Pixel block size for the pixelation: about 1/12 of the box's shorter side, at least 6 px.
  static int blockPx(double boxW, double boxH) => math.max(6, (math.min(boxW, boxH) / 12).round());
}
