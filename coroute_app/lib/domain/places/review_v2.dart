// v3.62 reviews (contract "Review chips", switch `reviewsV2`; boards Rev_QuickReview, Rev_StayReview, Rev_Report,
// Rev_MyReviews).
//
// Pure Dart. Each place type shows only its own rider chips, plus two on every type ("Worth the stop", "Good for the
// pack"). Neutral words only, never about money: the old money-worded chip `good_value` stays readable and is shown
// as "Worth the stop"; new reviews send `worth_stop`. Old chip ids stay where the board's chip means the same thing
// (tasty, quick, clean_toilets, bike_parking, air_pump, safe_parking), so older reviews keep counting.
//
// The old chips (EngagementConfig defaults, PlaceReviewSheet.tagsFor) are untouched: they drive the old screens.
import 'poi_category.dart';

/// The place types of the v3.62 chip table.
enum ReviewPlaceKind { food, stay, fuel, viewpoint, other }

/// One rider chip.
class ReviewChipV2 {
  const ReviewChipV2(this.id, this.label, {this.everyType = false});
  final String id;
  final String label;

  /// Shown on every place type (amber outline on the board).
  final bool everyType;
}

class ReviewChipsV2 {
  ReviewChipsV2._();

  static const ReviewChipV2 worthStop = ReviewChipV2('worth_stop', 'Worth the stop', everyType: true);
  static const ReviewChipV2 goodForPack = ReviewChipV2('good_for_pack', 'Good for the pack', everyType: true);
  static const List<ReviewChipV2> everyType = [worthStop, goodForPack];

  /// The contract's new chip ids.
  static const Set<String> newIds = {
    'rider_friendly', 'open_late', 'covered_parking', 'gear_drying', 'hot_water', 'quiet', 'fuel_quality', 'shade', 'worth_stop', 'good_for_pack',
  };

  /// The old money-worded id: readable, never sent by new apps.
  static const String legacyGoodValue = 'good_value';

  /// Chips that count as "bike friendly" (the gateway's BIKE_CHIPS in src/stop_intel.js, plus `covered_parking`).
  static const Set<String> bikeFriendly = {'bike_parking', 'safe_parking', 'safe', 'covered_parking'};

  static const Map<ReviewPlaceKind, List<ReviewChipV2>> _byKind = {
    ReviewPlaceKind.food: [
      ReviewChipV2('tasty', 'Good food'),
      ReviewChipV2('clean_toilets', 'Clean toilets'),
      ReviewChipV2('bike_parking', 'Safe bike parking'),
      ReviewChipV2('rider_friendly', 'Rider friendly'),
      ReviewChipV2('quick', 'Quick service'),
      ReviewChipV2('open_late', 'Open late'),
    ],
    ReviewPlaceKind.stay: [
      ReviewChipV2('covered_parking', 'Secure covered parking'),
      ReviewChipV2('gear_drying', 'Gear drying'),
      ReviewChipV2('hot_water', 'Hot water'),
      ReviewChipV2('rider_friendly', 'Rider friendly'),
      ReviewChipV2('quiet', 'Quiet'),
    ],
    ReviewPlaceKind.fuel: [
      ReviewChipV2('fuel_quality', 'Fuel quality'),
      ReviewChipV2('air_pump', 'Air for tyres'),
      ReviewChipV2('clean_toilets', 'Clean toilets'),
    ],
    ReviewPlaceKind.viewpoint: [
      ReviewChipV2('safe_parking', 'Safe to park'),
      ReviewChipV2('shade', 'Shade'),
    ],
    ReviewPlaceKind.other: [
      ReviewChipV2('rider_friendly', 'Rider friendly'),
      ReviewChipV2('safe_parking', 'Safe to park'),
      ReviewChipV2('shade', 'Shade'),
    ],
  };

  /// Old chip ids and their labels (older reviews show them as written, `good_value` as "Worth the stop").
  static const Map<String, String> _legacyLabels = {
    'good_value': 'Worth the stop',
    'clean': 'Clean',
    'safe': 'Safe',
    'hygienic': 'Hygienic',
    'great_view': 'Great view',
    'crowded': 'Crowded',
    'helpful': 'Helpful',
  };

