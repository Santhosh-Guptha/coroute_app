/// v3.64 notification categories, quiet hours and the type -> category map. Pure Dart (unit-tested in
/// test/notification_categories_364_test.dart). Mirrors the gateway's src/push_catalogue.js (same ids) and
/// GET/PUT /api/me/notification-prefs (src/notification_prefs.js).
library;

class NotificationCategory {
  const NotificationCategory(this.id, this.title, this.subtitle, {this.locked = false});

  /// Wire id (gateway category).
  final String id;
  final String title;
  final String subtitle;

  /// Safety alerts can never be turned off.
  final bool locked;
}

class NotificationCategories {
  NotificationCategories._();

  static const NotificationCategory safety = NotificationCategory('safety', 'Safety alerts',
      'SOS, crash and rider-down alerts from your group. Always on, also in quiet hours.', locked: true);
  static const NotificationCategory rides = NotificationCategory('rides', 'Rides and trips',
      'Ride invites, join requests, regroup, route and weather changes, trip reminders and Ride started.');
  static const NotificationCategory messages = NotificationCategory('messages', 'Messages', 'Chats with friends and your communities.');
  static const NotificationCategory social = NotificationCategory('social', 'Friends and crews',
      'Friend requests, community invites, join requests and role changes.');
  static const NotificationCategory community = NotificationCategory('community', 'Community',
      'New community rides, polls and who is interested in your rides.');
  static const NotificationCategory reviews = NotificationCategory('reviews', 'Reviews and points', 'When a review of yours is hidden or shown again.');
  static const NotificationCategory account = NotificationCategory('account', 'Account and security',
      'New sign-ins, password and 2-step changes (always sent), e-mail confirmation reminders.');
  static const NotificationCategory plan = NotificationCategory('plan', 'Plan', 'When your CoRoute plan starts, is ending or has ended.');
  static const NotificationCategory updates = NotificationCategory('updates', 'Updates and news', 'App updates and news from CoRoute.');

  static const List<NotificationCategory> all = [safety, rides, messages, social, community, reviews, account, plan, updates];

  static NotificationCategory? byId(String? id) {
    for (final c in all) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// The category of a push type (the `cat` field of the push wins when present and known).
  static String categoryOf(String? type, {String? cat}) {
    if (cat != null && byId(cat) != null) return cat;
    final t = type ?? '';
    if (t == 'GROUP_SOS' || t == 'GROUP_SOS_RESOLVED' || t == 'SOS_CHECK_ASK' || t == 'SOS_CLEAR') return 'safety';
    if (t.startsWith('PILLION_') || t == 'RIDE_BUDDY') return 'community'; // v3.62 pillion seats (push_catalogue.js community)
    if (t.startsWith('RIDE_') || t.startsWith('TRIP_')) return 'rides';
    if (t == 'CHAT_MESSAGE') return 'messages';
    // v3.62 (gateway push_catalogue.js): Road cred pushes are "Reviews and points"; a club you now qualify for is social.
    if (t == 'PATCH_EARNED' || t == 'LEVEL_UP' || t == 'AWARD_WON') return 'reviews';
    if (t == 'CLUB_ELIGIBLE') return 'social';
    if (t.startsWith('FRIEND_') || t == 'CREW_INVITE' || t == 'CREW_JOIN_REQUEST' || t == 'CREW_JOIN_APPROVED' ||
        t == 'CREW_ROLE_CHANGED' || t == 'CREW_REMOVED' || t == 'CREW_DELETED') {
      return 'social';
    }
    if (t == 'POLL_CREATED' || t.startsWith('CREW_RIDE_') || t.startsWith('CLUB_RIDE_')) return 'community'; // v3.62 club-hosted rides
    if (t.startsWith('COMMUNITY_') || t == 'FEED_COMMENT') return 'community'; // v3.62 community feed and rider feed
    // v3.62 operator trips (push_catalogue.js): new trips, early join and seat requests are Community; the rest Rides.
    if (t == 'OPERATOR_NEW_TRIP' || t == 'OPERATOR_EARLY_JOIN' || t == 'OPERATOR_SEAT_REQUEST') return 'community';
    if (t.startsWith('OPERATOR_')) return 'rides';
    if (t.startsWith('REVIEW_')) return 'reviews';
    if (t.startsWith('SECURITY_') || t == 'EMAIL_CONFIRM_REMINDER' || t == 'DIAG_LOG_REQUEST') return 'account';
    if (t.startsWith('SUBSCRIPTION_')) return 'plan';
    return 'updates';
  }

  /// Android channel for a push: safety keeps its alarm channels (native side); a silent (quiet-hours) push goes
  /// to the quiet channel. Same ids as CoRouteMessagingService.kt.
  static String channelFor(String? type, {String? cat, bool silent = false}) {
    final c = categoryOf(type, cat: cat);
    if (c == 'safety') return type == 'GROUP_SOS' ? 'coroute_sos_v2' : 'coroute_alerts';
    if (silent) return 'coroute_quiet';
    if (type == 'RIDE_INVITE') return 'coroute_ride_invites';
    if ((type ?? '').startsWith('TRIP_')) return 'trip_plans';
    switch (c) {
      case 'rides':
        return 'coroute_ride_updates';
      case 'messages':
        return 'coroute_messages';
      case 'community':
        return 'coroute_community_rides';
      case 'reviews':
        return 'coroute_reviews';
      case 'account':
        return 'coroute_account';
      case 'plan':
        return 'coroute_plan_reminders';
      case 'updates':
        return 'coroute_news';
      default:
        return 'coroute_social';
    }
  }
}

/// Quiet hours: start and end as minutes after midnight (a window may cross midnight).
class QuietHours {
  const QuietHours({this.on = true, this.start = '22:00', this.end = '05:00'});

