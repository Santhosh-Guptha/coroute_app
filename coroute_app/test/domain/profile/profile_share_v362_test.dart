// v3.62 "Who sees what" (owner, 4 Dec 2026; gateway src/profile_share.js): the app side of the one profile privacy
// model, pure. Defaults on, the whole set travels, a stranger never sees a friends item, lock words.
import 'package:coroute_app/domain/road_cred/riding_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults: every friends item on, bio to everyone; unreadable values fall back to on', () {
    const s = ProfileShare.defaults;
    expect(FriendItem.values.every(s.on), isTrue);
    expect(s.bioPublic, isTrue);
    final parsed = ProfileShare.fromJson({'garage': false, 'rideStats': 'no', 'speed': false}, null);
    expect(parsed.on(FriendItem.garage), isFalse);
    expect(parsed.on(FriendItem.rideStats), isTrue);
    expect(parsed.bioPublic, isTrue);
    expect(ProfileShare.fromJson(null, false).bioPublic, isFalse);
  });

  test('the PATCH body carries every item (the offline queue merges shallowly)', () {
    final j = ProfileShare.defaults.withItem(FriendItem.patches, false).withBioPublic(false).toJson();
    final f = j['friendsSee']! as Map;
    expect(f.keys.toSet(), FriendItem.values.map((i) => i.wire).toSet());
    expect(f['patches'], isFalse);
    expect(j['bioPublic'], isFalse);
    expect(FriendItem.values.map((i) => i.wire), ['rideStats', 'rideList', 'garage', 'patches', 'clubs', 'riderScore', 'lastRide']);
  });

  test('viewer rule: self everything, friend the switches, stranger no friends item', () {
    final s = ProfileShare.defaults.withItem(FriendItem.garage, false).withBioPublic(false);
    for (final i in FriendItem.values) {
      expect(s.visibleTo(i, RidingViewer.self), isTrue);
      expect(s.visibleTo(i, RidingViewer.stranger), isFalse, reason: i.wire);
      expect(s.visibleTo(i, const RidingViewer(sharesClub: true)), isFalse, reason: 'a club mate is not a friend');
    }
    expect(s.visibleTo(FriendItem.garage, const RidingViewer(isFriend: true)), isFalse);
    expect(s.visibleTo(FriendItem.rideList, const RidingViewer(isFriend: true)), isTrue);
    expect(s.bioVisibleTo(RidingViewer.stranger), isFalse);
    expect(s.bioVisibleTo(const RidingViewer(isFriend: true)), isTrue);
    expect(ProfileShare.defaults.bioVisibleTo(RidingViewer.stranger), isTrue);
  });

  test('locks: "Friends only" for a stranger, "Hidden by rider" for a friend; an older gateway decides by the data', () {
    expect(ProfileShare.lockOf(FriendItem.garage, {'garage': false}, isFriend: false).label, 'Friends only');
    expect(ProfileShare.lockOf(FriendItem.garage, {'garage': false}, isFriend: true).label, hiddenByRider);
    expect(ProfileShare.lockOf(FriendItem.garage, {'garage': true}, isFriend: true), ProfileLock.none);
    expect(ProfileShare.lockOf(FriendItem.garage, null, isFriend: true, hasData: true), ProfileLock.none);
    expect(ProfileShare.lockOf(FriendItem.garage, {'garage': false}, isFriend: false, isSelf: true), ProfileLock.none);
  });

  test('the public list and the never-shown list', () {
    expect(EveryoneItem.values.map((i) => i.wire), ['totalKm', 'rides', 'level', 'patchCount', 'ridingSince', 'city']);
    expect(neverShownItems, containsAll(['Phone and e-mail', 'Medical ID', 'Speed rankings']));
  });
}
