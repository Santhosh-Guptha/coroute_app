// v3.62 wave 4 Invites and Share cards, pure rules (design canvas "CoRoute v3.62 Redesign", boards Invite_* and Share_*):
//  * 6-character join codes without 0, O, 1, I or L;
//  * the invite and share privacy texts are word for word;
//  * templates lock only with `roadCred` on, by the rider's real level and points;
//  * no stat, sticker or idea mentions speed; at most 4 stats; phone numbers never reach a card;
//  * a saved style holds no photo and no words, and "Hide exact start location" stays on;
//  * who-is-riding groups and row options follow what the gateway supports.
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/domain/invites/invites_v362.dart';
import 'package:coroute_app/domain/share/share_v362.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';

const _facts = StudioFacts(
  title: 'Sunday chai run',
  from: 'Gachibowli',
  to: 'Ananthagiri Hills',
  distanceKm: 182,
  rideMinutes: 320,
  stops: 3,
  riders: 6,
  places: 2,
  clubName: 'Deccan Riders Club',
  code: 'KMR7QX',
  link: 'https://coroute.app/j/KMR7QX',
  meetAt: 'Toll plaza',
  going: 5,
  riderLimit: 10,
  city: 'Hyderabad',
  members: 24,
  rules: ['Helmets on'],
  newMembers: ['Priya'],
);

Map<String, Object?> _trip({String myRole = 'host'}) => {
      'tripId': 'TRP-ABCD2345',
      'name': 'Sunday chai run',
      'status': 'PLANNED',
      'myRole': myRole,
      'counts': {'going': 2, 'maybe': 1, 'invited': 1, 'declined': 2},
      'chatId': 'tc_ab12cd34',
      'chatCanSend': true,
      'riders': [
        {'userId': 'u2', 'firstName': 'Meera', 'username': 'meera.rides', 'rsvp': 'going', 'role': 'rider', 'ready': {'done': 2, 'total': 5}},
        {'userId': 'u1', 'firstName': 'Ravi', 'rsvp': 'going', 'role': 'host'},
        {'userId': 'u3', 'firstName': 'Arjun', 'rsvp': 'maybe', 'role': 'cohost', 'ready': {'done': 5, 'total': 5}},
        {'userId': 'u4', 'firstName': 'Sai', 'rsvp': 'invited', 'role': 'rider'},
      ],
    };

