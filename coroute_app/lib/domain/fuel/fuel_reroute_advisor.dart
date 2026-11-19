import 'dart:math' as math;

import 'fuel_level.dart';

/// Fuel reroute with approval (3.55, round 25). Pure Dart: no Flutter, no I/O, clock passed in.
///
/// [decideFuelReroute] answers "should the rider be offered a fuel stop now, and which one?".
/// [FuelRerouteFlow] is the approval state machine around it: an offer is shown, the rider says
/// Go there / Not now (or ignores it: 20 s counts as Not now), and the route changes ONLY on Go there.
/// After Not now the rider is asked again only when the situation is worse (a higher need, the
/// range halved, the reserve reached), with the declined station skipped.
/// [RefuelDetector] notices a stop at a fuel station (stopped close to it for a few minutes) so the
/// app can ask "Filled up?" instead of guessing a fill.

/// How badly fuel is needed. Ordered: a higher index is worse.
enum FuelNeed {
  none,

  /// The fuel left does not reach the destination (with the reserve kept), but it is not low yet:
  /// offered only for a convenient station (close ahead, small detour) or the last one in range.
  plan,

  /// Below the low line (the larger of 50 km and a fifth of a full tank).
  low,

  /// 20 km or less before the reserve.
  urgent,

  /// 10 km or less, or already riding on the reserve.
  critical,
}

/// A fuel station the rider could go to, measured from the rider's position.
class FuelCandidate {
  const FuelCandidate({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    required this.reachKm,
    this.detourKm = 0,
    this.confirmed = true,
    this.openNow,
    this.brand,
    this.behind = false,
  });

  final String id;
  final String name;
  final double lat, lng;

  /// Distance to ride to reach it (along the route, plus the way off the route).
  final double reachKm;

  /// Extra distance compared with staying on the route (there and back to the route).
  final double detourKm;

  /// The station is known to sell this bike's fuel (false: type not mapped).
  final bool confirmed;

  /// Open right now (null: hours unknown). A station known to be closed is never offered.
  final bool? openNow;
  final String? brand;

  /// Behind the rider (only used to name the nearest one when nothing ahead is reachable).
  final bool behind;

  String get displayName => name.trim().isEmpty ? 'Petrol pump' : name.trim();
}

enum FuelRerouteKind { none, offer, noneReachable }

class FuelRerouteDecision {
  const FuelRerouteDecision._(this.kind, this.need, {this.station, this.usableKm, this.title = '', this.message = '', this.voice = ''});
  static const none = FuelRerouteDecision._(FuelRerouteKind.none, FuelNeed.none);

  /// An offer made by another rule (e.g. "fill up here before a long gap").
  factory FuelRerouteDecision.offerFor(FuelCandidate station, FuelNeed need,
          {double? usableKm, required String title, required String message, required String voice}) =>
      FuelRerouteDecision._(FuelRerouteKind.offer, need, station: station, usableKm: usableKm, title: title, message: message, voice: voice);

  final FuelRerouteKind kind;
  final FuelNeed need;

  /// offer: the station to go to. noneReachable: the nearest station of any kind (may be behind), or null.
  final FuelCandidate? station;
  final double? usableKm;
  final String title, message, voice;

  bool get isOffer => kind == FuelRerouteKind.offer;
}

String fuelKm(double km) {
  if (!km.isFinite || km < 0) return '0 km';
  if (km < 10) {
    final t = km.toStringAsFixed(1);
    return '${t.endsWith('.0') ? t.substring(0, t.length - 2) : t} km';
  }
  return '${km.round()} km';
}

/// The fixed low line used by the fuel warnings (kept identical to decideFuelWarning).
/// v3.64 (A9, owner-approved): 50 km, no longer a fifth of a full tank (a 405 km tank warned at 81 km even with
/// a pump 2 km ahead). The need-based part is [fuelLowByNeed]: under 1.5 x the next reliable pump ahead.
double fuelLowAtKm(double fullRangeKm) => 50.0;

