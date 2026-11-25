import 'dart:math' as math;

/// v3.57.7 daily commute (design board 3): places saved once (Office, Home, Gym...) and started with one tap. Pure
/// Dart. The places stay on this phone (never sent to the group; a commute is ridden alone). The weekday reminder is
/// a local notification at the rider's usual time.
enum SavedPlaceKind { home, office, gym, other }

SavedPlaceKind savedPlaceKindOf(Object? v) => switch ('${v ?? ''}') {
      'home' => SavedPlaceKind.home,
      'office' => SavedPlaceKind.office,
      'gym' => SavedPlaceKind.gym,
      _ => SavedPlaceKind.other,
    };

class SavedPlace {
  final String id;
  final String label;
  final SavedPlaceKind kind;
  final double lat;
  final double lng;

  /// The address / place name shown under the label.
  final String address;

  /// Minutes after midnight of the usual departure (weekday reminder), null = no usual time.
  final int? usualMinute;

  /// Weekday reminder on (Mon-Fri at [usualMinute]).
  final bool remind;

  /// Text this contact when I arrive (a name the rider picked; the number stays in the emergency contacts).
  final bool tellOnArrival;

  const SavedPlace({
    required this.id,
    required this.label,
    required this.kind,
    required this.lat,
    required this.lng,
    this.address = '',
    this.usualMinute,
    this.remind = false,
    this.tellOnArrival = false,
  });

  bool get valid => lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0) && label.trim().length >= 2;

  static SavedPlace? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'], lng = raw['lng'];
    if (lat is! num || lng is! num) return null;
    final um = raw['usualMinute'];
    final p = SavedPlace(
      id: '${raw['id'] ?? ''}',
      label: '${raw['label'] ?? ''}'.trim(),
      kind: savedPlaceKindOf(raw['kind']),
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      address: '${raw['address'] ?? ''}',
      usualMinute: um is num && um >= 0 && um < 1440 ? um.toInt() : null,
      remind: raw['remind'] == true,
      tellOnArrival: raw['tellOnArrival'] == true,
    );
    return p.valid && p.id.isNotEmpty ? p : null;
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'kind': kind.name,
        'lat': lat,
        'lng': lng,
        'address': address,
        if (usualMinute != null) 'usualMinute': usualMinute,
        'remind': remind,
        'tellOnArrival': tellOnArrival,
      };

  SavedPlace copyWith({String? label, SavedPlaceKind? kind, double? lat, double? lng, String? address, int? usualMinute, bool clearUsual = false, bool? remind, bool? tellOnArrival}) => SavedPlace(
        id: id,
        label: label ?? this.label,
        kind: kind ?? this.kind,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        address: address ?? this.address,
        usualMinute: clearUsual ? null : (usualMinute ?? this.usualMinute),
        remind: remind ?? this.remind,
        tellOnArrival: tellOnArrival ?? this.tellOnArrival,
      );
}

class SavedPlaces {
  SavedPlaces._();

  static const int maxPlaces = 8;

  /// Closer than this to a place = "you are there" (it is not offered as the next destination).
  static const double hereM = 400;

  static double distanceM(double aLat, double aLng, double bLat, double bLng) {
    const r = 6371000.0, rad = math.pi / 180;
    final dLat = (bLat - aLat) * rad, dLng = (bLng - aLng) * rad;
    final x = math.pow(math.sin(dLat / 2), 2) + math.cos(aLat * rad) * math.cos(bLat * rad) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(x)));
  }

  /// What blocks saving [p] (null = fine).
  static String? error(SavedPlace p, List<SavedPlace> existing) {
    if (p.label.trim().length < 2) return 'Give the place a name.';
    if (p.label.trim().length > 30) return 'Keep the name short.';
    if (!p.valid) return 'Pick the place on the map.';
    final others = existing.where((e) => e.id != p.id).toList();
    if (others.length >= maxPlaces) return 'You can save up to $maxPlaces places.';
    if (others.any((e) => e.label.toLowerCase() == p.label.trim().toLowerCase())) return 'You already have a place with that name.';
    return null;
  }

  /// The order of the Home cards: the suggested place first, then home / office / gym / others by name.
  static List<SavedPlace> ordered(List<SavedPlace> places, {SavedPlace? first}) {
    int rank(SavedPlace p) => p.kind.index;
    final l = [...places]..sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    if (first != null) {
      l.removeWhere((p) => p.id == first.id);
      l.insert(0, first);
    }
    return l;
  }

  /// The place to feature now: not the one I am at; the one whose usual time is nearest ahead (within 3 h); else
  /// mornings (before 14:00) the office, later home; else the first one.
  static SavedPlace? suggest(List<SavedPlace> places, DateTime now, {double? lat, double? lng}) {
    if (places.isEmpty) return null;
    final away = [
      for (final p in places)
        if (lat == null || lng == null || distanceM(lat, lng, p.lat, p.lng) > hereM) p,
    ];
    final pool = away.isEmpty ? places : away;
    final minute = now.hour * 60 + now.minute;
    SavedPlace? best;
    var bestGap = 1 << 30;
    for (final p in pool) {
      final u = p.usualMinute;
      if (u == null) continue;
      final gap = u - minute;
      if (gap >= -30 && gap <= 180 && gap.abs() < bestGap) {
        best = p;
        bestGap = gap.abs();
      }
    }
    if (best != null) return best;
    final want = now.hour < 14 ? SavedPlaceKind.office : SavedPlaceKind.home;
    for (final p in pool) {
      if (p.kind == want) return p;
    }
    return ordered(pool).first;
  }

  /// "14 km", "800 m".
  static String distanceLabel(double m) => m < 1000 ? '${(m / 50).round() * 50} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} km';

  /// "9:10 AM" for minutes after midnight.
  static String timeLabel(int minute) {
    final h = minute ~/ 60, m = minute % 60;
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
  }

  /// The next weekday reminders (Mon-Fri) for [p] in the coming [days] days, after [now]; 10 minutes before the
  /// usual time. Empty when the reminder is off or there is no usual time.
  static List<DateTime> reminderTimes(SavedPlace p, DateTime now, {int days = 7}) {
    final u = p.usualMinute;
    if (!p.remind || u == null) return const [];
    final out = <DateTime>[];
    for (var d = 0; d <= days; d++) {
      final day = DateTime(now.year, now.month, now.day + d);
      if (day.weekday == DateTime.saturday || day.weekday == DateTime.sunday) continue;
      final at = DateTime(day.year, day.month, day.day, u ~/ 60, u % 60).subtract(const Duration(minutes: 10));
      if (at.isAfter(now)) out.add(at);
    }
    return out;
  }

  /// Rough minutes for [m] metres in town (no live traffic): 25 km/h plus 2 minutes, by road (x1.3).
  static int etaMinutes(double m) => ((m * 1.3) / (25000 / 60)).round() + 2;
}
