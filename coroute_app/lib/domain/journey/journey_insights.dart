import 'dart:math' as math;

import 'sun_times.dart';

/// v3.65 ride journey (design "CoRoute Ride Journey"): the pure rules behind the ride report's story.
/// Everything here is computed from the ride's real data; when a fact is unknown the item is left
/// out (never a guessed number). No Flutter imports, so all of it is unit tested.

enum DayPhase { night, firstLight, day, evening }

class JourneyRules {
  JourneyRules._();

  static const Duration _dawnBefore = Duration(minutes: 40);
  static const Duration _dawnAfter = Duration(minutes: 60);
  static const Duration _duskBefore = Duration(minutes: 75);
  static const Duration _duskAfter = Duration(minutes: 40);

  /// Time-of-day phase of [tsMs] at [lat], [lng]: night, first light (40 min before to 60 min after
  /// sunrise), day, evening (75 min before to 40 min after sunset). Without sun times (polar, or no
  /// position) the local clock decides: 05-07 first light, 07-17 day, 17-19 evening.
  static DayPhase phaseAt(int tsMs, double? lat, double? lng) {
    final local = DateTime.fromMillisecondsSinceEpoch(tsMs);
    if (lat == null || lng == null || (lat == 0 && lng == 0)) return _byClock(local.hour);
    final sun = SunTimes.forDay(solarDay(tsMs, lng), lat, lng);
    final r = sun.sunrise?.millisecondsSinceEpoch, s = sun.sunset?.millisecondsSinceEpoch;
    if (r == null || s == null) return _byClock(local.hour);
    if (tsMs >= r - _dawnBefore.inMilliseconds && tsMs < r + _dawnAfter.inMilliseconds) return DayPhase.firstLight;
    if (tsMs >= s - _duskBefore.inMilliseconds && tsMs < s + _duskAfter.inMilliseconds) return DayPhase.evening;
    if (tsMs >= r + _dawnAfter.inMilliseconds && tsMs < s - _duskBefore.inMilliseconds) return DayPhase.day;
    return DayPhase.night;
  }

  /// The calendar day at the ride's position (from longitude, not the phone's time zone), so sun
  /// times are right even when the phone is set to another zone.
  static DateTime solarDay(int tsMs, double lng) {
    final t = DateTime.fromMillisecondsSinceEpoch(tsMs, isUtc: true).add(Duration(minutes: (lng * 4).round()));
    return DateTime.utc(t.year, t.month, t.day);
  }

  static DayPhase _byClock(int h) {
    if (h >= 5 && h < 7) return DayPhase.firstLight;
    if (h >= 7 && h < 17) return DayPhase.day;
    if (h >= 17 && h < 19) return DayPhase.evening;
    return DayPhase.night;
  }

  /// The sunrise that happened during the ride (ms), or null. Checks the start day and the next day.
  static int? sunriseDuring({required int startMs, required int endMs, double? lat, double? lng}) =>
      _eventDuring(startMs, endMs, lat, lng, rise: true);

  /// The sunset that happened during the ride (ms), or null.
  static int? sunsetDuring({required int startMs, required int endMs, double? lat, double? lng}) =>
      _eventDuring(startMs, endMs, lat, lng, rise: false);

  static int? _eventDuring(int startMs, int endMs, double? lat, double? lng, {required bool rise}) {
    if (lat == null || lng == null || (lat == 0 && lng == 0) || endMs <= startMs) return null;
    final d0 = solarDay(startMs, lng);
    for (var i = 0; i < 2; i++) {
      final d = DateTime.utc(d0.year, d0.month, d0.day + i);
      final sun = SunTimes.forDay(d, lat, lng);
      final t = (rise ? sun.sunrise : sun.sunset)?.millisecondsSinceEpoch;
      if (t != null && t >= startMs && t <= endMs) return t;
    }
    return null;
  }

