// v3.62 Profile_Insta (owner, 4 Dec 2026: "make it an Instagram profile kind of"). Pure Dart rules for the photo-grid
// profile: the header stats (own and public), how many columns fit, and the route shape drawn on a ride tile.
//
// Distance, ride counts and dates only: never speed, never a ranking. A value another rider hid is never a 0 or a
// blank; it is [ProfileStat.locked] and the screen draws a lock.
library;

import 'dart:math' as math;

/// One number in the header row ("63 Rides"). [value] is null when the number is not known yet ("-") or hidden.
class ProfileStat {
  const ProfileStat(this.id, this.label, this.value, {this.locked = false});

  /// Stable id for keys ("rides", "km", "friends", "clubs", "mutual", "crews").
  final String id;
  final String label;
  final String? value;

  /// Hidden by the rider: a lock, never a number.
  final bool locked;

  /// What the screen shows: the value, "-" while unknown, "" when locked (the lock icon stands in).
  String get shown => locked ? '' : (value ?? '-');

  /// What TalkBack reads ("63 rides", "Rides: hidden by rider").
  String get spoken => locked ? '$label: hidden by rider' : (value == null ? '$label: not loaded yet' : '$value ${label.toLowerCase()}');
}

class ProfileStats {
  ProfileStats._();

  /// My own header: rides and km as on Home (server totals, never below the phone's own count), friends once the
  /// friend list has loaded, clubs once the club list answered (null: the cell is left out).
  static List<ProfileStat> own({
    required int rides,
    required double km,
    int? friends,
    int? clubs,
  }) =>
      [
        ProfileStat('rides', rides == 1 ? 'Ride' : 'Rides', '$rides'),
        ProfileStat('km', 'km', thousands(km)),
        ProfileStat('friends', friends == 1 ? 'Friend' : 'Friends', friends == null ? null : '$friends'),
        if (clubs != null) ProfileStat('clubs', clubs == 1 ? 'Club' : 'Clubs', '$clubs'),
      ];

  /// v3.62 QA: the server's ride totals for my header: the larger of the profile totals (GET /me/profile, from the
  /// rides stored) and the Road cred counters (verified km and finished rides), each null until it answered. The
  /// profile totals alone showed "1 Ride · 3 km" for a rider with 60 rides on the Road cred record.
  static (double?, int?) serverTotals({double? statsKm, int? statsRides, double? credKm, int? credRides}) {
    double? km = statsKm;
    if (credKm != null && (km == null || credKm > km)) km = credKm;
    int? rides = statsRides;
    if (credRides != null && (rides == null || credRides > rides)) rides = credRides;
    return (km, rides);
  }

  /// v3.62 QA: my clubs = the clubs and crews I am in (crews from GET /crews, operator clubs from GET /clubs; one
  /// club listed by both counts once). Null while neither list has answered (the cell is left out, never "0").
  static int? clubCount({Iterable<String>? crewIds, Iterable<String>? clubCrewIds}) {
    if (crewIds == null && clubCrewIds == null) return null;
    return {...?crewIds, ...?clubCrewIds}.length;
  }

  /// Another rider's header. [trips] / [km] are null when the rider keeps totals for friends (a lock). Their own
  /// friend and club counts are not sent by the gateway, so the header shows what we share: mutual friends and crews
  /// in common.
  static List<ProfileStat> public({
    required int? trips,
    required double? km,
    required int mutualFriends,
    required int crewsInCommon,
  }) =>
      [
        ProfileStat('rides', trips == 1 ? 'Ride' : 'Rides', trips == null ? null : '$trips', locked: trips == null),
        ProfileStat('km', 'km', km == null ? null : thousands(km), locked: km == null),
        // v3.62 QA: "1 crews in common" read wrong: singular for one.
        ProfileStat('mutual', mutualFriends == 1 ? 'Mutual friend' : 'Mutual friends', '$mutualFriends'),
        if (crewsInCommon > 0) ProfileStat('crews', crewsInCommon == 1 ? 'Crew in common' : 'Crews in common', '$crewsInCommon'),
      ];