  /// Place category (PoiCategory name or the gateway's category) -> chip kind; same grouping as the old chips.
  static ReviewPlaceKind kindOf(String category) => switch (category.toLowerCase()) {
        'food' => ReviewPlaceKind.food,
        'stay' => ReviewPlaceKind.stay,
        'fuel' || 'ev' => ReviewPlaceKind.fuel,
        'viewpoint' || 'heritage' => ReviewPlaceKind.viewpoint,
        _ => ReviewPlaceKind.other,
      };

  static ReviewPlaceKind kindOfPoi(PoiCategory c) => kindOf(c.name);

  /// The chips for one place type: its own, then the two on every type.
  static List<ReviewChipV2> forKind(ReviewPlaceKind k) => [..._byKind[k]!, ...everyType];

  static List<ReviewChipV2> forCategory(String category) => forKind(kindOf(category));

  /// A label for any chip id a review carries (new, old or unknown); unknown ids get a tidy label, never the raw id.
  static String labelFor(String id) {
    if (id == worthStop.id) return worthStop.label;
    if (id == goodForPack.id) return goodForPack.label;
    for (final list in _byKind.values) {
      for (final c in list) {
        if (c.id == id) return c.label;
      }
    }
    final legacy = _legacyLabels[id];
    if (legacy != null) return legacy;
    final words = id.replaceAll('_', ' ').trim();
    return words.isEmpty ? '' : '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static bool isBikeFriendly(String id) => bikeFriendly.contains(id);

  /// The ids to send: `good_value` becomes `worth_stop`, repeats dropped, only ids this place type offers.
  static List<String> toSend(Iterable<String> picked, String category) {
    final offered = {for (final c in forCategory(category)) c.id};
    final out = <String>[];
    for (final raw in picked) {
      final id = raw == legacyGoodValue ? worthStop.id : raw;
      if (offered.contains(id) && !out.contains(id)) out.add(id);
    }
    return out;
  }
}

/// "What is wrong with it?" on a review report.
enum ReviewReportReason {
  fake('fake', 'Fake, or the writer was not there'),
  rude('rude', 'Rude, hateful or personal'),
  contact('contact', 'Has a phone number or a link'),
  wrongPlace('wrong_place', 'About a different place'),
  other('other', 'Something else');

  const ReviewReportReason(this.wire, this.label);
  final String wire;
  final String label;
}

/// Stay review: "Room for riders" (space for helmets, jackets and wet boots).
enum StayRoom {
  plenty('plenty', 'Plenty'),
  tight('tight', 'A bit tight'),
  none('none', 'No room');

  const StayRoom(this.wire, this.label);
  final String wire;
  final String label;
}

/// Stay review: "Where did the bikes sleep?". v3.62 wire values are the gateway's `bikesSlept` values.
enum StayParking {
  coveredGate('inside_covered', 'Inside a gate, covered'),
  watched('open_watched', 'Open, but someone watched'),
  street('street', 'On the street');

  const StayParking(this.wire, this.label);
  final String wire;
  final String label;

  /// A gated, covered spot counts as bike friendly.
  bool get bikeFriendly => this == StayParking.coveredGate;
}

/// Stay review: "Would you stay again?".
enum StayAgain {
  yes('yes', 'Yes'),
  maybe('maybe', 'Maybe'),
  no('no', 'No');

  const StayAgain(this.wire, this.label);
  final String wire;
  final String label;
}

/// The extra fields of a stay review, sent with the review as `stay: { roomForRiders?, bikesSlept?, stayAgain? }`
/// (gateway build notes, round 2). Every key is optional; the gateway refuses any other key or value with 400
/// BAD_STAY, so nothing else is sent (no night count: the gateway has none).
class StayFields {
  const StayFields({this.room, this.parking, this.again});
  final StayRoom? room;
  final StayParking? parking;
  final StayAgain? again;

  bool get isEmpty => room == null && parking == null && again == null;

  Map<String, Object> toJson() => {
        if (room != null) 'roomForRiders': room!.wire,
        if (parking != null) 'bikesSlept': parking!.wire,
        if (again != null) 'stayAgain': again!.wire,
      };

