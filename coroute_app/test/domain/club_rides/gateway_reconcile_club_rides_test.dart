// v3.62 club-hosted rides: the app's parsers read the gateway's answers as built. The JSON below was produced by
// gateway/src/club_ride_routes.js on the in-memory test database (fake riders, trimmed), the same way
// test/domain/road_cred/gateway_reconcile_test.dart checks Road cred. Regenerate it when the gateway shapes change.
import 'dart:convert';

import 'package:coroute_app/domain/club_rides/club_ride_models.dart';
import 'package:coroute_app/domain/club_rides/club_ride_rules.dart';
import 'package:flutter_test/flutter_test.dart';

final Map<String, dynamic> _g = jsonDecode(r'''{"create":{"ok":true,"ride":{"rideId":"crd_a3b1c46520c341a6","review":"NONE"}},"list":{"rides":[{"rideId":"crd_a3b1c46520c341a6","title":"Srisailam weekend","meetName":"Gachibowli area","destName":"Srisailam","notes":"","startAt":1796463467047,"when":"Sat, 5 Dec, 3:07 pm","status":"PLANNED","past":false,"interestedCount":1,"notInterestedCount":0,"interested":[{"username":"ZestyAtlas698","displayName":"Kiran","avatarUrl":null}],"myAnswer":null,"canEdit":false,"clubRide":true,"kind":"together","coverArt":"club","audience":"members","seats":1,"taken":1,"waitlist":true,"budgetTotal":2400,"minLevel":1,"endAt":0,"goingCount":1,"goingNames":["Meena"],"myStatus":"IN"},{"rideId":"crd_0000000000000001","title":"v3.60 ride","startAt":1796463467047}]},"pageIn":{"ok":true,"ride":{"rideId":"crd_a3b1c46520c341a6","crewId":"cr_b03fc3d3c7fb3f20","title":"Srisailam weekend","status":"PLANNED","startAt":1796463467047,"when":"Sat, 5 Dec, 3:07 pm","endAt":0,"cancel":null,"club":{"name":"Deccan Riders","photoUrl":null,"coverUrl":null,"city":null,"look":{"stampInk":null,"ringText":null,"accent":null}},"host":{"name":"Kiran","avatarUrl":null},"kind":"together","coverArt":"club","audience":"members","pace":"steady","meetArea":"Gachibowli area","meetPoint":{"lat":17.44,"lng":78.35,"name":"DLF gate 2 parking"},"meetPointHidden":false,"destName":"Srisailam","destPoint":null,"stops":[],"roundTrip":false,"notes":"","seats":1,"taken":1,"left":0,"asking":0,"waiting":1,"approval":"ask","waitlist":true,"budget":[{"kind":"fuel","amount":1300,"note":""},{"kind":"stay","amount":1100,"note":""}],"budgetTotal":2400,"conditions":{"minKm":1000,"gearTick":true,"allowAskAnyway":true},"check":{"rows":[{"key":"minKm","kind":"verified","ok":true,"need":1000,"have":1500},{"key":"gearTick","kind":"tick","ok":true,"need":true,"have":true}],"verifiedOk":true,"known":true},"about":"Two days on the ghats.","included":[],"notIncluded":[],"dayPlan":[],"faq":[],"weatherNote":"Decide by Friday.","safety":{"lead":{"name":"Kiran","avatarUrl":null},"sweeper":null,"middles":[],"regroups":[{"name":"Mannanur checkpost","km":140}]},"going":{"count":1,"names":[{"name":"Meena","avatarUrl":null,"friend":false}]},"me":{"state":"in","isHost":false,"canManage":false,"status":"IN","askedAt":1796427467145,"line":null,"waitPos":null,"holdUntil":null,"canAsk":false,"canAskAnyway":false,"rideDay":true,"tripId":"TRP-2DZ3SEDW"}}},"pageWait":{"ok":true,"ride":{"rideId":"crd_a3b1c46520c341a6","crewId":"cr_b03fc3d3c7fb3f20","title":"Srisailam weekend","status":"PLANNED","startAt":1796463467047,"when":"Sat, 5 Dec, 3:07 pm","endAt":0,"cancel":null,"club":{"name":"Deccan Riders","photoUrl":null,"coverUrl":null,"city":null,"look":{"stampInk":null,"ringText":null,"accent":null}},"host":{"name":"Kiran","avatarUrl":null},"kind":"together","coverArt":"club","audience":"members","pace":"steady","meetArea":"Gachibowli area","meetPoint":null,"meetPointHidden":true,"destName":"Srisailam","destPoint":null,"stops":[],"roundTrip":false,"notes":"","seats":1,"taken":1,"left":0,"asking":0,"waiting":1,"approval":"ask","waitlist":true,"budget":[{"kind":"fuel","amount":1300,"note":""},{"kind":"stay","amount":1100,"note":""}],"budgetTotal":2400,"conditions":{"minKm":1000,"gearTick":true,"allowAskAnyway":true},"check":{"rows":[{"key":"minKm","kind":"verified","ok":true,"need":1000,"have":1500},{"key":"gearTick","kind":"tick","ok":true,"need":true,"have":true}],"verifiedOk":true,"known":true},"about":"Two days on the ghats.","included":[],"notIncluded":[],"dayPlan":[],"faq":[],"weatherNote":"Decide by Friday.","safety":{"lead":{"name":"Kiran","avatarUrl":null},"sweeper":null,"middles":[],"regroups":[{"name":"Mannanur checkpost","km":140}]},"going":{"count":1,"names":[{"name":"Meena","avatarUrl":null,"friend":false}]},"me":{"state":"waitlist","isHost":false,"canManage":false,"status":"WAITLIST","askedAt":1796427467156,"line":null,"waitPos":1,"holdUntil":null,"canAsk":false,"canAskAnyway":false,"rideDay":false,"tripId":null}}},"pageNotMet":{"ok":true,"ride":{"rideId":"crd_a3b1c46520c341a6","crewId":"cr_b03fc3d3c7fb3f20","title":"Srisailam weekend","status":"PLANNED","startAt":1796463467047,"when":"Sat, 5 Dec, 3:07 pm","endAt":0,"cancel":null,"club":{"name":"Deccan Riders","photoUrl":null,"coverUrl":null,"city":null,"look":{"stampInk":null,"ringText":null,"accent":null}},"host":{"name":"Kiran","avatarUrl":null},"kind":"together","coverArt":"club","audience":"members","pace":"steady","meetArea":"Gachibowli area","meetPoint":null,"meetPointHidden":true,"destName":"Srisailam","destPoint":null,"stops":[],"roundTrip":false,"notes":"","seats":1,"taken":1,"left":0,"asking":0,"waiting":1,"approval":"ask","waitlist":true,"budget":[{"kind":"fuel","amount":1300,"note":""},{"kind":"stay","amount":1100,"note":""}],"budgetTotal":2400,"conditions":{"minKm":1000,"gearTick":true,"allowAskAnyway":true},"check":{"rows":[{"key":"minKm","kind":"verified","ok":false,"need":1000,"have":0},{"key":"gearTick","kind":"tick","ok":false,"need":true,"have":false}],"verifiedOk":false,"known":true},"about":"Two days on the ghats.","included":[],"notIncluded":[],"dayPlan":[],"faq":[],"weatherNote":"Decide by Friday.","safety":{"lead":{"name":"Kiran","avatarUrl":null},"sweeper":null,"middles":[],"regroups":[{"name":"Mannanur checkpost","km":140}]},"going":{"count":1,"names":[{"name":"Meena","avatarUrl":null,"friend":false}]},"me":{"state":"not_met","isHost":false,"canManage":false,"status":null,"askedAt":null,"line":null,"waitPos":null,"holdUntil":null,"canAsk":true,"canAskAnyway":true,"rideDay":null,"tripId":null}}},"pageHost":{"ok":true,"ride":{"rideId":"crd_a3b1c46520c341a6","crewId":"cr_b03fc3d3c7fb3f20","title":"Srisailam weekend","status":"PLANNED","startAt":1796463467047,"when":"Sat, 5 Dec, 3:07 pm","endAt":0,"cancel":null,"club":{"name":"Deccan Riders","photoUrl":null,"coverUrl":null,"city":null,"look":{"stampInk":null,"ringText":null,"accent":null}},"host":{"name":"Kiran","avatarUrl":null},"kind":"together","coverArt":"club","audience":"members","pace":"steady","meetArea":"Gachibowli area","meetPoint":{"lat":17.44,"lng":78.35,"name":"DLF gate 2 parking"},"meetPointHidden":false,"destName":"Srisailam","destPoint":null,"stops":[],"roundTrip":false,"notes":"","seats":1,"taken":1,"left":0,"asking":0,"waiting":1,"approval":"ask","waitlist":true,"budget":[{"kind":"fuel","amount":1300,"note":""},{"kind":"stay","amount":1100,"note":""}],"budgetTotal":2400,"conditions":{"minKm":1000,"gearTick":true,"allowAskAnyway":true},"check":null,"about":"Two days on the ghats.","included":[],"notIncluded":[],"dayPlan":[],"faq":[],"weatherNote":"Decide by Friday.","safety":{"lead":{"name":"Kiran","avatarUrl":null},"sweeper":null,"middles":[],"regroups":[{"name":"Mannanur checkpost","km":140}]},"going":{"count":1,"names":[{"name":"Meena","avatarUrl":null,"friend":false}]},"me":{"state":"host","isHost":true,"canManage":true,"status":null,"askedAt":null,"line":null,"waitPos":null,"holdUntil":null,"canAsk":false,"canAskAnyway":true,"rideDay":true,"tripId":"TRP-2DZ3SEDW"},"review":"NONE"}},"requests":{"ok":true,"seats":1,"taken":1,"asking":[],"waitlist":[{"userId":"usr_ravi_rider","name":"Ravi","avatarUrl":null,"status":"WAITLIST","note":"","at":1796427467156,"anyway":false,"level":1,"levelName":"Rookie","km":1500,"rides":0,"tag":{"kind":"member"},"check":[{"key":"minKm","kind":"verified","ok":true,"need":1000,"have":1500},{"key":"gearTick","kind":"tick","ok":true,"need":true,"have":true}],"holdUntil":null,"role":null,"ready":null}],"roster":[{"userId":"usr_meena_rider","name":"Meena","avatarUrl":null,"status":"IN","note":"First long ride","at":1796427467145,"anyway":false,"level":2,"levelName":"Road rider","km":1500,"rides":0,"tag":{"kind":"member"},"check":[{"key":"minKm","kind":"verified","ok":true,"need":1000,"have":1500},{"key":"gearTick","kind":"tick","ok":true,"need":true,"have":true}],"holdUntil":null,"role":null,"ready":{"done":0,"total":3,"requiredOpen":["Emergency contact checked","Full riding gear"]}}],"declineLines":[{"id":"full","text":"Not this time, the ride is full."},{"id":"first_timers","text":"Not this time, the ride is full of first-timers."},{"id":"conditions","text":"Not this time, the ride needs a bit more riding first."},{"id":"next_time","text":"Not this time. Hope to see you on the next one."}],"tripId":"TRP-2DZ3SEDW","review":"NONE"}}''') as Map<String, dynamic>;