  /// "NIGHT RIDE · 5 RIDERS", "SUNRISE RIDE · SOLO", "MORNING RIDE · 3 RIDERS".
  /// Night ride: started before 05:00 or after sunset. Sunrise ride: started in first light.
  /// Sunset ride: sunset happened during the ride.
  static String kicker({required int startMs, required int endMs, double? lat, double? lng, required int riders}) {
    final local = DateTime.fromMillisecondsSinceEpoch(startMs);
    String kind;
    final phase = phaseAt(startMs, lat, lng);
    final sunsetMs = (lat == null || lng == null) ? null : SunTimes.forDay(solarDay(startMs, lng), lat, lng).sunset?.millisecondsSinceEpoch;
    if (local.hour < 5 || phase == DayPhase.night || (sunsetMs != null && startMs >= sunsetMs)) {
      kind = 'NIGHT RIDE';
    } else if (phase == DayPhase.firstLight) {
      kind = 'SUNRISE RIDE';
    } else if (sunsetDuring(startMs: startMs, endMs: endMs, lat: lat, lng: lng) != null || phase == DayPhase.evening) {
      kind = 'SUNSET RIDE';
    } else if (local.hour < 12) {
      kind = 'MORNING RIDE';
    } else if (local.hour < 17) {
      kind = 'AFTERNOON RIDE';
    } else {
      kind = 'EVENING RIDE';
    }
    final who = riders <= 1 ? 'SOLO' : '$riders RIDERS';
    return '$kind · $who';
  }

  /// Where the route's colour changes with the time of day: (fraction of the route 0..1, phase),
  /// one entry at the start and one at every change, for a night-blue → amber → gold line.
  static List<(double, DayPhase)> phaseStops(List<int> timestamps, double? lat, double? lng) {
    final out = <(double, DayPhase)>[];
    if (timestamps.isEmpty) return out;
    final n = timestamps.length;
    DayPhase? last;
    for (var i = 0; i < n; i++) {
      final p = phaseAt(timestamps[i], lat, lng);
      if (p != last) {
        out.add((n == 1 ? 0.0 : i / (n - 1), p));
        last = p;
      }
    }
    return out;
  }

  static const List<String> _words = ['', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve'];

  /// The share card's two-line line: "Into the sunrise,\nfive of us." / "Under the stars,\njust me."
  static String tagline({required DayPhase startPhase, required bool sunrise, required bool sunset, required int riders}) {
    final first = sunrise
        ? 'Into the sunrise,'
        : sunset
            ? 'Into the sunset,'
            : switch (startPhase) {
                DayPhase.night => 'Under the stars,',
                DayPhase.firstLight => 'At first light,',
                DayPhase.day => 'On the open road,',
                DayPhase.evening => 'Into the evening,',
              };
    final who = riders <= 1 ? 'just me.' : (riders < _words.length ? '${_words[riders]} of us.' : '$riders of us.');
    return '$first\n$who';
  }

  static String chapterTitle(DayPhase p) => switch (p) {
        DayPhase.night => 'Under the stars',
        DayPhase.firstLight => 'First light',
        DayPhase.day => 'On the road',
        DayPhase.evening => 'Into the evening',
      };
}

// ---------------------------------------------------------------------------------------------- highlights

enum HighlightKind { sunrise, longestStop, topSpeed, personalBest, firstVisit }

class JourneyHighlight {
  final HighlightKind kind;
  final String title;
  final String subtitle;
  const JourneyHighlight(this.kind, this.title, this.subtitle);
}

class JourneyHighlights {
  JourneyHighlights._();

  /// Highlight cards from real data only. [hm] formats a time ("06:17"); [dur] a duration ("27 min").
  static List<JourneyHighlight> build({
    int? sunriseMs,
    String sunrisePlace = '',
    int? longestStopMs,
    int? longestStopStartMs,
    String longestStopPlace = '',
    double topSpeedKmh = 0,
    double distanceKm = 0,
    List<double> previousDistancesKm = const [],
    String destination = '',
    List<String> previousDestinations = const [],
    required String Function(int ms) hm,
    required String Function(int ms) dur,
  }) {
    final out = <JourneyHighlight>[];
    if (sunriseMs != null) {
      out.add(JourneyHighlight(HighlightKind.sunrise, 'Rode into sunrise',
          'First light at about ${hm(sunriseMs)}${sunrisePlace.isEmpty ? '' : ' near $sunrisePlace'}'));
    }
    if (longestStopMs != null && longestStopMs >= 5 * 60000) {
      final where = longestStopPlace.isEmpty ? 'Longest stop' : '${dur(longestStopMs)} at $longestStopPlace';
      final sub = longestStopStartMs != null
          ? 'Longest stop, ${hm(longestStopStartMs)} to ${hm(longestStopStartMs + longestStopMs)}'
          : 'Longest stop of the ride';
      out.add(JourneyHighlight(HighlightKind.longestStop, longestStopPlace.isEmpty ? '${dur(longestStopMs)} break' : where, sub));
    }
    if (topSpeedKmh >= 5) {
      out.add(JourneyHighlight(HighlightKind.topSpeed, 'Top speed ${topSpeedKmh.round()} km/h', 'Your fastest moment on this ride'));
    }
    if (previousDistancesKm.isNotEmpty && distanceKm > 0) {
      final best = previousDistancesKm.reduce(math.max);
      if (distanceKm > best + 0.5) {
        out.add(JourneyHighlight(HighlightKind.personalBest, 'Your longest ride yet',
            '${distanceKm.round()} km, ${(distanceKm - best).round()} km more than before'));
      }
    }
    final dest = destination.trim().toLowerCase();
    if (dest.isNotEmpty && previousDestinations.isNotEmpty && !previousDestinations.any((d) => d.trim().toLowerCase() == dest)) {
      out.add(JourneyHighlight(HighlightKind.firstVisit, 'First ride to ${destination.trim()}', 'A new place on your map'));
    }
    return out;
  }
}

// ---------------------------------------------------------------------------------------------- badges

class JourneyBadge {
  final String id;
  final String title;
  final String subtitle;
  final bool earned;

