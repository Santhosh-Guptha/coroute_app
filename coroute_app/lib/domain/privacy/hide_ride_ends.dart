import 'private_places.dart';

/// v3.62 part D (item 16): "Hide where your ride starts and ends?" (pure Dart).
///
/// A rider with NO privacy zone who shares a route / ride card is asked once (per rider, remembered): a zone around
/// the ride's start (where most rides begin: home) hides it on every card, track and live map from then on. Cards
/// already leave off the first and last 500 m (TripCardPrivacy.defaultTrimM); the zone adds the start area itself.
class HideRideEnds {
  HideRideEnds._();

  /// SharedPreferences key prefix; the real key is per rider ([keyFor]).
  static const String prefKey = 'hide_ride_ends_asked_v1';

  static String keyFor(String riderId) => '$prefKey@$riderId';

  static const String zoneLabel = 'Ride start';

  /// Ask only when somebody is signed in (a zone saved with nobody known would go to the old shared list), the rider
  /// has no zone yet, was never asked, and the route has a real start point.
  static bool shouldAsk({required String? riderId, required bool hasZones, required bool asked, required (double, double)? start}) {
    if (riderId == null || riderId.isEmpty) return false;
    if (hasZones || asked) return false;
    return start != null;
  }

  /// The first usable point of a raw (untrimmed) route, or null.
  static (double, double)? startOf(Iterable<(double, double)> points) {
    for (final p in points) {
      final (lat, lng) = p;
      if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180 || (lat == 0 && lng == 0)) continue;
      return p;
    }
    return null;
  }

  /// The zone made by "Hide start and end": the default radius new zones get.
  static PrivatePlace zoneAt((double, double) start) =>
      PrivatePlace(label: zoneLabel, lat: start.$1, lng: start.$2, radiusM: PrivatePlaces.defaultRadiusM);
}
