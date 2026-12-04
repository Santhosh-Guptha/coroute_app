import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/notify/notification_categories.dart';
import 'package:coroute_app/domain/notify/push_routing.dart';

/// v3.64 push notifications for everything: categories, quiet hours, preferences, channels and routing.
void main() {
  test('categories mirror the gateway; safety is the only locked one', () {
    expect(NotificationCategories.all.map((c) => c.id).toList(),
        ['safety', 'rides', 'messages', 'social', 'community', 'reviews', 'account', 'plan', 'updates']);
    expect(NotificationCategories.all.where((c) => c.locked).map((c) => c.id).toList(), ['safety']);
    expect(NotificationCategories.categoryOf('GROUP_SOS'), 'safety');
    expect(NotificationCategories.categoryOf('RIDE_REGROUP'), 'rides');
    expect(NotificationCategories.categoryOf('TRIP_STARTED'), 'rides');
    expect(NotificationCategories.categoryOf('CHAT_MESSAGE'), 'messages');
    expect(NotificationCategories.categoryOf('CREW_ROLE_CHANGED'), 'social');
    expect(NotificationCategories.categoryOf('CREW_RIDE_ANSWER'), 'community');
    expect(NotificationCategories.categoryOf('SECURITY_NEW_DEVICE'), 'account');
    expect(NotificationCategories.categoryOf('SUBSCRIPTION_EXPIRING'), 'plan');
    expect(NotificationCategories.categoryOf('APP_UPDATE'), 'updates');
    expect(NotificationCategories.categoryOf('WHATEVER', cat: 'reviews'), 'reviews', reason: 'the push `cat` wins');
    expect(NotificationCategories.categoryOf('WHATEVER', cat: 'nope'), 'updates');
  });

  test('channels: SOS keeps its alarm channel, quiet pushes go to the quiet channel', () {
    expect(NotificationCategories.channelFor('GROUP_SOS', silent: true), 'coroute_sos_v2');
    expect(NotificationCategories.channelFor('GROUP_SOS_RESOLVED'), 'coroute_alerts');
    expect(NotificationCategories.channelFor('FRIEND_ACCEPTED', silent: true), 'coroute_quiet');
    expect(NotificationCategories.channelFor('RIDE_INVITE'), 'coroute_ride_invites');
    expect(NotificationCategories.channelFor('TRIP_READY'), 'trip_plans');
    expect(NotificationCategories.channelFor('RIDE_WEATHER', cat: 'rides'), 'coroute_ride_updates');
    expect(NotificationCategories.channelFor('SECURITY_NEW_DEVICE'), 'coroute_account');
    expect(NotificationCategories.channelFor('CHAT_MESSAGE'), 'coroute_messages');
  });

  test('quiet hours: over midnight, daytime, off, equal start and end', () {
    const q = QuietHours();
    expect(q.covers(QuietHours.minutesOf('23:30')), isTrue);
    expect(q.covers(QuietHours.minutesOf('04:59')), isTrue);
    expect(q.covers(QuietHours.minutesOf('05:00')), isFalse);
    expect(q.covers(QuietHours.minutesOf('12:00')), isFalse);
    const day = QuietHours(start: '13:00', end: '15:00');
    expect(day.covers(14 * 60), isTrue);
    expect(day.covers(16 * 60), isFalse);
    expect(const QuietHours(on: false).covers(23 * 60), isFalse);
    expect(const QuietHours(start: '10:00', end: '10:00').covers(10 * 60), isFalse);
    expect(QuietHours.format(-30), '23:30');
    expect(q.copyWith(start: '25:00').start, '22:00', reason: 'bad time ignored');
    expect(QuietHours.fromJson({'on': false, 'start': 'x', 'end': '06:15'}).end, '06:15');
  });

  test('preferences: safety always on, unknown ids ignored, summary and wire form', () {
    final p = NotificationPrefsModel.fromJson({
      'categories': {'safety': false, 'community': false, 'nope': false, 'rides': 'x'},
      'quiet': {'on': true, 'start': '23:00', 'end': '06:00'},
      'tz': 'Asia/Dubai',
    });
    expect(p.isOn('safety'), isTrue);
    expect(p.isOn('community'), isFalse);
    expect(p.isOn('rides'), isTrue);
    expect(p.tz, 'Asia/Dubai');
    expect(p.offCount, 1);
    expect(p.summary, 'Safety alerts always on · 1 off · quiet 23:00-06:00');
    final off = p.withCategory('safety', false).withCategory('messages', false);
    expect(off.isOn('safety'), isTrue);
    expect(off.isOn('messages'), isFalse);
    final wire = off.toJson();
    expect((wire['categories'] as Map).containsKey('safety'), isFalse, reason: 'never sent');
    expect((wire['categories'] as Map)['messages'], isFalse);
    expect(NotificationPrefsModel.fromJson({'tz': '../etc'}).tz, 'Asia/Kolkata');
  });

  test('routing: every new push type opens a screen; buttons only where allowed', () {
    for (final t in PushRouting.moreTypes) {
      final r = PushRouting.routeFor(t, {'groupId': 'g_1', 'crewId': 'c_1', 'rideId': 'cr_1', 'reviewId': 'pr_1'});
      expect(r.destination == PushDestination.none, isFalse, reason: t);
      expect(PushRouting.knownTypes.contains(t), isTrue, reason: t);
    }
    expect(PushRouting.routeFor('RIDE_REGROUP', {'groupId': 'g_1'}).destination, PushDestination.liveRide);
    expect(PushRouting.routeFor('RIDE_ENDED', const {}).destination, PushDestination.rideHistory);
    expect(PushRouting.routeFor('CREW_RIDE_ANSWER', {'crewId': 'c_1'}).destination, PushDestination.crewPoll);
    expect(PushRouting.routeFor('CREW_DELETED', {'crewId': 'c_1'}).destination, PushDestination.crewInvites);
    expect(PushRouting.routeFor('SECURITY_NEW_DEVICE', const {}).destination, PushDestination.security);
    // v3.62 QA: My reviews (the host falls back to my profile while reviewsV2 is off).
    expect(PushRouting.routeFor('REVIEW_MODERATED', const {}).destination, PushDestination.myReviews);
    expect(PushRouting.routeFor('APP_UPDATE', const {}).destination, PushDestination.appUpdate);
    final fr = PushRouting.routeFor('FRIEND_REQUEST', {'requestId': 'fr_1', 'action': 'accept'});
    expect(fr.action, 'accept');
    expect(PushRouting.routeFor('FRIEND_REQUEST', {'requestId': 'fr_1', 'action': 'start'}).action, isNull, reason: 'not a friend button');
    expect(PushRouting.routeFor('CREW_INVITE', {'inviteId': 'ci_1', 'action': 'decline'}).action, 'decline');
    expect(PushRouting.routeFor('FRIEND_ACCEPTED', {'action': 'accept'}).action, isNull);
  });
}