  /// 0..1 towards a goal not earned yet (null for earned badges).
  final double? progress;
  const JourneyBadge(this.id, this.title, this.subtitle, {this.earned = true, this.progress});
}

class JourneyBadges {
  JourneyBadges._();

  static const List<int> clubs = [100, 200, 300, 500, 1000];

  /// Badges this ride earned, plus the next distance club as a goal (not earned).
  static List<JourneyBadge> forRide({required int startMs, required double distanceKm, required int riders, required bool rodeIntoSunrise}) {
    final out = <JourneyBadge>[];
    final local = DateTime.fromMillisecondsSinceEpoch(startMs);
    if (startMs > 0 && local.hour < 4) out.add(const JourneyBadge('night_owl', 'Night owl', 'started before 4 AM'));
    int? club;
    for (final c in clubs) {
      if (distanceKm >= c) club = c;
    }
    if (club != null) out.add(JourneyBadge('club_$club', '$club km club', 'in one ride'));
    if (rodeIntoSunrise) out.add(const JourneyBadge('sunrise_rider', 'Sunrise rider', 'on the road at first light'));
    if (riders >= 3) out.add(JourneyBadge('crew_$riders', 'Crew of $riders', 'rode together'));
    for (final c in clubs) {
      if (distanceKm < c) {
        final left = (c - distanceKm).ceil();
        out.add(JourneyBadge('club_$c', '$c km club', '$left km to go', earned: false, progress: (distanceKm / c).clamp(0.0, 1.0)));
        break;
      }
    }
    return out;
  }

  /// Ids of [badges] earned now and not in [alreadyEarned] (shown as "new").
  static Set<String> newOnes(List<JourneyBadge> badges, Set<String> alreadyEarned) =>
      {for (final b in badges) if (b.earned && !alreadyEarned.contains(b.id)) b.id};
}

// ---------------------------------------------------------------------------------------------- crew

class CrewInput {
  final String userId;
  final String name;
  final double distanceKm;
  final int movingMs;
  final int restMs;
  final bool trackAvailable;
  final int offlineMs;

  /// The gateway's "route partly not recorded" flag (MemberReport.partlyRecorded).
  final bool partlyRecorded;
  const CrewInput({required this.userId, required this.name, required this.distanceKm, required this.movingMs, required this.restMs, this.trackAvailable = true, this.offlineMs = 0, this.partlyRecorded = false});
}

enum CrewNote { none, noRoute, notRecorded, noSignal, shorter }

class CrewCard {
  final String userId;
  final String name;
  final double distanceKm;
  final int movingMs;
  final int restMs;

  /// Average riding speed; null when unknown or implausible (then [note] says why).
  final double? avgKmh;

  /// Distance as a share of the longest in the group (for the bar).
  final double fraction;
  final List<String> honours;
  final CrewNote note;
  final String noteText;
  const CrewCard({required this.userId, required this.name, required this.distanceKm, required this.movingMs, required this.restMs, required this.avgKmh, required this.fraction, required this.honours, required this.note, required this.noteText});
}

class JourneyCrew {
  JourneyCrew._();

  /// Above this average riding speed the recorded route must have gaps (a tracker that stopped
  /// while the bike kept going makes distance / riding time impossible).
  static const double implausibleAvgKmh = 90;