FuelNeed fuelNeedFor({required double usableKm, required double fullRangeKm, double? remainingRouteKm, double? nextReliablePumpKm}) {
  if (usableKm <= 10) return FuelNeed.critical;
  if (usableKm <= 20) return FuelNeed.urgent;
  if (fuelLowByNeed(usableKm: usableKm, nextReliablePumpKm: nextReliablePumpKm, lowKm: fuelLowAtKm(fullRangeKm))) return FuelNeed.low;
  // usableKm already keeps the reserve aside: not reaching the end with it means a stop is needed.
  if (remainingRouteKm != null && remainingRouteKm.isFinite && remainingRouteKm > usableKm) return FuelNeed.plan;
  return FuelNeed.none;
}

/// Decides the fuel offer. [usableKm] is the range left BEFORE the reserve ([marginKm]).
/// [remainingRouteKm]: to the destination (null without a route). [candidates]: stations ahead
/// (and optionally behind, flagged), any order. [skipIds]: closed or declined stations.
/// [coverageKm]: how far ahead the stations are loaded (the last-station rule needs it).
FuelRerouteDecision decideFuelReroute({
  required double? usableKm,
  required double marginKm,
  required double fullRangeKm,
  double? remainingRouteKm,
  List<FuelCandidate> candidates = const [],
  Set<String> skipIds = const {},
  String? preferredBrand,
  String stationWord = 'fuel station',
  double planWindowKm = 5,
  double planMaxDetourKm = 2,
  double lowMaxDetourKm = 5,
  double coverageKm = 0,
  // v3.64 (A12): local hour of day (0-23). Between 21:00 and 06:00 pumps open 24 h (or known open) win, and an
  // offer for one with unknown hours says it may be closed.
  int? localHour,
}) {
  if (usableKm == null || usableKm.isNaN) return FuelRerouteDecision.none;
  final night = localHour != null && (localHour >= 21 || localHour < 6);
  final noun = stationWord.contains('charging') ? 'Battery' : 'Fuel'; // EV: "Battery low", "charging point"
  final usable = usableKm.isFinite ? math.max(0.0, usableKm) : double.infinity;
  if (!usable.isFinite) return FuelRerouteDecision.none;
  final margin = marginKm.isFinite && marginKm > 0 ? marginKm : 0.0;
  // A9: the next reliable (fuel type known, not closed) pump ahead, only when pumps are loaded that far.
  final reliableAhead = candidates.where((c) => !c.behind && c.confirmed && c.openNow != false && !skipIds.contains(c.id)
      && c.reachKm.isFinite && c.reachKm >= 0).map((c) => c.reachKm).toList()..sort();
  final nextReliable = reliableAhead.isNotEmpty && (coverageKm <= 0 || reliableAhead.first <= coverageKm) ? reliableAhead.first : null;
  final need = fuelNeedFor(usableKm: usable, fullRangeKm: fullRangeKm, remainingRouteKm: remainingRouteKm, nextReliablePumpKm: nextReliable);
  if (need == FuelNeed.none) return FuelRerouteDecision.none;

  bool usableStation(FuelCandidate c) =>
      !skipIds.contains(c.id) && c.openNow != false && c.reachKm.isFinite && c.reachKm >= 0 && c.detourKm.isFinite && c.detourKm >= 0;
  final ahead = candidates.where((c) => !c.behind && usableStation(c)).toList();
  // Urgent / critical: a station on the reserve still beats running dry; earlier tiers keep the reserve.
  final limit = need.index >= FuelNeed.urgent.index ? usable + margin : usable;
  var reachable = ahead.where((c) => c.reachKm <= limit).toList();

  if (need == FuelNeed.plan) {
    // "Last station in range" is only known when the stations are loaded beyond the range.
    final lastInRange = reachable.isEmpty || coverageKm < usable ? null : reachable.map((c) => c.reachKm).reduce(math.max);
    reachable = reachable.where((c) {
      final convenient = c.reachKm <= planWindowKm && c.detourKm <= planMaxDetourKm;
      // The last station before the fuel runs out is close: take it even with a longer detour.
      final lastChance = lastInRange != null && c.reachKm >= lastInRange - 0.5 && c.reachKm <= planWindowKm && c.detourKm <= lowMaxDetourKm;
      return convenient || lastChance;
    }).toList();
    if (reachable.isEmpty) return FuelRerouteDecision.none; // nothing convenient yet: ask later
  } else if (need == FuelNeed.low) {
    final small = reachable.where((c) => c.detourKm <= lowMaxDetourKm).toList();
    if (small.isNotEmpty) reachable = small;
  }

  if (reachable.isEmpty) {
    final all = candidates.where((c) => !skipIds.contains(c.id) && c.openNow != false && c.reachKm.isFinite && c.reachKm >= 0).toList()
      ..sort((a, b) => a.reachKm.compareTo(b.reachKm));
    final nearest = all.isEmpty ? null : all.first;
    final where = nearest == null
        ? 'No $stationWord mapped nearby yet.'
        : 'Nearest: ${nearest.displayName}, ${fuelKm(nearest.reachKm)}${nearest.behind ? ' behind you' : ' ahead'}.';
    return FuelRerouteDecision._(FuelRerouteKind.noneReachable, need,
        station: nearest,
        usableKm: usable,
        // Nothing known at all (offline, no data) is not the same as "none in range".
        title: nearest == null && candidates.isEmpty ? '$noun low' : (noun == 'Fuel' ? 'No fuel in range' : 'No charging in range'),
        message: 'About ${fuelKm(usable)} left before the reserve. $where Ride gently.',
        voice: '$noun low. ${candidates.isEmpty ? 'No $stationWord mapped nearby yet.' : 'No $stationWord in range.'} ${nearest == null ? '' : '${nearest.displayName} is ${fuelKm(nearest.reachKm)}${nearest.behind ? ' behind' : ' ahead'}.'}'
            .trim());
  }

  final brand = preferredBrand?.trim().toLowerCase();
  final hurry = need.index >= FuelNeed.urgent.index;
  double cost(FuelCandidate c) {
    var s = c.detourKm * 3 + c.reachKm * (hurry ? 1.0 : 0.15);
    if (!c.confirmed) s += hurry ? 2 : 4;
    if (c.openNow == null) s += 1;
    if (night && c.openNow != true) s += hurry ? 2 : 5;
    if (brand != null && brand.isNotEmpty) {
      final b = '${c.brand ?? ''} ${c.name}'.toLowerCase();
      if (b.contains(brand)) s -= 2;
    }
    return s;
  }

  reachable.sort((a, b) {
    final d = cost(a).compareTo(cost(b));
    return d != 0 ? d : a.reachKm.compareTo(b.reachKm);
  });
  final pick = reachable.first;
  final detour = pick.detourKm < 0.3 ? 'on your route' : '${fuelKm(pick.detourKm)} detour';
  final lead = switch (need) {
    FuelNeed.critical => usable <= 0 ? (noun == 'Fuel' ? 'On reserve fuel.' : 'Battery on reserve.') : '$noun very low.',
    FuelNeed.urgent || FuelNeed.low => '$noun low.',
    _ => noun == 'Fuel' ? 'Fuel will not last to the end.' : 'Charge will not last to the end.',
  };
  return FuelRerouteDecision._(FuelRerouteKind.offer, need,
      station: pick,
      usableKm: usable,
      title: lead.replaceAll('.', ''),
      message: '${pick.displayName} ${fuelKm(pick.reachKm)} ahead, $detour. About ${fuelKm(usable)} left.'
          '${night && pick.openNow != true ? ' It is late: it may be closed.' : ''} Go there?',
      voice: '$lead ${pick.displayName} ${fuelKm(pick.reachKm)} ahead, $detour. Go there?');
}

