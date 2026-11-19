import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/notify/foreground_notice.dart';

void main() {
  test('trip invite in front: banner with the notification buttons', () {
    final d = ForegroundNotice.decide(type: 'TRIP_INVITE', actionsCsv: 'going,declined');
    expect(d.show, ForegroundShow.banner);
    expect(d.buttons.map((b) => b.id), ['going', 'declined']);
    expect(d.buttons.first.label, "I'm going");
    expect(d.vibrate, isTrue);
  });

  test('friend request and community invite: Accept / Not now; unknown actions are ignored', () {
    final f = ForegroundNotice.decide(type: 'FRIEND_REQUEST');
    expect(f.buttons.map((b) => b.label), ['Accept', 'Not now']);
    final c = ForegroundNotice.decide(type: 'CREW_INVITE', actionsCsv: 'accept,hack');
    expect(c.buttons.map((b) => b.id), ['accept']);
    final t = ForegroundNotice.decide(type: 'TRIP_READY', actionsCsv: 'start,delete_everything');
    expect(t.buttons.map((b) => b.id), ['start']);
  });

  test('never while an SOS is open, never for the group SOS push itself', () {
    expect(ForegroundNotice.decide(type: 'TRIP_INVITE', sosOpen: true).show, ForegroundShow.none);
    expect(ForegroundNotice.decide(type: 'TRIP_STARTED', sosOpen: true).show, ForegroundShow.none);
    expect(ForegroundNotice.decide(type: 'GROUP_SOS').show, ForegroundShow.none);
  });

  test('live ride: only ride items, and no Join ride (it would start a second ride)', () {
    expect(ForegroundNotice.decide(type: 'FRIEND_REQUEST', inLiveRide: true).show, ForegroundShow.none);
    expect(ForegroundNotice.decide(type: 'NEWS', inLiveRide: true).show, ForegroundShow.none);
    expect(ForegroundNotice.decide(type: 'RIDE_REGROUP', inLiveRide: true).show, ForegroundShow.snack);
    final s = ForegroundNotice.decide(type: 'TRIP_STARTED', actionsCsv: 'join,late', inLiveRide: true);
    expect(s.buttons.map((b) => b.id), ['late']);
  });

  test('at most two buttons, quiet hours do not vibrate, plain pushes are a snack', () {
    final r = ForegroundNotice.decide(type: 'TRIP_REMINDER_HOUR', actionsCsv: 'heading,cant_come,message');
    expect(r.buttons.length, 2);
    expect(ForegroundNotice.decide(type: 'TRIP_INVITE', quiet: true).vibrate, isFalse);
    expect(ForegroundNotice.decide(type: 'TRIP_CHANGED').show, ForegroundShow.snack);
    expect(ForegroundNotice.keepInShade, containsAll(['TRIP_INVITE', 'FRIEND_REQUEST', 'CREW_INVITE', 'TRIP_MAYBE_NUDGE']));
  });
}