  static List<CrewCard> cards(List<CrewInput> riders) {
    if (riders.isEmpty) return const [];
    final maxKm = riders.map((r) => r.distanceKm).reduce(math.max);
    double? avgOf(CrewInput r) => r.movingMs >= 5 * 60000 && r.distanceKm > 0 ? r.distanceKm / (r.movingMs / 3600000) : null;
    final full = riders.where((r) => maxKm > 0 && r.distanceKm >= 0.9 * maxKm && r.trackAvailable).toList();
    String? leastStopped;
    if (full.length >= 2) {
      final withRest = full.where((r) => r.restMs > 0).toList()..sort((a, b) => a.restMs.compareTo(b.restMs));
      if (withRest.isNotEmpty) leastStopped = withRest.first.userId;
    }
    String? fastest;
    if (full.length >= 2) {
      double best = 0;
      for (final r in full) {
        final a = avgOf(r);
        if (a != null && a <= implausibleAvgKmh && a > best) {
          best = a;
          fastest = r.userId;
        }
      }
    }
    final out = <CrewCard>[];
    for (final r in riders) {
      final raw = avgOf(r);
      final implausible = raw != null && raw > implausibleAvgKmh;
      var note = CrewNote.none;
      var text = '';
      if (!r.trackAvailable) {
        note = CrewNote.noRoute;
        text = 'No route from this phone. Distance and time are estimates.';
      } else if (implausible || r.partlyRecorded) {
        note = CrewNote.notRecorded;
        text = 'Part of this route was not recorded: the phone stopped tracking for a while.';
      } else if (r.offlineMs >= 10 * 60000) {
        note = CrewNote.noSignal;
        text = 'No signal for ${(r.offlineMs / 60000).round()} min: part of the route may be missing.';
      } else if (maxKm > 0 && r.distanceKm < 0.8 * maxKm) {
        note = CrewNote.shorter;
        text = '${(maxKm - r.distanceKm).round()} km fewer than the group: joined late, left early, or tracking stopped.';
      }
      final honours = <String>[
        if (riders.length >= 2 && maxKm > 0 && (r.distanceKm - maxKm).abs() < 0.5) 'Longest ride',
        if (r.userId == leastStopped) 'Least time stopped',
        if (r.userId == fastest) 'Fastest average',
      ];
      out.add(CrewCard(
        userId: r.userId,
        name: r.name,
        distanceKm: r.distanceKm,
        movingMs: r.movingMs,
        restMs: r.restMs,
        avgKmh: implausible || !r.trackAvailable ? null : raw,
        fraction: maxKm > 0 ? (r.distanceKm / maxKm).clamp(0.0, 1.0) : 0,
        honours: honours,
        note: note,
        noteText: text,
      ));
    }
    out.sort((a, b) => b.distanceKm.compareTo(a.distanceKm));
    return out;
  }
}

// ---------------------------------------------------------------------------------------------- story

enum StoryKind { stop, crew, safety, milestone, other }

enum StoryFilter { all, stops, crew, safety }

class StoryChapter<T> {
  final int number;
  final DayPhase phase;
  final List<T> items;
  const StoryChapter(this.number, this.phase, this.items);
  String get title => JourneyRules.chapterTitle(phase);
}

class JourneyStory {
  JourneyStory._();

  static const Set<String> _safety = {
    'SOS', 'POSSIBLE_INCIDENT', 'INCIDENT_CHECK', 'NO_REPLY', 'SOS_RESPONSE', 'OFFLINE', 'SEPARATED', 'OVERSPEED',
    'BEHIND_SWEEPER', 'LOW_BATTERY', 'STALE_UPDATE', 'ROAD_HAZARD', 'FOLLOW_UP', 'OFF_ROUTE',
  };
  static const Set<String> _crew = {
    'JOINED', 'LEFT', 'ROLE_CHANGED', 'STOP_ADDED', 'STOP_SUGGESTED', 'STOP_SKIPPED', 'ROUTE_CHANGED', 'VEHICLE_SWAP',
    'CORIDE', 'CHECK_IN', 'STATUS',
  };
  static const Set<String> _stops = {'STOPPED', 'STOP_REACHED', 'STOP_ALL_REACHED', 'STOP_PASSED'};
  static const Set<String> _milestones = {'TRIP_STARTED', 'TRIP_ENDED', 'TRIP_PAUSED', 'TRIP_RESUMED', 'DESTINATION_REACHED', 'DESTINATION_ALL_REACHED'};