  final bool on;
  final String start;
  final String end;

  static final RegExp _hhmm = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');

  static bool validTime(String? v) => v != null && _hhmm.hasMatch(v);

  static int minutesOf(String hhmm) {
    final m = _hhmm.firstMatch(hhmm);
    return m == null ? 0 : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  static String format(int minutes) {
    final m = ((minutes % 1440) + 1440) % 1440;
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  /// True when local [minutes] (after midnight) is inside the window (start inclusive, end exclusive).
  bool covers(int minutes) {
    if (!on) return false;
    final s = minutesOf(start);
    final e = minutesOf(end);
    if (s == e) return false;
    return s < e ? minutes >= s && minutes < e : minutes >= s || minutes < e;
  }

  QuietHours copyWith({bool? on, String? start, String? end}) =>
      QuietHours(on: on ?? this.on, start: validTime(start) ? start! : this.start, end: validTime(end) ? end! : this.end);

  Map<String, Object> toJson() => {'on': on, 'start': start, 'end': end};

  static QuietHours fromJson(Object? raw) {
    if (raw is! Map) return const QuietHours();
    final s = raw['start'];
    final e = raw['end'];
    return QuietHours(
      on: raw['on'] is bool ? raw['on'] as bool : true,
      start: s is String && validTime(s) ? s : '22:00',
      end: e is String && validTime(e) ? e : '05:00',
    );
  }

  String get label => on ? '$start to $end' : 'Off';
}

/// The rider's notification preferences (GET /api/me/notification-prefs).
class NotificationPrefsModel {
  const NotificationPrefsModel({this.categories = const {}, this.quiet = const QuietHours(), this.tz = 'Asia/Kolkata'});

  final Map<String, bool> categories;
  final QuietHours quiet;
  final String tz;

  /// Safety is always on; unknown categories default to on.
  bool isOn(String id) => id == 'safety' || (categories[id] ?? true);

  NotificationPrefsModel withCategory(String id, bool on) {
    if (id == 'safety' || NotificationCategories.byId(id) == null) return this;
    return NotificationPrefsModel(categories: {...categories, id: on}, quiet: quiet, tz: tz);
  }

  NotificationPrefsModel withQuiet(QuietHours q) => NotificationPrefsModel(categories: categories, quiet: q, tz: tz);

  int get offCount => NotificationCategories.all.where((c) => !c.locked && !isOn(c.id)).length;

  /// One-line summary for the Settings row.
  String get summary {
    final parts = <String>['Safety alerts always on'];
    if (offCount > 0) parts.add('$offCount off');
    parts.add(quiet.on ? 'quiet ${quiet.start}-${quiet.end}' : 'no quiet hours');
    return parts.join(' · ');
  }

  static NotificationPrefsModel fromJson(Object? raw) {
    if (raw is! Map) return const NotificationPrefsModel();
    final cats = <String, bool>{};
    final c = raw['categories'];
    if (c is Map) {
      c.forEach((k, v) {
        if (k is String && v is bool && NotificationCategories.byId(k) != null) cats[k] = v;
      });
    }
    cats['safety'] = true;
    final tz = raw['tz'];
    return NotificationPrefsModel(
      categories: cats,
      quiet: QuietHours.fromJson(raw['quiet']),
      tz: tz is String && RegExp(r'^[A-Za-z_]+(/[A-Za-z0-9_+-]+){0,2}$').hasMatch(tz) ? tz : 'Asia/Kolkata',
    );
  }

  Map<String, Object> toJson() => {
        'categories': {for (final c in NotificationCategories.all) if (!c.locked) c.id: isOn(c.id)},
        'quiet': quiet.toJson(),
        'tz': tz,
      };
}