enum FuelFlowState { idle, offered, routing, declined }

/// The approval state machine. Times are epoch milliseconds (caller's clock).
///
/// idle --offer--> offered --Go there--> routing --reached/passed/cancelled--> idle
///                 offered --Not now / 20 s--> declined --(worse)--> offered
/// Never offers while an alarm or SOS is open; withdraws an open offer when one starts.
class FuelRerouteFlow {
  static const offerTimeoutMs = 20 * 1000;
  static const declineCooldownMs = 15 * 60 * 1000;
  static const minGapMs = 60 * 1000;

  /// A detour that never reports reached / passed (group stop, app restarted) stops blocking
  /// new offers after this long.
  static const routingMaxMs = 45 * 60 * 1000;

  FuelFlowState _state = FuelFlowState.idle;
  FuelRerouteDecision? _offer;
  int _offeredAt = 0;
  int _lastShownAt = -minGapMs;
  FuelNeed _declinedNeed = FuelNeed.none;
  double? _declinedUsableKm;
  int _declinedAt = 0;
  bool _declinedReserve = false;
  final Set<String> _declinedIds = {};
  String? _routingId;
  int _routingSince = 0;
  FuelNeed _warnedNoneNeed = FuelNeed.none;
  int _warnedNoneAt = -declineCooldownMs;