void main() {
  group('join codes', () {
    test('6 characters from the gateway alphabet, no 0, O, 1, I or L', () {
      expect(JoinCode.length, 6);
      for (final c in ['0', 'O', '1', 'I', 'L']) {
        expect(JoinCode.alphabet.contains(c), isFalse, reason: c);
      }
      expect(JoinCode.clean('kmr-7qx'), 'KMR7QX');
      expect(JoinCode.clean('Join with code KMR7QX2 please').length, lessThanOrEqualTo(6));
      expect(JoinCode.complete('KMR7QX'), isTrue);
      expect(JoinCode.complete('KMR7'), isFalse);
      expect(JoinCode.boxes('KM'), hasLength(6));
    });

    test('join errors map to the gateway codes', () {
      expect(JoinOutcomes.of('RIDE_ENDED', 'x'), JoinOutcome.ended);
      expect(JoinOutcomes.of('CONVOY_FULL', 'x'), JoinOutcome.full);
      expect(JoinOutcomes.of('JOIN_DECLINED', 'x'), JoinOutcome.declined);
      expect(JoinOutcomes.of('TRIP_PLANNED', 'x'), JoinOutcome.plannedTrip);
      expect(JoinOutcomes.of(null, 'No active convoy found for that code.'), JoinOutcome.wrongCode);
    });
  });

  group('privacy texts are word for word', () {
    test('invites', () {
      expect(InviteTexts.invitedNotice, 'Invited riders get a notification. Nobody shares location until the ride starts.');
      expect(InviteTexts.yesNoLocation, 'Saying yes does not share your location. Sharing starts only when the ride starts and you tap Join ride.');
      expect(InviteTexts.joinShares,
          'New riders may wait a moment while the host lets them in. Joining shares your live location with this group while you ride, like any group ride.');
      expect(InviteTexts.clubSees,
          'Clubs see your username and first name, and your live position only during their rides. Your phone, e-mail and Medical ID stay private.');
      expect(InviteTexts.privateCrew, 'Private crew: riders with the code ask to join and you approve.');
      expect(InviteTexts.codeAlphabet, '6 letters and numbers. No 0, O, 1, I or L, so nobody mixes them up.');
      expect(InviteTexts.declineAgain('Meera'), 'If you decline, Meera can ask again in a few minutes.');
    });
  });

  group('template locks', () {
    const pack = StudioStanding(levelN: 3, points: 2140);
    const fresh = StudioStanding(levelN: 1, points: 100);

    test('with roadCred off every template is open', () {
      for (final t in StudioTemplate.values) {
        expect(StudioLocks.lockLine(t, credOn: false, standing: null), isNull, reason: t.name);
        expect(StudioLocks.lockLine(t, credOn: false, standing: fresh), isNull, reason: t.name);
      }
    });

    test('with roadCred on, locks follow the real level and points', () {
      expect(StudioLocks.lockLine(StudioTemplate.routePoster, credOn: true, standing: pack), 'Unlock at Road captain');
      expect(StudioLocks.lockLine(StudioTemplate.stickerBomb, credOn: true, standing: pack), 'Unlock at Road captain');
      expect(StudioLocks.lockLine(StudioTemplate.nightRide, credOn: true, standing: pack), isNull);
      expect(StudioLocks.lockLine(StudioTemplate.nightRide, credOn: true, standing: fresh), 'Unlocks at 500 RP');
      expect(StudioLocks.lockLine(StudioTemplate.routePoster, credOn: true, standing: const StudioStanding(levelN: 4, points: 0)), isNull);
      // Not loaded yet: locked ones stay locked.
      expect(StudioLocks.locked(StudioTemplate.routePoster, credOn: true), isTrue);
      final open = [for (final t in StudioTemplate.values) if (!StudioLocks.locked(t, credOn: true, standing: fresh)) t];
      expect(open.length, StudioTemplate.values.length - 3);
    });
  });

  group('no speed and no phone numbers', () {
    test('no stat, sticker, size or idea mentions speed', () {
      for (final s in StudioStat.values) {
        expect(StudioText.mentionsSpeed(s.label), isFalse, reason: s.name);
        expect(StudioText.mentionsSpeed(s.riderWord), isFalse, reason: s.name);
        expect(StudioText.mentionsSpeed(_facts.statValue(s)), isFalse, reason: s.name);
      }
      for (final s in StudioSticker.values) {
        expect(StudioText.mentionsSpeed(s.textFor(_facts) ?? ''), isFalse, reason: s.name);
      }
      for (final t in StudioTemplate.values) {
        expect(StudioText.mentionsSpeed('${t.label} ${t.sub}'), isFalse, reason: t.name);
      }
      for (final i in [...StudioText.titleIdeas(_facts), ...StudioText.captionIdeas(_facts), ...StudioText.captionIdeas(_facts, clockTime: true)]) {
        expect(StudioText.mentionsSpeed(i), isFalse, reason: i);
      }
      for (final src in StudioSource.values) {
        expect(StudioText.mentionsSpeed(StudioMessage.of(src, _facts, link: _facts.link)), isFalse, reason: src.name);
      }
    });

    test('at most 4 stats and never none', () {
      var c = StudioConfig.startFor(StudioSource.rideRecap, _facts);
      for (final s in StudioStat.values) {
        if (!c.stats.contains(s)) c = c.toggleStat(s);
      }
      expect(c.stats.length, lessThanOrEqualTo(StudioStat.max));
      for (final s in List.of(c.stats)) {
        c = c.toggleStat(s);
      }
      expect(c.stats, isNotEmpty);
    });

    test('phone numbers, links and handles are refused; clean() drops phone numbers', () {
      expect(StudioText.problem('Call me 98480 22338'), isNotNull);
      expect(StudioText.problem('+91 98480-22338'), isNotNull);
      expect(StudioText.problem('see www.example.com'), isNotNull);
      expect(StudioText.problem('ping @ravi_k'), isNotNull);
      expect(StudioText.problem('Chai at 6, 182 km of ghats'), isNull);
      expect(StudioText.clean('Ride 9848022338 now', 40).contains('9848022338'), isFalse);
      expect(StudioText.clean('x' * 90, StudioText.titleMax).length, lessThanOrEqualTo(StudioText.titleMax));
    });
  });

  group('styles and the start', () {
    test('a saved style holds no photo, no words and no hide-start switch', () {
      final c = StudioConfig.startFor(StudioSource.rideRecap, _facts).copyWith(title: 'My words', caption: 'More words', photoPath: '/tmp/me.jpg', template: StudioTemplate.polaroid, colour: CardColour.amber);
      final s = StudioStyle.from('Weekend', c);
      final j = s.toJson();
      final flat = j.toString();
      expect(flat.contains('My words'), isFalse);
      expect(flat.contains('More words'), isFalse);
      expect(flat.contains('/tmp/me.jpg'), isFalse);
      expect(j.keys.any((k) => k.toLowerCase().contains('photo') || k.toLowerCase().contains('hide')), isFalse);
      final back = StudioStyle.fromJson(j);
      expect(back?.template, StudioTemplate.polaroid);
      expect(back?.colour, CardColour.amber);
      // Applying a style keeps my photo and words.
      final other = StudioConfig.startFor(StudioSource.rideRecap, _facts).copyWith(title: 'Mine', photoPath: '/p.jpg').withStyle(back!);
      expect(other.title, 'Mine');
      expect(other.photoPath, '/p.jpg');
      expect(other.hideStart, isTrue);
      // Broken input is ignored.
      expect(StudioStyle.fromJson('nope'), isNull);
    });

    test('hide exact start location is always on, for every source', () {
      for (final src in StudioSource.values) {
        expect(StudioConfig.startFor(src, _facts).hideStart, isTrue);
      }
    });

    test('templates that need data say so; club month totals come later', () {
      expect(StudioAvailability.missing(StudioTemplate.monthlyRecap, _facts), 'Club month totals come later');
      expect(StudioAvailability.missing(StudioTemplate.joinWithCode, const StudioFacts(title: 'x')), 'Needs a join code');
      expect(StudioAvailability.missing(StudioTemplate.joinWithCode, _facts), isNull);
    });
  });

  group('who is riding', () {
    test('groups by answer, host first; declined riders only as a count', () {
      final d = TripDetail.fromJson(_trip());
      final g = InviteStatusGroups.of(d);
      expect(g.going.map((r) => r.firstName), ['Ravi', 'Meera']);
      expect(g.maybe.map((r) => r.firstName), ['Arjun']);
      expect(g.noAnswer.map((r) => r.firstName), ['Sai']);
      expect(g.cantGo, 2);
      expect(InviteStatusGroups.line(g.going[1]), 'Going · checklist 2 of 5');
    });

    test('row options: co-host for the host only, nudge only for open checklists', () {
      final d = TripDetail.fromJson(_trip());
      final meera = d.riders.firstWhere((r) => r.userId == 'u2');
      final arjun = d.riders.firstWhere((r) => r.userId == 'u3');
      final sai = d.riders.firstWhere((r) => r.userId == 'u4');
      expect(RowOptions.of(d.summary, meera, myUserId: 'u1'), containsAll([RowOption.cohost, RowOption.nudge, RowOption.message, RowOption.profile]));
      expect(RowOptions.of(d.summary, arjun, myUserId: 'u1'), isNot(contains(RowOption.cohost)));
      expect(RowOptions.of(d.summary, arjun, myUserId: 'u1'), isNot(contains(RowOption.nudge)));
      expect(RowOptions.of(d.summary, sai, myUserId: 'u1'), isNot(contains(RowOption.nudge)));
      expect(RowOptions.of(d.summary, meera, myUserId: 'u2'), isEmpty);
      final asRider = TripDetail.fromJson(_trip(myRole: 'rider'));
      expect(RowOptions.of(asRider.summary, meera, myUserId: 'u9'), isNot(contains(RowOption.cohost)));
    });
  });
}