  /// "4,820"; non-finite or negative values are 0.
  static String thousands(num v) {
    final n = v.isFinite && v > 0 ? v.round() : 0;
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }
}

/// Layout numbers that keep the grid readable at x1.0 to x2.0 on a 360 dp phone.
class ProfileGridLayout {
  ProfileGridLayout._();

  /// The smallest tile, in dp at text scale 1.0.
  static const double minTile = 96;

  /// The smallest header stat cell, in dp at text scale 1.0.
  static const double minStat = 52;

  /// Columns of ride / patch tiles: up to 3, fewer with big text or a narrow screen, at least 1.
  static int columns(double width, double textScale, {double gap = 8, int max = 3}) {
    final s = textScale.isFinite && textScale > 0 ? textScale : 1.0;
    if (!width.isFinite || width <= 0) return 1;
    final n = ((width + gap) / (minTile * s + gap)).floor();
    return n.clamp(1, max);
  }

  /// The width of one tile for [columns] columns.
  static double tileWidth(double width, int columns, {double gap = 8}) => columns <= 1 ? width : (width - gap * (columns - 1)) / columns;

  /// True when the stats fit beside the avatar; false puts them on their own row under it.
  static bool statsBesideAvatar(double width, double avatar, int count, double textScale, {double gap = 16}) {
    if (count <= 0) return true;
    final s = textScale.isFinite && textScale > 0 ? textScale : 1.0;
    return (width - avatar - gap) / count >= minStat * s;
  }

  /// Stat cells per row when they have the whole width (all of them, or fewer with big text).
  static int statColumns(double width, int count, double textScale) {
    if (count <= 0) return 1;
    final s = textScale.isFinite && textScale > 0 ? textScale : 1.0;
    final n = (width / (minStat * s)).floor();
    return n.clamp(1, count);
  }
}

/// The shape of a ride, fitted into a unit box for a thumbnail: x and y in 0..1, north up, the aspect kept and the
/// shape centred. Coordinates only; speed and time are never read.
class RouteShape {
  RouteShape._();

  /// [points] as (lat, lng). Fewer than 2 usable points: an empty list (the tile shows a plain icon). At most
  /// [maxPoints] are kept, evenly picked, the first and last always.
  static List<(double, double)> fit(List<(double, double)> points, {int maxPoints = 120}) {
    final pts = [for (final p in points) if (p.$1.isFinite && p.$2.isFinite && p.$1.abs() <= 90 && p.$2.abs() <= 180) p];
    if (pts.length < 2) return const [];
    final kept = _thin(pts, maxPoints < 2 ? 2 : maxPoints);
    // Equirectangular: longitude shrinks with latitude.
    final midLat = kept.map((p) => p.$1).reduce((a, b) => a + b) / kept.length;
    final k = math.cos(midLat * math.pi / 180).abs().clamp(0.01, 1.0);
    final xs = [for (final p in kept) p.$2 * k];
    final ys = [for (final p in kept) p.$1];
    final minX = xs.reduce(math.min), maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
    final span = math.max(maxX - minX, maxY - minY);
    if (span <= 0) return const [];
    final offX = (span - (maxX - minX)) / 2, offY = (span - (maxY - minY)) / 2;
    return [
      for (var i = 0; i < kept.length; i++) ((xs[i] - minX + offX) / span, 1 - (ys[i] - minY + offY) / span),
    ];
  }

  static List<(double, double)> _thin(List<(double, double)> pts, int max) {
    if (pts.length <= max) return pts;
    final step = (pts.length - 1) / (max - 1);
    return [for (var i = 0; i < max; i++) pts[(i * step).round().clamp(0, pts.length - 1)]];
  }
}

/// "28 Nov" this year, "28 Nov 2025" before; "" for no time.
String profileTileDate(int ms, {DateTime? now}) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final n = now ?? DateTime.now();
  return d.year == n.year ? '${d.day} ${mo[d.month - 1]}' : '${d.day} ${mo[d.month - 1]} ${d.year}';
}