  FuelFlowState get state => _state;
  FuelRerouteDecision? get offer => _state == FuelFlowState.offered ? _offer : null;
  String? get routingStationId => _state == FuelFlowState.routing ? _routingId : null;
  Set<String> get declinedIds => Set.unmodifiable(_declinedIds);

  /// Seconds left before an open offer counts as Not now (0 when none).
  int secondsLeft(int now) => _state == FuelFlowState.offered ? math.max(0, ((_offeredAt + offerTimeoutMs - now) / 1000).ceil()) : 0;

  bool _worseThanDecline(FuelRerouteDecision d) {
    if (d.need.index > _declinedNeed.index) return true;
    final u = d.usableKm, was = _declinedUsableKm;
    if (u != null && was != null && was > 0 && u <= was / 2) return true;
    if (u != null && u <= 0 && !_declinedReserve) return true;
    return false;
  }

  /// Whether [d] should be shown now. Pure check; call [show] when it is.
  bool shouldShow(FuelRerouteDecision d, int now, {bool emergency = false}) {
    if (emergency || d.kind != FuelRerouteKind.offer || d.station == null) return false;
    switch (_state) {
      case FuelFlowState.routing:
        return false; // already going to a station
      case FuelFlowState.offered:
        // Replace an open offer only when it became more urgent (one prompt, never two).
        return d.need.index > (_offer?.need.index ?? 0) && d.station!.id != _offer?.station?.id;
      case FuelFlowState.declined:
        if (!_worseThanDecline(d)) return false;
        return now - _lastShownAt >= minGapMs || d.need == FuelNeed.critical;
      case FuelFlowState.idle:
        return now - _lastShownAt >= minGapMs || d.need == FuelNeed.critical;
    }
  }

  void show(FuelRerouteDecision d, int now) {
    _offer = d;
    _offeredAt = now;
    _lastShownAt = now;
    _state = FuelFlowState.offered;
  }

  /// Go there: returns the station to route to (null when no offer is open).
  FuelCandidate? accept(int now) {
    if (_state != FuelFlowState.offered || _offer?.station == null) return null;
    final s = _offer!.station!;
    _routingId = s.id;
    _routingSince = now;
    _state = FuelFlowState.routing;
    return s;
  }

  /// The rider chose a station themselves (tap on the map / sheet): the flow follows it.
  void routingTo(String stationId, int now) {
    _routingId = stationId;
    _routingSince = now;
    _state = FuelFlowState.routing;
  }

  /// Not now, or the 20 s timeout. The declined station is skipped in the next offers.
  void decline(int now) {
    if (_state != FuelFlowState.offered) return;
    final o = _offer;
    _declinedNeed = o?.need ?? FuelNeed.none;
    _declinedUsableKm = o?.usableKm;
    _declinedReserve = (o?.usableKm ?? 1) <= 0;
    _declinedAt = now;
    final id = o?.station?.id;
    if (id != null) _declinedIds.add(id);
    _state = FuelFlowState.declined;
  }

  /// An alarm / SOS opened, or the offer is no longer valid: it goes without counting as Not now.
  void withdraw() {
    if (_state == FuelFlowState.offered) _state = _declinedNeed == FuelNeed.none ? FuelFlowState.idle : FuelFlowState.declined;
  }

  /// Called on every fix: true when the open offer just timed out (treated as Not now).
  bool tick(int now) {
    if (_state == FuelFlowState.offered && now - _offeredAt >= offerTimeoutMs) {
      decline(now);
      return true;
    }
    if (_state == FuelFlowState.routing && now - _routingSince >= routingMaxMs) routeDone();
    // Declines are forgotten after the cooldown only if nothing got worse meanwhile: the
    // declined stations stay skipped (they are behind by then anyway).
    if (_state == FuelFlowState.declined && now - _declinedAt >= declineCooldownMs) {
      _declinedNeed = FuelNeed.none;
      _declinedUsableKm = null;
      _declinedReserve = false;
      _state = FuelFlowState.idle;
    }
    return false;
  }

