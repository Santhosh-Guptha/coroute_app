import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/social/person_ref.dart';

// v3.64 profiles everywhere: the person card, initials, picture rules and how a profile is opened.
void main() {
  test('from a gateway card: username, first name, own-gateway pictures only', () {
    final p = PersonRef.fromJson({'userId': 'usr_asha', 'username': 'SwiftFalcon_12', 'displayName': 'Asha', 'avatarUrl': '/api/avatars/av_x'});
    expect(p.label, 'SwiftFalcon_12');
    expect(p.initials, 'A');
    expect(p.picture, '/api/avatars/av_x');
    final t = PersonRef.fromJson({'username': 'Rider1', 'firstName': 'Ravi', 'avatarUrl': 'https://evil.example/x.png'});
    expect(t.picture, isNull, reason: 'never a third-party image');
    expect(t.displayName, 'Ravi');
    expect(PersonRef.fromJson({'username': 'bad name!', 'displayName': 'Kiran'}).label, 'Kiran');
    expect(PersonRef.fromJson({}).label, 'Rider');
  });

  test('unavailable riders: no picture, no profile, "Rider"', () {
    final p = PersonRef.fromJson({'userId': 'usr_x', 'username': '', 'displayName': 'Rider', 'avatarUrl': '/api/avatars/av_y', 'unavailable': true});
    expect(p.picture, isNull);
    expect(p.label, 'Rider');
    expect(p.canOpen(groupId: 'G1'), isFalse);
    expect(p.profilePath(groupId: 'G1'), isNull);
  });

  test('profile path: by username, else by id only with one shared context', () {
    expect(const PersonRef(username: 'Swift_1').profilePath(), '/users/Swift_1/profile');
    const byId = PersonRef(userId: 'usr_kiran_das');
    expect(byId.profilePath(), isNull, reason: 'an id alone never opens a profile');
    expect(byId.profilePath(groupId: 'GRP 1'), '/users/id/usr_kiran_das/profile?group=GRP+1');
    expect(byId.profilePath(tripId: 'TRP-ABCD1234'), '/users/id/usr_kiran_das/profile?trip=TRP-ABCD1234');
    expect(byId.profilePath(crewId: 'crw_1'), '/users/id/usr_kiran_das/profile?crew=crw_1');
    expect(const PersonRef(userId: '../admin').profilePath(groupId: 'G'), isNull);
    expect(byId.semantics, "Open Rider's profile");
  });

  test('open mode: a sheet over the live ride, a screen elsewhere', () {
    expect(profileOpenModeFor(overLiveRide: true), ProfileOpenMode.sheet);
    expect(profileOpenModeFor(overLiveRide: false), ProfileOpenMode.screen);
  });

  test('actions keep screen order and drop unknown ones; report reasons; cover paths', () {
    expect(profileActionsOf(['report', 'block', 'future_thing', 'add_friend', 'invite_to_trip']), ['add_friend', 'invite_to_trip', 'block', 'report']);
    expect(profileActionsOf(null), isEmpty);
    expect(kReportReasons.map((r) => r.$1), containsAll(['abuse', 'fake_profile', 'unsafe_riding', 'spam', 'inappropriate_photo', 'other']));
    expect(coverImageOf('/api/covers/cv_1'), '/api/covers/cv_1');
    expect(coverImageOf('/api/avatars/av_1'), isNull);
  });
}