  /// The review views' `stay` (sent back while `reviewsV2` is on); unknown values are dropped.
  static StayFields? fromJson(Object? j) {
    if (j is! Map) return null;
    T? pick<T extends Enum>(List<T> values, String Function(T) wire, Object? v) {
      for (final x in values) {
        if (wire(x) == v) return x;
      }
      return null;
    }

    final f = StayFields(
      room: pick(StayRoom.values, (r) => r.wire, j['roomForRiders']),
      parking: pick(StayParking.values, (p) => p.wire, j['bikesSlept']),
      again: pick(StayAgain.values, (a) => a.wire, j['stayAgain']),
    );
    return f.isEmpty ? null : f;
  }
}

/// Delete with undo: the review is soft-deleted and can be restored for [window].
class ReviewUndo {
  ReviewUndo._();
  static const Duration window = Duration(seconds: 10);

  static bool canRestore({required int deletedAtMs, required int nowMs}) => nowMs >= deletedAtMs && nowMs - deletedAtMs <= window.inMilliseconds;
}

/// One of my reviews (GET /me/place-reviews).
class MyPlaceReview {
  const MyPlaceReview({
    required this.reviewId,
    required this.placeId,
    required this.placeName,
    required this.rating,
    this.category = '',
    this.chips = const [],
    this.text = '',
    this.helpfulCount = 0,
    this.createdAt = 0,
    this.status = 'PUBLISHED',
    this.photosPending = 0,
    this.audience = '',
  });
  final String reviewId;
  final String placeId;
  final String placeName;
  final int rating;
  final String category;
  final List<String> chips;
  final String text;
  final int helpfulCount;
  final int createdAt;
  final String status;
  final int photosPending;

  /// Who sees my name on it (`everyone|club|friends|me`), '' when the gateway did not say.
  final String audience;

  /// "5 of 5 · Secure covered parking, Gear drying".
  String get summaryLine {
    final c = [for (final id in chips) ReviewChipsV2.labelFor(id)].where((s) => s.isNotEmpty).join(', ');
    return c.isEmpty ? '$rating of 5' : '$rating of 5 · $c';
  }

  /// "12 helpful", '' when none.
  String get helpfulLine => helpfulCount <= 0 ? '' : '$helpfulCount helpful';

  static MyPlaceReview? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['reviewId']?.toString() ?? '';
    final rating = (j['rating'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || rating < 1 || rating > 5) return null;
    int n(Object? v) => v is num && v > 0 ? v.toInt() : 0;
    return MyPlaceReview(
      reviewId: id,
      placeId: j['placeId']?.toString() ?? '',
      placeName: (j['placeName']?.toString() ?? '').trim(),
      rating: rating,
      category: j['category']?.toString() ?? '',
      chips: [if (j['chips'] is List) for (final c in j['chips'] as List) if (c is String && c.isNotEmpty) c],
      text: j['text']?.toString() ?? '',
      helpfulCount: n(j['helpfulCount']),
      createdAt: n(j['createdAt']),
      status: j['status']?.toString() ?? 'PUBLISHED',
      photosPending: n(j['photosPending']),
      audience: j['audience']?.toString() ?? '',
    );
  }

  static List<MyPlaceReview> listFrom(Object? raw) {
    final list = raw is Map ? raw['reviews'] : raw;
    return [if (list is List) for (final x in list) ?MyPlaceReview.fromJson(x)];
  }
}

/// Route filters for GET /places/suggest (`bikeParking=1&toilets=1&openLate=1&stays=1`).
class SuggestFilters {
  const SuggestFilters({this.bikeParking = false, this.toilets = false, this.openLate = false, this.stays = false});
  final bool bikeParking;
  final bool toilets;
  final bool openLate;
  final bool stays;

  bool get any => bikeParking || toilets || openLate || stays;

  Map<String, String> toQuery() => {
        if (bikeParking) 'bikeParking': '1',
        if (toilets) 'toilets': '1',
        if (openLate) 'openLate': '1',
        if (stays) 'stays': '1',
      };
}
