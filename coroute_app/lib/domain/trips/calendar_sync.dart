import '../ride/ride_kind.dart';
import 'trip_plan.dart';

/// v3.57.7 trips in the phone calendar (approved: on by default, asked once). Pure Dart planner: from my trips and
/// the events CoRoute already wrote, which events to add, update or remove. The native side
/// (CalendarChannel.kt) writes only CoRoute's own events and never reads other events.
///
/// Rules:
///  * a trip I host or said I'm going to, planned with a date -> an event (added, or updated when the time, name or
///    place changed);
///  * cancelled, I left / can't go / only maybe or invited, the date was removed (draft) -> its event is removed;
///  * a trip that started or ended keeps its event (it happened); one missing from a complete list is removed only
///    while it is still in the future (left, or removed from the trip).
class CalendarEventSpec {
  final String tripId;
  final String title;
  final int startMs;
  final int endMs;
  final String location;
  final String description;
  const CalendarEventSpec({required this.tripId, required this.title, required this.startMs, required this.endMs, this.location = '', this.description = ''});

  /// Changes when anything the event shows changes (stored with the event id).
  String get signature => '$title|$startMs|$endMs|$location|$description';

  Map<String, Object?> toChannel({String? eventId}) => {
        'eventId': ?eventId,
        'title': title,
        'startMs': startMs,
        'endMs': endMs,
        'location': location,
        'description': description,
        'reminderMin': 60,
      };
}

class StoredCalendarEvent {
  final String eventId;
  final String signature;
  final int startMs;
  const StoredCalendarEvent({required this.eventId, required this.signature, this.startMs = 0});

  static StoredCalendarEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    if (!RegExp(r'^[0-9]{1,19}$').hasMatch(id)) return null;
    return StoredCalendarEvent(eventId: id, signature: '${raw['sig'] ?? ''}', startMs: raw['at'] is num ? (raw['at'] as num).toInt() : 0);
  }

  Map<String, Object?> toJson() => {'id': eventId, 'sig': signature, 'at': startMs};
}

enum CalendarOpKind { add, update, remove }

class CalendarOp {
  final CalendarOpKind kind;
  final String tripId;
  final CalendarEventSpec? spec;
  final String? eventId;
  const CalendarOp.add(this.tripId, CalendarEventSpec this.spec)
      : kind = CalendarOpKind.add,
        eventId = null;
  const CalendarOp.update(this.tripId, String this.eventId, CalendarEventSpec this.spec) : kind = CalendarOpKind.update;
  const CalendarOp.remove(this.tripId, String this.eventId)
      : kind = CalendarOpKind.remove,
        spec = null;

  @override
  String toString() => '${kind.name}($tripId${eventId == null ? '' : ', $eventId'})';
}

class CalendarSyncPlanner {
  CalendarSyncPlanner._();

  /// The event a trip should have, or null (not mine to keep, no date, cancelled).
  static CalendarEventSpec? specFor(TripSummary t) {
    final at = t.scheduledAt;
    if (at == null || at <= 0) return null;
    if (t.status == TripStatus.cancelled || t.status == TripStatus.notStarted) return null;
    final mine = t.isHostish || t.myRsvp == TripRsvp.going;
    if (!mine) return null;
    final kind = t.rideKind;
    final hours = t.distanceKm > 0 ? (t.distanceKm / 40).clamp(1, 14).ceil() : (kind == RideKind.destination || kind == RideKind.commute ? 3 : 4);
    final place = t.meetingPointName.isNotEmpty
        ? t.meetingPointName
        : (t.startName.isNotEmpty && kind.asksStart ? t.startName : t.destinationName);
    final route = [t.startName, t.destinationName].where((x) => x.isNotEmpty).join(' to ');
    return CalendarEventSpec(
      tripId: t.tripId,
      title: t.name,
      startMs: at,
      endMs: at + Duration(hours: hours).inMilliseconds,
      location: place,
      description: [
        'CoRoute ${kind.chip.toLowerCase()}',
        if (route.isNotEmpty && kind.asksStart) '$route${t.roundTrip ? ' and back' : ''}',
        if (!kind.asksStart && t.destinationName.isNotEmpty) 'Everyone rides from wherever they are to ${t.destinationName}',
      ].join('\n'),
    );
  }

  /// What to do. [complete] = [trips] is the full list from the gateway (a missing trip may then be removed).
  static List<CalendarOp> plan({
    required Iterable<TripSummary> trips,
    required Map<String, StoredCalendarEvent> stored,
    required bool enabled,
    required int nowMs,
    bool complete = true,
  }) {
    final out = <CalendarOp>[];
    final byId = {for (final t in trips) t.tripId: t};
    if (!enabled) return out; // turning the switch off keeps what is there (the rider may have edited it)
    for (final t in byId.values) {
      final spec = specFor(t);
      final have = stored[t.tripId];
      if (spec != null) {
        if (have == null) {
          if (spec.endMs > nowMs) out.add(CalendarOp.add(t.tripId, spec));
        } else if (have.signature != spec.signature) {
          out.add(CalendarOp.update(t.tripId, have.eventId, spec));
        }
      } else if (have != null) {
        final happened = t.status == TripStatus.live || t.status == TripStatus.ended;
        if (!happened) out.add(CalendarOp.remove(t.tripId, have.eventId));
      }
    }
    if (complete) {
      for (final e in stored.entries) {
        if (byId.containsKey(e.key)) continue;
        if (e.value.startMs > nowMs) out.add(CalendarOp.remove(e.key, e.value.eventId));
      }
    }
    return out;
  }
}