  static StoryKind kindOf(String type) {
    if (_safety.contains(type)) return StoryKind.safety;
    if (_crew.contains(type)) return StoryKind.crew;
    if (_stops.contains(type)) return StoryKind.stop;
    if (_milestones.contains(type)) return StoryKind.milestone;
    return StoryKind.other;
  }

  static bool shows(StoryFilter f, StoryKind k) => switch (f) {
        StoryFilter.all => true,
        StoryFilter.stops => k == StoryKind.stop || k == StoryKind.milestone,
        StoryFilter.crew => k == StoryKind.crew,
        StoryFilter.safety => k == StoryKind.safety,
      };

  /// Groups time-ordered items into chapters: a new chapter whenever the time-of-day phase changes.
  static List<StoryChapter<T>> chapters<T>(List<T> items, int Function(T) tsOf, {double? lat, double? lng}) {
    final sorted = List<T>.of(items)..sort((a, b) => tsOf(a).compareTo(tsOf(b)));
    final out = <StoryChapter<T>>[];
    for (final it in sorted) {
      final p = JourneyRules.phaseAt(tsOf(it), lat, lng);
      if (out.isEmpty || out.last.phase != p) {
        out.add(StoryChapter<T>(out.length + 1, p, [it]));
      } else {
        out.last.items.add(it);
      }
    }
    return out;
  }
}

// ---------------------------------------------------------------------------------------------- safety recap

class SafetyIn {
  /// 'SOS', 'CRASH', 'RIDER_DOWN', ... (the report's SOS kind), or a timeline type such as
  /// 'POSSIBLE_INCIDENT'.
  final String kind;
  final bool auto;

  /// How it closed (report SosRecapItem.closedHow): 'false_alarm' / 'cancelled' (the rider said OK),
  /// 'resolved' (closed by others), 'system' / 'ride_ended' / 'expired' (closed by CoRoute), 'open'.
  final String closedHow;
  const SafetyIn({required this.kind, this.auto = false, this.closedHow = 'resolved'});
}

class SafetyRecap {
  final int sos;
  final int crash;
  final int riderDown;
  final int incidents;
  final int saidOk;
  final int closedByOthers;
  final int autoClosed;
  final int open;

  /// Alerts whose closing is not known (an older report without details): no "all closed" claim.
  final int unknown;
  const SafetyRecap({this.sos = 0, this.crash = 0, this.riderDown = 0, this.incidents = 0, this.saidOk = 0, this.closedByOthers = 0, this.autoClosed = 0, this.open = 0, this.unknown = 0});

  int get alerts => sos + crash + riderDown;
  bool get isEmpty => alerts == 0 && incidents == 0;

  /// "5 SOS alerts during the ride, all closed" / "No SOS on this ride".
  String get headline {
    if (alerts == 0) return incidents == 0 ? 'No SOS on this ride' : '$incidents ${incidents == 1 ? 'safety check' : 'safety checks'}, no SOS';
    final parts = <String>[
      if (sos > 0) '$sos SOS',
      if (crash > 0) '$crash crash ${crash == 1 ? 'alert' : 'alerts'}',
      if (riderDown > 0) '$riderDown rider down',
    ];
    final what = parts.length == 1 && sos > 0 ? '$sos SOS ${sos == 1 ? 'alert' : 'alerts'}' : parts.join(', ');
    if (open > 0) return '$what during the ride, $open still open';
    return unknown > 0 ? '$what during the ride' : '$what during the ride, all closed';
  }

  /// "3 closed by the rider (I am OK), 1 closed by others, 1 closed by CoRoute".
  String get closures => <String>[
        if (saidOk > 0) '$saidOk closed by the rider (I am OK)',
        if (closedByOthers > 0) '$closedByOthers closed by others',
        if (autoClosed > 0) '$autoClosed closed by CoRoute',
      ].join(', ');