  /// The routed station was reached or passed, or the detour was cancelled.
  void routeDone() {
    if (_state == FuelFlowState.routing) _state = FuelFlowState.idle;
    _routingId = null;
  }

  /// A routed station turned out closed: back to idle so the next one can be OFFERED (never auto-routed).
  void stationClosed(String id) {
    _declinedIds.add(id);
    var replace = false;
    if (_state == FuelFlowState.routing && _routingId == id) {
      routeDone();
      replace = true;
    }
    if (_state == FuelFlowState.offered && _offer?.station?.id == id) {
      _state = FuelFlowState.idle;
      replace = true;
    }
    if (replace) _lastShownAt = -minGapMs; // the next station is offered at once
  }

  /// A fill (manual or confirmed by the refuel detector): everything starts again.
  void refuelled() {
    _state = FuelFlowState.idle;
    _offer = null;
    _routingId = null;
    _declinedIds.clear();
    _declinedNeed = FuelNeed.none;
    _declinedUsableKm = null;
    _declinedReserve = false;
    _warnedNoneNeed = FuelNeed.none;
    _warnedNoneAt = -declineCooldownMs;
    _lastShownAt = -minGapMs;
  }

  /// "No station in range" is said once per need level (and again after 15 min at most).
  bool claimNoneReachable(FuelRerouteDecision d, int now, {bool emergency = false}) {
    if (emergency || d.kind != FuelRerouteKind.noneReachable) return false;
    if (_state == FuelFlowState.offered || _state == FuelFlowState.routing) return false;
    if (d.need.index > _warnedNoneNeed.index || now - _warnedNoneAt >= declineCooldownMs) {
      _warnedNoneNeed = d.need;
      _warnedNoneAt = now;
      return true;
    }
    return false;
  }
}

/// A fuel station the refuel detector watches.
class FuelSpot {
  const FuelSpot(this.id, this.name, this.lat, this.lng);
  final String id, name;
  final double lat, lng;
}

/// Notices a stop at a fuel station: within [radiusM] and slower than [stillMps] for [dwellMs]
/// (shorter for the station the rider was routed to). Fires once per visit; leaving
/// ([leaveM]) arms it again. The app ASKS "Filled up?"; it never counts a fill on its own.
class RefuelDetector {
  RefuelDetector({this.radiusM = 60, this.leaveM = 150, this.stillMps = 1.5, this.dwellMs = 3 * 60 * 1000, this.routedDwellMs = 2 * 60 * 1000});
  final double radiusM, leaveM, stillMps;
  final int dwellMs, routedDwellMs;

  String? _atId;
  int? _stillSince;
  bool _fired = false;

  String? get atStationId => _atId;

  /// Returns the station when the stop just became long enough.
  FuelSpot? onFix({required double lat, required double lng, required double speedMps, required int now,
      required Iterable<FuelSpot> spots, String? routedId}) {
    if (!lat.isFinite || !lng.isFinite) return null;
    FuelSpot? near;
    var best = double.infinity;
    for (final s in spots) {
      final d = _haversine(lat, lng, s.lat, s.lng);
      if (d < best) {
        best = d;
        near = s;
      }
    }
    if (_atId != null && (near == null || near.id != _atId || best > leaveM)) {
      final current = spots.where((s) => s.id == _atId).firstOrNull;
      final d = current == null ? double.infinity : _haversine(lat, lng, current.lat, current.lng);
      if (d > leaveM) {
        _atId = null;
        _stillSince = null;
        _fired = false;
      }
    }
    if (near == null || best > radiusM) {
      _stillSince = null;
      return null;
    }
    if (_atId != near.id) {
      _atId = near.id;
      _fired = false;
      _stillSince = null;
    }
    if (_fired) return null;
    final still = speedMps.isFinite ? speedMps < stillMps : true;
    if (!still) {
      _stillSince = null;
      return null;
    }
    _stillSince ??= now;
    final need = near.id == routedId ? routedDwellMs : dwellMs;
    if (now - _stillSince! >= need) {
      _fired = true;
      return near;
    }
    return null;
  }

  void reset() {
    _atId = null;
    _stillSince = null;
    _fired = false;
  }

  static double _haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180, dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }
}
