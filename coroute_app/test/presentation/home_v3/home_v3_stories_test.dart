// v3.62 Home v3 (owner, 5 Dec 2026, "B2 · Bold hero"): the pure rules of the stories row, the friends feed parser,
// the level dial, the layout choice and the per-rider stores (seen state, Bold / Calm).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:coroute_app/data/services/home_v3_prefs.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart';
import 'package:coroute_app/domain/road_cred/road_cred_levels.dart';

const int _now = 1764900000000;
const int _h = 3600000;

void main() {
  group('HomeStories.build', () {
    // v3.62 club-hosted rides: their rings (ClubRideWords.stories) sort in by time with the club rings and polls;
    // past ones, duplicates and anything that is not a club ride ring are dropped.
    test('club-hosted ride rings sort in by time with club rides and polls', () {
      HomeStory ride(String id, int at) => HomeStory(id: 'clubride:$id', kind: StoryKind.clubRide, title: 'Deccan Riders', caption: 'in 2 days', targetId: 'cr_1/$id', atMs: at);
      final s = HomeStories.build(
        nowMs: _now,
        polls: const [StoryPoll(crewId: 'c1', crewName: 'Ghat Gang', closesAt: _now + 5 * _h)],
        clubRides: const [StoryClubRide(operatorId: 'op1', clubName: 'Op Club', title: 'Sunday run', startsAt: _now + 2 * _h)],
        clubRideStories: [
          ride('crd_0000000000000001', _now + 3 * _h),
          ride('crd_0000000000000001', _now + 3 * _h),
          ride('crd_0000000000000002', _now - 7 * _h),
          const HomeStory(id: 'award:x', kind: StoryKind.award, title: 'x', caption: 'x'),
        ],
      );
      expect(s.map((x) => x.id).toList(), ['club:op1:${_now + 2 * _h}', 'clubride:crd_0000000000000001', 'poll:c1:${_now + 5 * _h}']);
    });

    test('order: live-to-join and trip invites first, then invites, club rides and polls by time, award, friends, patch', () {
      final s = HomeStories.build(
        nowMs: _now,
        patch: const StoryPatch(badgeId: 'b1', title: 'Next patch: Sweeper · Rare', progress: '0 of 1'),
        friends: const [
          FriendRide(friendId: 'usr_ravi', displayName: 'Ravi', town: 'Srisailam', endedAt: _now - 2 * _h, km: 212),
          FriendRide(friendId: 'usr_anu', displayName: 'Anu', town: 'Mysuru', endedAt: _now - _h),
        ],
        award: const StoryAward(id: 'a1', title: 'Sweeper award', crewName: 'Deccan Riders', at: _now - _h),
        polls: const [StoryPoll(crewId: 'c1', crewName: 'Ghat Gang', closesAt: _now + 5 * _h)],
        clubRides: const [StoryClubRide(operatorId: 'op1', clubName: 'Deccan Riders', title: 'Sunday run', startsAt: _now + 2 * _h)],
        rideInvites: const [StoryRideInvite(inviteId: 'i1', hostName: 'Meena', expiresAt: _now + 9 * _h)],
        tripInvites: const [StoryTrip(tripId: 'TRP-AAAA1111', name: 'Chai run', hostFirstName: 'Arjun')],
        liveToJoin: const [StoryTrip(tripId: 'TRP-BBBB2222', name: 'Night ride', hostFirstName: 'Kiran')],
      );
      expect(s.map((x) => x.kind).toList(), [
        StoryKind.liveRide,
        StoryKind.tripInvite,
        StoryKind.rideInvite,
        StoryKind.clubRide,
        StoryKind.crewPoll,
        StoryKind.award,
        StoryKind.friendRide,
        StoryKind.friendRide,
        StoryKind.patch,
      ]);
      expect(s[0].urgent && s[1].urgent, isTrue);
      expect(s[6].title, 'Anu', reason: 'friends newest first');
      expect(s[7].caption, 'near Srisailam');
    });

    test('past items (more than 6 h ago) and old awards are dropped; ids are unique; at most 12', () {
      final s = HomeStories.build(
        nowMs: _now,
        clubRides: [
          const StoryClubRide(operatorId: 'op1', clubName: 'Old', title: 'x', startsAt: _now - 7 * _h),
          for (var i = 0; i < 20; i++) StoryClubRide(operatorId: 'op$i', clubName: 'C$i', title: 'r', startsAt: _now + (i + 1) * _h),
          const StoryClubRide(operatorId: 'op1', clubName: 'C1', title: 'r', startsAt: _now + 2 * _h),
        ],
        award: const StoryAward(id: 'old', title: 'Old award', at: _now - 40 * 24 * _h),
      );
      expect(s.length, HomeStories.max);
      expect(s.any((x) => x.title == 'Old'), isFalse);
      expect(s.any((x) => x.kind == StoryKind.award), isFalse);
      expect(s.map((x) => x.id).toSet().length, s.length);
    });

    test('TalkBack line, seen state, "new" tag on an unseen friend ride, prune and first unseen', () {
      final s = HomeStories.build(nowMs: _now, rideInvites: const [StoryRideInvite(inviteId: 'i1', hostName: 'Meena')], friends: const [
        FriendRide(friendId: 'usr_ravi', displayName: 'Ravi', town: 'Srisailam', endedAt: _now - _h),
      ]);
      expect(HomeStories.semanticsOf(s[0], seen: false), 'Meena: invited you, not opened yet');
      expect(HomeStories.semanticsOf(s[0], seen: true), 'Meena: invited you');
      expect(s[1].isNew, isTrue);
      final seen = {s[1].id};
      final again = HomeStories.build(nowMs: _now, friends: const [FriendRide(friendId: 'usr_ravi', displayName: 'Ravi', town: 'Srisailam', endedAt: _now - _h)], seen: seen);
      expect(again.single.isNew, isFalse);
      expect(HomeStories.prune({'gone', s[0].id}, s), {s[0].id});
      expect(HomeStories.firstUnseen(s, {s[0].id}), 1);
      expect(HomeStories.starters(patches: true).every((x) => !x.hasSeenState), isTrue);
    });

    test('no speed, racing or ranking words in any story text', () {
      final s = HomeStories.build(
        nowMs: _now,
        friends: const [FriendRide(friendId: 'usr_ravi', displayName: 'Ravi', town: 'Srisailam', endedAt: _now - _h, km: 300)],
        polls: const [StoryPoll(crewId: 'c1', crewName: 'Ghat Gang', pendingVotes: 1)],
        rideInvites: const [StoryRideInvite(inviteId: 'i1', hostName: 'Meena', rideName: 'Sunrise run')],
      );
      final all = [for (final x in s) '${x.title} ${x.caption} ${x.detail}'].join(' ').toLowerCase();
      for (final w in ['km/h', 'kmph', 'speed', 'fast', 'race', 'racing', 'rank', 'top speed']) {
        expect(all.contains(w), isFalse, reason: w);
      }
    });
  });

  group('FriendRide.parseFeed', () {
    test('reads town only; drops bad ids, empty towns, digits and third-party pictures', () {
      final items = FriendRide.parseFeed({
        'ok': true,
        'items': [
          {'friendId': 'usr_ravi', 'displayName': 'Ravi', 'avatarUrl': '/api/avatars/usr_ravi.jpg', 'town': 'Srisailam', 'endedAt': _now, 'km': 212.4, 'startName': 'Home', 'lat': 17.1, 'maxSpeed': 99},
          {'friendId': 'usr_x', 'displayName': 'X', 'avatarUrl': 'https://evil.example/a.png', 'town': 'Mysuru', 'endedAt': _now},
          {'friendId': 'bad id', 'displayName': 'Y', 'town': 'Ooty', 'endedAt': _now},
          {'friendId': 'usr_z', 'displayName': 'Z', 'town': '', 'endedAt': _now},
          {'friendId': 'usr_w', 'displayName': 'W', 'town': '12 Main', 'endedAt': _now},
          {'friendId': 'usr_v', 'displayName': 'V', 'town': 'Hampi'},
        ],
      });
      expect(items.map((f) => f.friendId), ['usr_ravi', 'usr_x']);
      expect(items[0].km, 212);
      expect(items[0].avatarUrl, '/api/avatars/usr_ravi.jpg');
      expect(items[1].avatarUrl, isNull);
    });

    test('anything but {ok: true, items: [...]} gives no items', () {
      for (final b in [null, 'x', {}, {'ok': false, 'items': []}, {'ok': true}, {'error': 'Not found', 'code': 'NOT_FOUND'}]) {
        expect(FriendRide.parseFeed(b), isEmpty, reason: '$b');
      }
    });
  });

  group('LevelDial', () {
    test('verified km on the outer ring, then the rules of the next level (Road captain to Tour master)', () {
      const s = LevelStatus(n: 4, name: 'Road captain', next: NextLevel(n: 5, name: 'Tour master', needs: [
        LevelNeed(key: 'multiDay', have: 1, need: 3),
        LevelNeed(key: 'km', have: 6313, need: 15000),
      ]));
      final d = LevelDial.from(s);
      expect(d.rings.map((r) => r.key), ['km', 'multiDay']);
      expect(d.rings.first.value, '6,313 of 15,000');
      expect(d.semantics, 'Level 4, Road captain. To reach Tour master: 6,313 of 15,000 verified km, 1 of 3 multi-day trips');
    });

    test('three rules at most, unmet first after km; the top level has no rings', () {
      final d = LevelDial.from(RoadLevels.riderStatus(const RiderCounters(km: 3000, rides: 60, groupRides: 30, ledOrSwept: 1)));
      expect(d.nextName, 'Road captain');
      expect(d.rings.first.key, 'km');
      expect(d.rings.length, lessThanOrEqualTo(LevelDial.maxRings));
      expect(d.rings[1].key, 'ledOrSwept', reason: 'unmet rule before the met ones');
      final top = LevelDial.from(const LevelStatus(n: 6, name: 'Legend'));
      expect(top.isTop, isTrue);
      expect(top.semantics, 'Level 6, Legend. The top level');
    });
  });

  group('AppLayout and the per-rider stores', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AppLayoutStore.shared.resetForTest();
      StoriesSeenStore.shared.resetForTest();
    });

    test('unknown or missing is Bold', () {
      expect(AppLayout.parse(null), AppLayout.bold);
      expect(AppLayout.parse('fancy'), AppLayout.bold);
      expect(AppLayout.parse('calm'), AppLayout.calm);
    });

    test('the layout is kept per rider', () async {
      final st = AppLayoutStore();
      await st.useRider('usr_a');
      await st.set(AppLayout.calm);
      await st.useRider('usr_b');
      expect(st.layout, AppLayout.bold);
      await st.useRider('usr_a');
      expect(st.layout, AppLayout.calm);
      await st.useRider(null);
      expect(st.layout, AppLayout.bold);      // Settings "Reset to defaults": back to Bold for this rider, saved.
      await st.useRider('usr_a');
      expect(st.layout, AppLayout.calm);
      await st.resetToDefault();
      final again = AppLayoutStore();
      await again.useRider('usr_a');
      expect(again.layout, AppLayout.bold);
    });

    test('seen stories are kept per rider', () async {
      final st = StoriesSeenStore();
      await st.useRider('usr_a');
      await st.markSeen('invite:i1');
      await st.useRider('usr_b');
      expect(st.isSeen('invite:i1'), isFalse);
      await st.useRider('usr_a');
      expect(st.isSeen('invite:i1'), isTrue);
      // Opening another story while the first is not in the row (a feed that failed) keeps the first one seen.
      await st.markSeen('poll:c1:0');
      expect(st.isSeen('invite:i1'), isTrue);
      final again = StoriesSeenStore();
      await again.useRider('usr_a');
      expect(again.seen, containsAll(['invite:i1', 'poll:c1:0']));
    });
  });
}
