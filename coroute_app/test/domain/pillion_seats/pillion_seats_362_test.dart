// v3.62 community-hosted rides and pillion seats (owner, 6 Dec 2026): the pure rules of lib/domain/pillion_seats, the
// new card / page fields of the club ride models and the push routing of the new push types.
import 'package:flutter_test/flutter_test.dart';

import 'package:coroute_app/domain/club_rides/club_ride_models.dart';
import 'package:coroute_app/domain/club_rides/club_ride_rules.dart';
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:coroute_app/domain/pillion_seats/pillion_seats.dart';

const _pair = 'pp_0123456789abcdef';
const _ride = 'crd_0123456789abcdef';

Map<String, Object?> _pairJson({String status = 'ASKED', String from = 'pillion_ask', Map<String, Object?>? point}) => {
      'pairId': _pair,
      'status': status,
      'from': from,
      'helmet': 'spare',
      'note': 'First time on a ghat road',
      'rider': {'userId': 'u_rider', 'name': 'Kiran'},
      'pillion': {'userId': 'u_pill', 'name': 'Divya'},
      'ticks': {'adult': true, 'medical': true, 'contact': false, 'gear': true},
      'pickupArea': 'Kondapur area',
      'pickupPoint': point,
      'pickupTime': status == 'YES' ? '5:00 am' : '',
    };