void main() {
  test('club list: only the club ride, with my status and seats', () {
    final list = ClubRideCardData.listOf(_g['list'], crewId: 'cr_x', clubName: 'Deccan Riders');
    expect(list, hasLength(1));
    expect(list.single.myStatus, 'IN');
    expect(list.single.seats, 1);
    expect(list.single.full, isTrue);
    expect(list.single.meetArea, 'Gachibowli area');
    expect(list.single.goingNames, ['Meena']);
  });

  test('create answer: ride id and review state', () {
    final ride = (_g['create'] as Map)['ride'] as Map;
    expect(RegExp(r'^crd_[a-f0-9]{16}$').hasMatch('${ride['rideId']}'), isTrue);
    expect(ride['review'], 'NONE');
  });

  test('ride page, rider who is in on ride day: exact point, trip plan, Emergency flag', () {
    final p = ClubRidePageData.fromJson(_g['pageIn'])!;
    expect(p.state, ClubRideState.joined);
    expect(p.hasExactPoint, isTrue);
    expect(p.meetPointName, 'DLF gate 2 parking');
    expect(p.rideDay, isTrue);
    expect(p.tripId, isNotNull);
    expect(p.check.met, isTrue);
    expect(p.budgetTotal, 2400);
    expect(p.going.single.name, 'Meena');
    expect(p.lead!.name, 'Kiran');
    expect(p.regroups.single.name, 'Mannanur checkpost');
    expect(p.card.clubName, 'Deccan Riders');
  });

  test('ride page, host: host state, manage, Emergency flag; waitlist and not-met riders get no point', () {
    final h = ClubRidePageData.fromJson(_g['pageHost'])!;
    expect(h.state, ClubRideState.host);
    expect(h.isHost && h.canManage && h.rideDay, isTrue);
    final w = ClubRidePageData.fromJson(_g['pageWait'])!;
    expect(w.state, ClubRideState.waitlist);
    expect(w.waitPos, 1);
    expect(w.hasExactPoint, isFalse);
    expect(w.rideDay, isFalse);
    expect(w.tripId, isNull);
    final n = ClubRidePageData.fromJson(_g['pageNotMet'])!;
    expect(n.state, ClubRideState.notMet);
    expect(n.canAskAnyway, isTrue);
    expect(n.hasExactPoint, isFalse);
    expect(n.check.missing.single.verdict, 'Needs: you have 0 km');
  });

  test('host inbox: waitlist, roster with checklist, the four decline lines', () {
    final i = ClubRideInbox.fromJson(_g['requests']);
    expect(i.waitlist.single.name, 'Ravi');
    expect(i.waitlist.single.tag, 'Member');
    expect(i.roster.single.readyTotal, 3);
    expect(i.roster.single.levelName, 'Road rider');
    expect(i.declineLines.keys, ['full', 'first_timers', 'conditions', 'next_time']);
    expect(i.headline, 'You are hosting · 1 in, 0 asking, 0 seats open');
  });
}
