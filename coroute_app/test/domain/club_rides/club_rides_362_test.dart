// v3.62 club-hosted rides: the pure rules (budget words, condition matcher, state machine, host-text guard, host
// steps), the parsers of the gateway's answers (gateway/src/club_ride_routes.js), the Home story rings and the push
// routing of CLUB_RIDE_*.
import 'package:coroute_app/domain/club_rides/club_ride_models.dart';
import 'package:coroute_app/domain/club_rides/club_ride_rules.dart';
import 'package:coroute_app/domain/club_rides/club_ride_words.dart';
import 'package:coroute_app/domain/home/home_v3_stories.dart' show StoryKind;
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = 'crd_0123456789abcdef';

void main() {
  group('budget', () {
    test('plain numbers, never a currency sign; the footnote says nothing is collected', () {
      final lines = [const BudgetLine(BudgetKind.fuel, 1300), const BudgetLine(BudgetKind.stay, 1200), const BudgetLine(BudgetKind.food, 350), const BudgetLine(BudgetKind.other, -5)];
      expect(ClubRideBudget.total(lines), 2850);
      expect(ClubRideBudget.perRider(2850), 'About 2,850 per rider');
      expect(ClubRideBudget.cardLine(2850), 'About 2,850 per rider (estimate)');
      expect(ClubRideBudget.perRider(0), '');
      expect(ClubRideBudget.amount(120000), '1,20,000');
      expect(ClubRideBudget.footnote, contains('Nothing is collected in CoRoute'));
      for (final s in [ClubRideBudget.perRider(2850), ClubRideBudget.footnote]) {
        expect(RegExp(r'₹|\bINR\b|\bRs\b').hasMatch(s), isFalse);
      }
    });

    test('parse what the host typed', () {
      expect(ClubRideBudget.parse('1,300'), 1300);
      expect(ClubRideBudget.parse(''), 0);
      expect(ClubRideBudget.parse('12.5'), isNull);
      expect(ClubRideBudget.parse('300000'), isNull);
    });
  });

  group('conditions', () {
    const c = ClubRideConditions(minLevel: 2, minKm: 1000, minRides: 5, bikeTypes: ['adventure'], minCc: 200, gearTick: true, papersTick: true);

    test('verified rows from CoRoute data, ticks only say "You confirm"', () {
      const f = RiderFacts(level: 2, km: 640, rides: 7, bikeType: 'adventure', bikeCc: 411);
      final check = ConditionCheck.of(c, f, gear: true);
      expect(check.verifiedOk, isFalse);
      expect(check.ticksOk, isFalse, reason: 'papers not ticked');
      expect(check.missing.map((r) => r.key), ['minKm']);
      final km = check.rows.firstWhere((r) => r.key == 'minKm');
      expect(km.title, '1,000 verified km');
      expect(km.verdict, 'Needs: you have 640 km');
      expect(check.rows.firstWhere((r) => r.key == 'gearTick').verdict, 'You confirm');
      expect(check.howFar(), startsWith('You have 640 km, about'));
      final all = ConditionCheck.of(c, const RiderFacts(level: 3, km: 1200, rides: 9, bikeType: 'adventure', bikeCc: 411), gear: true, papers: true);
      expect(all.met, isTrue);
    });

    test('unknown facts never pass a verified row; no bike says add it in Garage', () {
      final check = ConditionCheck.of(c, null, gear: true, papers: true);
      expect(check.verifiedOk, isFalse);
      final cc = ConditionCheck.of(const ClubRideConditions(minCc: 200), const RiderFacts()).rows.single;
      expect(cc.verdict, 'Needs: add your bike in Garage');
    });

    test('summary and JSON round trip; only Garage bike types survive', () {
      expect(const ClubRideConditions().summary(), 'Open to every rider');
      expect(c.summary(), contains('1,000 km'));
      final back = ClubRideConditions.fromJson({...c.toJson(), 'bikeTypes': ['adventure', 'speedy']});
      expect(back.bikeTypes, ['adventure']);
      expect(back.minCc, 200);
      expect(back.allowAskAnyway, isTrue);
      expect(ClubRideConditions.fromJson({'minLevel': 99}).minLevel, 6);
    });
  });

  group('state machine', () {
    final ok = ConditionCheck.of(const ClubRideConditions(minKm: 100), const RiderFacts(km: 500));
    final short = ConditionCheck.of(const ClubRideConditions(minKm: 1000), const RiderFacts(km: 500));

    test('ask outcome matches the gateway', () {
      String o(ConditionCheck c, {bool auto = false, bool anyway = false, bool allow = true, bool wl = true, int seats = 10, int taken = 0}) =>
          ClubRideStateMachine.askOutcome(check: c, autoApproval: auto, allowAskAnyway: allow, waitlistOn: wl, seats: seats, taken: taken, askAnyway: anyway);
      expect(o(ok), 'ASKED');
      expect(o(ok, auto: true), 'IN');
      expect(o(short), 'CONDITIONS_NOT_MET');
      expect(o(short, anyway: true), 'ASKED');
      expect(o(short, anyway: true, auto: true), 'ASKED', reason: 'ask anyway always waits for the host');
      expect(o(short, anyway: true, allow: false), 'CONDITIONS_NOT_MET');
      expect(o(ok, taken: 10), 'WAITLIST');
      expect(o(ok, taken: 10, wl: false), 'RIDE_FULL');
      final ticks = ConditionCheck.of(const ClubRideConditions(gearTick: true), const RiderFacts());
      expect(o(ticks), 'TICKS_NEEDED');
    });

    test('headlines, actions with stable keys, seat words', () {
      expect(ClubRideStateMachine.headline(ClubRideState.waitlist, waitPos: 2), 'You are 2nd on the waitlist');
      expect(ClubRideStateMachine.headline(ClubRideState.waitlist, waitPos: 11), 'You are 11th on the waitlist');
      expect(ClubRideStateMachine.actions(ClubRideState.open, auto: true).single.label, 'Join this ride');
      expect(ClubRideStateMachine.actions(ClubRideState.hold).map((a) => a.key), ['cr_take', 'cr_leave']);
      expect(ClubRideStateMachine.actions(ClubRideState.joined).first.key, 'cr_chat');
      expect(ClubRideStateMachine.actions(ClubRideState.notMet, askAnyway: false), isEmpty);
      expect(ClubRideStateMachine.actions(ClubRideState.full, waitlistOn: false), isEmpty);
      expect(ClubRideStateMachine.actions(ClubRideState.host).map((a) => a.key), ['cr_manage', 'cr_edit']);
      expect(ClubRideStateMachine.seatsLabel(seats: 20, taken: 14, asking: 3), '6 of 20 spots left. 3 riders asking');
      expect(ClubRideStateMachine.seatsLabel(seats: 20, taken: 20, waiting: 1), 'Full, 1 rider waiting');
      expect(ClubRideState.parse('in'), ClubRideState.joined);
      expect(ClubRideState.parse('nonsense'), ClubRideState.open);
    });
  });

  group('host text guard', () {
    test('links, money asks, phone numbers and handles are refused; plain amounts and times pass', () {
      expect(ClubRideText.problem('Join our group at www.example.com'), contains('links'));
      expect(ClubRideText.problem('Send advance to rider@okaxis'), contains('money'));
      expect(ClubRideText.problem('Pay 500 before the ride'), contains('money'));
      expect(ClubRideText.problem('Transfer the amount to me'), contains('money'));
      expect(ClubRideText.problem('Call 98765 43210'), 'No phone numbers.');
      expect(ClubRideText.problem('DM @deccanriders'), 'No contact handles.');
      expect(ClubRideText.problem('Meet at 5:30 near the fuel station, about 1,20,000 metres of ghat'), '');
      expect(ClubRideText.problem('Breakfast at the dhaba after 120 km'), '');
      expect(ClubRideText.shown('Pay at the gate'), '');
      expect(ClubRideText.shown('  Sunrise ride  '), 'Sunrise ride');
      expect(ClubRideText.reasonText('MONEY'), contains('Nothing is collected in CoRoute'));
    });
  });

  group('host steps', () {
    final now = DateTime(2026, 12, 5, 10);

    test('each step says what is missing; review checks them all', () {
      final d = ClubRideDraft();
      expect(d.problemOf(HostStep.basics, now: now), 'Give the ride a name.');
      d.title = 'Sunrise to Srisailam';
      expect(d.problemOf(HostStep.basics, now: now), '');
      expect(d.problemOf(HostStep.where, now: now), 'Pick the day and meet time.');
      d.startAt = now.add(const Duration(days: 200));
      expect(d.problemOf(HostStep.where, now: now), 'Pick a start within 6 months.');
      d.startAt = now.add(const Duration(days: 9));
      expect(d.problemOf(HostStep.where, now: now), 'Add the meet area everyone sees.');
      d.meetArea = 'Gachibowli area';
      expect(d.problemOf(HostStep.where, now: now), '');
      d.kind = ClubRideKind.meetup;
      expect(d.problemOf(HostStep.where, now: now), 'A meet-up needs the exact meet point.');
      d.kind = ClubRideKind.together;
      d.about = 'Bring cash for the advance';
      expect(d.problemOf(HostStep.review, now: now), startsWith('Description: No asking for money'));
      d.about = 'Easy ride, many stops.';
      expect(d.problemOf(HostStep.review, now: now), '');
      expect(HostStep.budget.progressLabel, 'Step 4 of 8, Budget (estimate)');
    });

    test('create body: destination rides send no meet point or stops; empty budget lines are dropped', () {
      final d = ClubRideDraft()
        ..title = 'Meet at the dam'
        ..kind = ClubRideKind.destination
        ..destName = 'Srisailam dam'
        ..meetLat = 17.4
        ..meetLng = 78.3
        ..stops = [const RegroupPoint('Fuel', 40)]
        ..startAt = DateTime(2026, 12, 20, 6)
        ..budget = [const BudgetLine(BudgetKind.fuel, 0), const BudgetLine(BudgetKind.food, 300)];
      final j = d.toJson();
      expect(j['meetName'], 'Srisailam dam');
      expect(j.containsKey('meetPoint'), isFalse);
      expect(j['stops'], isEmpty);
      expect(j['budget'], [
        {'kind': 'food', 'amount': 300},
      ]);
      expect(j['approval'], 'ask');
    });
  });

  group('gateway answers', () {
    test('a club list keeps only v3.62 club rides with good ids; host text that breaks the rules is dropped', () {
      final res = {
        'rides': [
          {'rideId': _id, 'clubRide': true, 'title': 'Sunrise run', 'startAt': DateTime(2026, 12, 14, 5, 30).millisecondsSinceEpoch, 'seats': 20, 'taken': 14, 'budgetTotal': 2850, 'meetArea': 'Gachibowli area', 'destName': 'Call 9876543210', 'audience': 'members_friends', 'goingCount': 14, 'goingNames': ['Meena']},
          {'rideId': 'crd_bad', 'clubRide': true, 'startAt': 1},
          {'rideId': 'crd_0123456789abcdee', 'title': 'Old style ride', 'startAt': 5},
        ],
      };
      final list = ClubRideCardData.listOf(res, crewId: 'cr_1', clubName: 'Deccan Riders');
      expect(list, hasLength(1));
      final r = list.single;
      expect(r.crewId, 'cr_1');
      expect(r.destName, '', reason: 'a phone number in host text is never shown');
      expect(r.route, 'Gachibowli area');
      expect(r.spotsLine, '6 of 20 spots left');
      expect(r.goingLine, 'Meena and 13 more going');
      expect(r.audience, ClubRideAudience.membersFriends);
      expect(r.semantics(date: 'Sun 14 Dec'), contains('About 2,850 per rider, host estimate'));
    });

    test('the ride page: exact point only when sent, short names, trip id format checked', () {
      final page = ClubRidePageData.fromJson({
        'ride': {
          'rideId': _id,
          'title': 'Sunrise run',
          'startAt': DateTime(2026, 12, 14, 5, 30).millisecondsSinceEpoch,
          'seats': 20,
          'taken': 20,
          'club': {'name': 'Deccan Riders'},
          'host': {'name': 'Kiran'},
          'me': {'state': 'waitlist', 'status': 'WAITLIST', 'waitPos': 3, 'tripId': 'TRP-bad'},
          'going': {'count': 20, 'names': [{'name': 'Meena'}, {'name': ''}]},
          'meetPointHidden': true,
          'budget': [{'kind': 'fuel', 'amount': 1300}, {'kind': 'stay', 'amount': 1200, 'note': 'UPI to host'}],
          'check': {'rows': [{'key': 'minKm', 'kind': 'verified', 'ok': false, 'need': 1000, 'have': 640}]},
          'safety': {'lead': {'name': 'Kiran'}, 'regroups': [{'name': 'Toll plaza', 'km': 40}]},
        },
      })!;
      expect(page.state, ClubRideState.waitlist);
      expect(page.hasExactPoint, isFalse);
      expect(page.meetPointName, isNull);
      expect(page.tripId, isNull);
      expect(page.going.map((p) => p.name), ['Meena']);
      expect(page.budgetTotal, 2500);
      expect(page.budget[1].note, '', reason: 'money words in a budget note are dropped');
      expect(page.card.full, isTrue);
      expect(page.check.missing.single.verdict, 'Needs: you have 640 km');
      expect(page.lead!.name, 'Kiran');
      expect(page.regroups.single.km, 40);
    });

    test('host inbox: tags, decline lines, headline', () {
      final inbox = ClubRideInbox.fromJson({
        'seats': 20,
        'taken': 14,
        'asking': [
          {'userId': 'u1', 'name': 'Meena', 'status': 'ASKED', 'tag': {'kind': 'friend_of', 'name': 'Kiran'}, 'anyway': true, 'km': 640},
          {'userId': '', 'name': 'Nobody'},
        ],
        'roster': List.generate(14, (i) => {'userId': 'r$i', 'name': 'R$i', 'status': 'IN', 'tag': {'kind': 'member'}}),
        'declineLines': [{'id': 'full', 'text': 'Not this time, the ride is full.'}],
        'review': 'PENDING',
      });
      expect(inbox.asking.single.tag, 'Friend of Kiran');
      expect(inbox.roster.first.tag, 'Member');
      expect(inbox.declineLines['full'], startsWith('Not this time'));
      expect(inbox.headline, 'You are hosting · 14 in, 1 asking, 6 seats open');
      expect(inbox.review, 'PENDING');
    });
  });

  group('words and stories', () {
    final now = DateTime(2026, 12, 5, 9);
    ClubRideCardData ride(String id, int days, String? status, {bool cancelled = false}) => ClubRideCardData(
          rideId: id,
          crewId: 'cr_1',
          title: 'Ride $id',
          clubName: 'Deccan Riders',
          startAt: now.add(Duration(days: days)),
          myStatus: status,
          cancelled: cancelled,
          meetArea: 'Gachibowli area',
        );

    test('date words', () {
      final t = DateTime(2026, 12, 14, 5, 30);
      expect(ClubRideWords.when(t), 'Mon 14 Dec, 5:30 am');
      expect(ClubRideWords.when(t, end: DateTime(2026, 12, 16, 18)), 'Mon 14 Dec to Wed 16 Dec');
      expect(ClubRideWords.time(DateTime(2026, 1, 1, 12, 5)), '12:05 pm');
      expect(ClubRideWords.countdown(DateTime(2026, 12, 5, 18), now), 'Today');
      expect(ClubRideWords.countdown(DateTime(2026, 12, 6, 5), now), 'Tomorrow');
      expect(ClubRideWords.countdown(DateTime(2026, 12, 25), now), 'In 2 weeks');
      expect(ClubRideWords.countdown(DateTime(2026, 12, 1), now), '');
      expect(ClubRideWords.away(18), 'About 18 km away');
    });

    test('Home rings: mine in the next 14 days, soonest first, at most 3; the target opens the ride', () {
      final s = ClubRideWords.stories([
        ride('crd_000000000000000a', 10, 'IN'),
        ride('crd_000000000000000b', 2, 'HOLD'),
        ride('crd_000000000000000c', 3, null),
        ride('crd_000000000000000d', 4, 'IN', cancelled: true),
        ride('crd_000000000000000e', 30, 'IN'),
        ride('crd_000000000000000f', 5, 'WAITLIST'),
        ride('crd_0000000000000010', 6, 'ASKED'),
      ], now: now);
      expect(s.map((x) => x.id), ['clubride:crd_000000000000000b', 'clubride:crd_000000000000000f', 'clubride:crd_0000000000000010']);
      expect(s.first.kind, StoryKind.clubRide);
      expect(s.first.caption, 'seat held');
      expect(s.first.title, 'Deccan Riders');
      expect(ClubRideWords.target(s.first.targetId), ('cr_1', 'crd_000000000000000b'));
      expect(ClubRideWords.target('cr_1/../x'), isNull);
    });
  });

  test('push: every CLUB_RIDE_* type opens the club page with the ride and sits in Community', () {
    for (final t in PushRouting.clubRideTypes) {
      expect(PushRouting.knownTypes.contains(t), isTrue, reason: t);
      final r = PushRouting.routeFor(t, {'crewId': 'cr_1', 'rideId': _id});
      expect(r.destination, PushDestination.crewPoll, reason: t);
      expect(r.crewId, 'cr_1');
      expect(r.rideId, _id);
      expect(NotificationCategories.categoryOf(t), 'community', reason: t);
    }
    expect(PushRouting.routeFor('CLUB_RIDE_CHANGED', {'crewId': 'cr_1', 'rideId': '../x'}).rideId, isNull);
    expect(PushRouting.routeFor('CLUB_RIDE_CHANGED', const {}).destination, PushDestination.crewInvites);
  });
}