void main() {
  group('seat counts', () {
    test('ride page line: "6 riders · 2 pillion seats free" and the second line', () {
      final c = SeatCounts.fromJson({'on': true, 'riders': 6, 'seatsFree': 2, 'riding': 1, 'looking': 1, 'peopleMax': 16, 'people': 7, 'bikesMax': 12});
      expect(c.line, '6 riders · 2 pillion seats free');
      expect(c.subLine, '1 pillion riding along · 1 rider looking for a seat');
      expect(c.peopleFull, isFalse);
      expect(c.bikesFull, isFalse);
    });
    test('off: riders only, no second line; singular words', () {
      expect(SeatCounts.fromJson({'on': false, 'riders': 1}).line, '1 rider');
      expect(SeatCounts.fromJson({'on': false, 'riders': 1}).subLine, '');
      expect(SeatCounts.fromJson({'on': true, 'riders': 3, 'seatsFree': 1}).line, '3 riders · 1 pillion seat free');
    });
    test('host caps: people and bikes', () {
      expect(SeatCounts.fromJson({'on': true, 'peopleMax': 10, 'people': 10}).peopleFull, isTrue);
      expect(SeatCounts.fromJson({'on': true, 'riders': 13, 'bikesMax': 12}).bikesFull, isTrue);
    });
  });

  group('offer', () {
    test('texts are checked: links, phone numbers and money asks are refused', () {
      expect(const SeatOffer(pickupArea: 'Kondapur area').problem(), '');
      expect(const SeatOffer(note: 'call me on 9876543210').problem(), isNotEmpty);
      expect(const SeatOffer(pickupTime: '9876543210').problem(), isNotEmpty, reason: 'no phone number in the time field');
      expect(SeatOffer(pickupArea: 'x' * (PillionLimits.areaMax + 1)).problem(), contains('up to'));
    });
    test('toJson: exact spot only when given; who; gear ids', () {
      final j = const SeatOffer(spareHelmet: true, gear: [PillionGear.jacket, PillionGear.gloves], pickupArea: 'Kondapur area', who: SeatWho.riddenWith).toJson();
      expect(j['helmet'], 'spare');
      expect(j['gear'], ['jacket', 'gloves']);
      expect(j['who'], 'ridden_with');
      expect(j.containsKey('pickupPoint'), isFalse);
      expect(const SeatOffer(pickupSpot: 'Metro pillar 1102').toJson()['pickupPoint'], {'name': 'Metro pillar 1102'});
    });
    test('women-only is not offered yet', () {
      expect(SeatWho.values.map((w) => w.id), ['ride', 'friends_crews', 'ridden_with']);
    });
  });

  group('pairs and the seats view', () {
    test('a request: decider is the bike rider; badges from the ticks; no exact spot before a yes', () {
      final p = SeatPair.fromJson(_pairJson())!;
      expect(p.deciderId, 'u_rider');
      expect(p.tickBadges, ['18+', 'Medical ID', 'Gear ticked', 'Uses your spare helmet']);
      expect(p.pickupSpot, '');
      expect(p.open, isTrue);
    });
    test('an offer from the rider: the pillion decides', () {
      expect(SeatPair.fromJson(_pairJson(from: 'rider_offer'))!.deciderId, 'u_pill');
    });
    test('after a yes the exact spot and time show', () {
      final p = SeatPair.fromJson(_pairJson(status: 'YES', point: {'name': 'Kondapur metro'}))!;
      expect(p.yes, isTrue);
      expect(p.pickupSpot, 'Kondapur metro');
      expect(p.pickupTime, '5:00 am');
    });
    test('bad pair ids are dropped', () {
      expect(SeatPair.fromJson({..._pairJson(), 'pairId': 'x'}), isNull);
    });
    test('view: my id, waiting for me, my pillion pair, buddy asks', () {
      final v = SeatsView.fromJson({
        'pillionSeats': true,
        'counts': {'on': true, 'riders': 4, 'seatsFree': 1},
        'me': {
          'userId': 'u_rider',
          'mode': 'offer',
          'inRide': true,
          'adult': true,
          'offer': {'helmet': 'spare', 'gear': ['jacket'], 'pickupArea': 'Kondapur area', 'who': 'ride'},
          'pairs': [_pairJson()],
          'buddyAsks': [
            {'userId': 'u_new', 'name': 'Sai'}
          ],
        },
        'kudosTags': [
          {'id': 'steady', 'text': 'Steady rider'}
        ],
      });
      expect(v.meId, 'u_rider');
      expect(v.offersSeat, isTrue);
      expect(v.waitingForMe('u_rider').single.pairId, _pair);
      expect(v.myPillionPair('u_pill')?.pairId, _pair);
      expect(v.myBikePair('u_rider'), isNull);
      expect(v.buddyAsks.single.name, 'Sai');
      expect(v.kudosTags['steady'], 'Steady rider');
    });
    test('host view: a bike is here only when both ticked', () {
      final h = HostPillions.fromJson({
        'pairs': [_pairJson(status: 'YES')],
        'checkin': {
          'here': ['u_rider'],
          'people': 3
        },
      });
      expect(h.checkinLine, '1 of 3 people here');
      expect(h.pairHere(h.pairs.single), isFalse);
    });
  });

  group('rules', () {
    test('ask: only 18+ is required; reminders for Medical ID and emergency contact', () {
      expect(const PillionAskChecks().canSend, isFalse);
      const c = PillionAskChecks(adult: true);
      expect(c.canSend, isTrue);
      expect(c.reminders, hasLength(2));
      expect(const PillionAskChecks(adult: true, medical: true, contact: true).reminders, isEmpty);
    });
    test('kudos: max 3 a day', () {
      final now = DateTime(2026, 12, 21, 18);
      expect(PillionRules.kudosLeft([now.subtract(const Duration(hours: 1)), now.subtract(const Duration(hours: 30))], now: now), 2);
      expect(PillionRules.kudosLeft(List.filled(4, now), now: now), 0);
    });
    test('ride buddy: Road captain (4) and up who opted in; beginners are level 1-2', () {
      expect(PillionRules.canBeBuddy(4, true), isTrue);
      expect(PillionRules.canBeBuddy(3, true), isFalse);
      expect(PillionRules.canBeBuddy(5, false), isFalse);
      expect(PillionRules.isBeginner(2), isTrue);
      expect(PillionRules.isBeginner(3), isFalse);
    });
    test('free seats sorted: friends, then rides together, then mutual friends', () {
      const a = SeatPerson(userId: 'a', name: 'A', mutualFriends: 5);
      const b = SeatPerson(userId: 'b', name: 'B', ridesTogether: 2);
      const c = SeatPerson(userId: 'c', name: 'C', friend: true);
      expect(PillionRules.sorted([a, b, c]).map((p) => p.userId), ['c', 'b', 'a']);
    });
    test('fuel share: a suggestion in equal halves, never a bill', () {
      final f = FuelSplitSuggestion.equal(901);
      expect(f.riderShare + f.pillionShare, 901);
      expect(f.pillionShare, 450);
      expect(FuelSplitSuggestion.note.toLowerCase(), contains('suggestion'));
    });
    test('seat person lines and one TalkBack label', () {
      final p = SeatPerson.fromJson({'userId': 'u1', 'name': 'Kiran', 'levelName': 'Pack rider', 'bike': 'Himalayan 411', 'bikeType': 'adventure', 'km': 6313, 'ridesTogether': 4, 'mutualFriends': 2, 'pickupArea': 'Kondapur area', 'helmet': 'spare'})!;
      expect(p.bikeLine, 'Himalayan 411 · Adventure');
      expect(p.kmLine, '6,313 verified km');
      expect(p.knownLine, '4 rides together · 2 mutual friends');
      expect(p.semantics(), allOf(contains('Kiran'), contains('Pickup on the way: Kondapur area'), contains('Ask for this seat')));
    });
    test('error codes have plain words', () {
      for (final code in ['ADULT_NEEDED', 'SEAT_TAKEN', 'PEOPLE_FULL', 'PILLIONS_OFF', 'KUDOS_LIMIT', 'PUBLIC_ADMINS_ONLY']) {
        expect(PillionRules.errorText(code), isNot(PillionRules.errorText(null)));
      }
    });
  });

  group('community rides', () {
    test('crew words for the audience; club words unchanged', () {
      expect(CommunityKind.crew.audienceLabel(ClubRideAudience.members), 'Crew only');
      expect(CommunityKind.crew.audienceTag(ClubRideAudience.membersFriends), 'Crew + friends');
      expect(CommunityKind.club.audienceTag(ClubRideAudience.members), ClubRideAudience.members.tag);
    });
    test('settings: managers by default; who can host parses', () {
      final s = CommunityRideSettings.fromJson({'hostedBy': 'members_checked', 'pillionSeats': false, 'canHost': true, 'needsCheck': true, 'kind': 'crew'});
      expect(s.hostedBy, HostedBy.membersChecked);
      expect(s.pillionSeats, isFalse);
      expect(s.needsCheck, isTrue);
      expect(CommunityRideSettings.fromJson({}).hostedBy, HostedBy.managers);
      expect(CrewCheck.parse('CHANGES').waiting, isTrue);
      expect(CrewCheck.parse('OK').waiting, isFalse);
    });
    test('card: crew words, free pillion seats, crew check', () {
      final c = ClubRideCardData.fromJson({
        'rideId': _ride,
        'title': 'Ananthagiri sunrise loop',
        'startAt': DateTime(2026, 12, 21, 5).millisecondsSinceEpoch,
        'audience': 'members_friends',
        'communityKind': 'crew',
        'pillionSeats': true,
        'pillionSeatsFree': 2,
        'crewCheck': 'PENDING',
      })!;
      expect(c.isCrew, isTrue);
      expect(c.audienceTag, 'Crew + friends');
      expect(c.pillionLine, '2 pillion seats free');
      expect(c.crewCheck, 'PENDING');
      final club = ClubRideCardData.fromJson({'rideId': _ride, 'startAt': 1, 'audience': 'members'})!;
      expect(club.isCrew, isFalse);
      expect(club.pillionLine, '');
    });
    test('page: seats line, my seat and the crew check reach the page data', () {
      final d = ClubRidePageData.fromJson({
        'ride': {
          'rideId': _ride,
          'title': 'Ananthagiri sunrise loop',
          'startAt': DateTime(2026, 12, 21, 5).millisecondsSinceEpoch,
          'community': {'kind': 'crew', 'hostIsManager': false},
          'crewCheck': {'state': 'PENDING', 'note': ''},
          'pillionSeats': true,
          'peopleMax': 16,
          'pillionsIn': 1,
          'seatsLine': {'on': true, 'riders': 6, 'seatsFree': 2},
          'mySeat': {
            'mode': 'pillion',
            'looking': true,
            'pair': {'pairId': _pair, 'status': 'ASKED', 'withRider': true}
          },
        }
      })!;
      expect(d.card.isCrew, isTrue);
      expect(d.pillionSeats, isTrue);
      expect(d.peopleMax, 16);
      expect(SeatCounts.fromJson(d.seatsLine).line, '6 riders · 2 pillion seats free');
      expect(d.mySeatMode, 'pillion');
      expect(d.mySeatLooking, isTrue);
      expect(d.myPairStatus, 'ASKED');
      expect(d.myPairAsPillion, isTrue);
      expect(d.crewCheckState, 'PENDING');
      expect(d.hostIsManager, isFalse);
    });
  });

  test('push: the new types open the ride on the crew page (rideId kept, pickup never in the data)', () {
    for (final t in ['CREW_RIDE_TO_CHECK', 'PILLION_ASK', 'PILLION_ANSWER', 'PILLION_CANCELLED', 'PILLION_LOOKING', 'PILLION_REMINDER', 'RIDE_BUDDY']) {
      expect(PushRouting.knownTypes, contains(t));
      final r = PushRouting.routeFor(t, {'crewId': 'crew_abc123', 'rideId': _ride, 'pairId': _pair});
      expect(r.destination, PushDestination.crewPoll, reason: t);
      expect(r.rideId, _ride, reason: t);
      expect(NotificationCategories.categoryOf(t), 'community', reason: t);
    }
  });

  test('host draft: pillion seats per ride; the people cap stays between bikes and two per bike', () {
    final d = ClubRideDraft()..seats = 10;
    expect(d.toJson().containsKey('pillionSeats'), isFalse, reason: 'the crew default until the host picks');
    d
      ..pillionSeats = true
      ..peopleMax = 40;
    expect(d.toJson()['peopleMax'], 20);
    d.pillionSeats = false;
    expect(d.toJson()['pillionSeats'], false);
    expect(d.toJson().containsKey('peopleMax'), isFalse);
  });

  test('no money words in the pillion texts', () {
    final words = RegExp(r'price|pricing|upgrade|purchase|\bbuy|checkout|coupon|discount|renew|payment|₹|\bINR\b', caseSensitive: false);
    final texts = [
      ...ComingMode.values.expand((m) => [m.label, m.hint]),
      ...SeatWho.values.expand((w) => [w.label, w.hint]),
      ...HostedBy.values.expand((h) => [h.label, h.hint]),
      FuelSplitSuggestion.note,
      FuelSplitSuggestion.footer,
    ];
    for (final t in texts) {
      expect(words.hasMatch(t), isFalse, reason: t);
    }
  });
}
