// v3.62 club-hosted rides: date words for cards and pages, the Home story rings and the Explore strip filter.
// Pure Dart (no Flutter, no intl) so the words are unit tested. Riders stay short names; no positions.
import '../home/home_v3_stories.dart' show HomeStory, StoryKind;
import 'club_ride_models.dart';

class ClubRideWords {
  ClubRideWords._();

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "5:30 am" / "12:05 pm".
  static String time(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';
  }

  /// "Sat 14 Dec".
  static String day(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';

  /// The card date: "Sat 14 Dec, 5:30 am" or, for a ride of more days, "Sat 14 Dec to Mon 16 Dec".
  static String when(DateTime start, {DateTime? end}) {
    if (end != null && (end.year != start.year || end.month != start.month || end.day != start.day) && end.isAfter(start)) {
      return '${day(start)} to ${day(end)}';
    }
    return '${day(start)}, ${time(start)}';
  }

  /// "Today" / "Tomorrow" / "In 5 days" / "In 3 weeks" (the small tag on a card), '' when past.
  static String countdown(DateTime start, DateTime now) {
    final a = DateTime(now.year, now.month, now.day);
    final b = DateTime(start.year, start.month, start.day);
    final d = b.difference(a).inHours ~/ 24;
    if (start.isBefore(now)) return '';
    if (d <= 0) return 'Today';
    if (d == 1) return 'Tomorrow';
    if (d < 14) return 'In $d days';
    if (d < 60) return 'In ${d ~/ 7} weeks';
    return 'In ${d ~/ 30} months';
  }

  /// "About 18 km away" for Explore (rounded by the gateway; never the exact point).
  static String away(int? km) => km == null ? '' : (km <= 1 ? 'Close to you' : 'About $km km away');

  /// Home "Pack stories" rings for my club rides (in, held seat, asked, waitlist), soonest first, at most [max].
  /// The id is stable per ride so the seen state works; [HomeStory.targetId] is "crewId/rideId" for the tap.
  static List<HomeStory> stories(List<ClubRideCardData> mine, {required DateTime now, int max = 3}) {
    final soon = now.add(const Duration(days: 14));
    final list = mine.where((r) => !r.cancelled && r.myStatus != null && r.startAt.isAfter(now) && r.startAt.isBefore(soon)).toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    return [
      for (final r in list.take(max))
        HomeStory(
          id: 'clubride:${r.rideId}',
          kind: StoryKind.clubRide,
          title: r.clubName.isEmpty ? 'Club ride' : r.clubName,
          caption: switch (r.myStatus) {
            'HOLD' => 'seat held',
            'ASKED' => 'asked',
            'WAITLIST' => 'waitlist',
            _ => countdown(r.startAt, now).toLowerCase(),
          },
          detail: '${r.title}. ${when(r.startAt, end: r.endAt)}${r.meetArea.isEmpty ? '' : '. ${r.meetArea}'}',
          targetId: '${r.crewId}/${r.rideId}',
          atMs: r.startAt.millisecondsSinceEpoch,
        ),
    ];
  }

  /// Splits a story target back into (crewId, rideId); null when it is not a club ride target.
  static (String, String)? target(String targetId) {
    final i = targetId.indexOf('/');
    if (i <= 0 || i == targetId.length - 1) return null;
    final ride = targetId.substring(i + 1);
    if (!RegExp(r'^crd_[a-f0-9]{16}$').hasMatch(ride)) return null;
    return (targetId.substring(0, i), ride);
  }
}