  static SafetyRecap of(Iterable<SafetyIn> events) {
    var sos = 0, crash = 0, down = 0, inc = 0, ok = 0, others = 0, auto = 0, open = 0, unknown = 0;
    for (final e in events) {
      final k = e.kind.toUpperCase();
      if (k == 'POSSIBLE_INCIDENT' || k == 'INCIDENT_CHECK') {
        inc++;
        continue;
      }
      if (k == 'CRASH' || k == 'AUTO_CRASH') {
        crash++;
      } else if (k == 'RIDER_DOWN' || k == 'NEARBY_REPORT' || k == 'MEMBER_REPORT') {
        down++;
      } else {
        sos++;
      }
      switch (e.closedHow) {
        case 'open':
          open++;
        case 'false_alarm' || 'cancelled':
          ok++;
        case 'system' || 'ride_ended' || 'expired':
          auto++;
        case '' || 'unknown':
          unknown++;
        default:
          others++;
      }
    }
    return SafetyRecap(sos: sos, crash: crash, riderDown: down, incidents: inc, saidOk: ok, closedByOthers: others, autoClosed: auto, open: open, unknown: unknown);
  }
}

// ---------------------------------------------------------------------------------------------- stops on the map

class StopIn {
  final String userId;
  final double lat;
  final double lng;
  final int startMs;
  final int endMs;
  final String place;
  const StopIn({required this.userId, required this.lat, required this.lng, required this.startMs, required this.endMs, this.place = ''});
}

class JourneyStop {
  final int number;
  final double lat;
  final double lng;
  final int startMs;
  final int endMs;
  final String place;
  final Set<String> riders;
  const JourneyStop({required this.number, required this.lat, required this.lng, required this.startMs, required this.endMs, required this.place, required this.riders});
  int get durationMs => endMs - startMs;
}

class JourneyStops {
  JourneyStops._();

  static double metres(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180, dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) + math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a.toDouble()));
  }

  /// One numbered stop per place the group waited: riders' waits that overlap in time (2 min slack)
  /// within [radiusM] of each other merge into one stop. Waits shorter than [minMs] are left out.
  /// Numbered 1..n by start time.
  static List<JourneyStop> merge(List<StopIn> waits, {double radiusM = 400, int minMs = 3 * 60000}) {
    final w = waits.where((s) => s.endMs - s.startMs >= minMs && !(s.lat == 0 && s.lng == 0)).toList()..sort((a, b) => a.startMs.compareTo(b.startMs));
    final groups = <List<StopIn>>[];
    for (final s in w) {
      List<StopIn>? into;
      for (final g in groups) {
        final gEnd = g.map((x) => x.endMs).reduce(math.max);
        final c = g.first;
        if (s.startMs <= gEnd + 120000 && metres(c.lat, c.lng, s.lat, s.lng) <= radiusM) {
          into = g;
          break;
        }
      }
      if (into != null) {
        into.add(s);
      } else {
        groups.add([s]);
      }
    }
    final out = <JourneyStop>[];
    for (final g in groups) {
      final lat = g.map((x) => x.lat).reduce((a, b) => a + b) / g.length;
      final lng = g.map((x) => x.lng).reduce((a, b) => a + b) / g.length;
      final place = g.map((x) => x.place).firstWhere((p) => p.isNotEmpty, orElse: () => '');
      out.add(JourneyStop(
        number: out.length + 1,
        lat: lat,
        lng: lng,
        startMs: g.map((x) => x.startMs).reduce(math.min),
        endMs: g.map((x) => x.endMs).reduce(math.max),
        place: place,
        riders: {for (final x in g) x.userId},
      ));
    }
    return out;
  }
}

/// Screen-space de-overlap for numbered markers: markers closer than [minDist] px join a cluster
/// (drawn as one marker "3-5" at the centre). Greedy in the given order, so stop 1 stays first.
class MarkerClusters {
  MarkerClusters._();

  static List<({List<int> members, double x, double y})> of(List<(double, double)> pts, double minDist) {
    final out = <({List<int> members, double x, double y})>[];
    for (var i = 0; i < pts.length; i++) {
      final (x, y) = pts[i];
      var joined = false;
      for (var c = 0; c < out.length; c++) {
        final cl = out[c];
        final dx = cl.x - x, dy = cl.y - y;
        if (dx * dx + dy * dy < minDist * minDist) {
          final m = [...cl.members, i];
          final n = m.length;
          out[c] = (members: m, x: (cl.x * (n - 1) + x) / n, y: (cl.y * (n - 1) + y) / n);
          joined = true;
          break;
        }
      }
      if (!joined) out.add((members: [i], x: x, y: y));
    }
    return out;
  }

  /// "3" for one stop, "3-5" for consecutive numbers, "2, 6" otherwise.
  static String label(List<int> numbers) {
    final n = List<int>.of(numbers)..sort();
    if (n.length == 1) return '${n.first}';
    var consecutive = true;
    for (var i = 1; i < n.length; i++) {
      if (n[i] != n[i - 1] + 1) consecutive = false;
    }
    return consecutive ? '${n.first}-${n.last}' : n.join(', ');
  }
}
