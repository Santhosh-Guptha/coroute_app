// v3.62 negative scenarios, part E (25): large text and dark mode on a 360 dp phone, worst-case content.
// The plain renders of all five screens at x1.0 / x1.3 / x2.0, light and dark, 360 and 411 dp already have layout tests:
//   Notification centre  test/presentation/notifications/notification_center_v362_test.dart ("renders ... no overflow")
//   Settings v2          test/presentation/onboarding_settings_v362/settings_home_v2_test.dart ("sizes, text scale, themes")
//   Profile Insta, Who sees what, Edit profile v2 (MyProfileScreen)
//                        test/presentation/onboarding_settings_v362/profile_v362_test.dart (the screens matrix)
// This file adds the states those leave out, at x1.3 and x2.0, dark, 360 dp, every overflow collected (not only the
// first) while the whole list is scrolled: a long notification history with the longest titles, the empty centre,
// Who sees what when the profile cannot be loaded (Retry), and Edit profile filled to every limit with the field
// errors showing. Layout tests, not goldens (goldens differ on Windows and would write into the repo).
import 'dart:convert';

import 'package:coroute_app/core/constants/app_constants.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/ui.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/data/services/friends_service.dart';
import 'package:coroute_app/data/services/meta_service.dart';
import 'package:coroute_app/data/services/notification_inbox_store.dart';
import 'package:coroute_app/data/services/road_cred_service.dart';
import 'package:coroute_app/data/services/trip_storage_service.dart';
import 'package:coroute_app/domain/inbox/notification_inbox.dart';
import 'package:coroute_app/presentation/notifications/notification_center_screen.dart';
import 'package:coroute_app/presentation/onboarding_settings_v362/profile_privacy_v362_screen.dart';
import 'package:coroute_app/presentation/social/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/new_screens_off.dart';
import 'presentation/road_cred/road_cred_fixtures.dart';

const _flags = {FeatureFlagsService.redesignV362Flag: true, FeatureFlagsService.ridingPrivacyFlag: true};

/// Collects every layout overflow / render error while [body] runs (tester.takeException only keeps the first).
Future<List<String>> _overflows(WidgetTester tester, Future<void> Function() body) async {
  final errors = <String>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
  try {
    await body();
  } finally {
    FlutterError.onError = prev;
  }
  final e = tester.takeException();
  if (e != null) errors.add('$e'.split('\n').first);
  return errors;
}

/// The page's main vertical list: the tallest vertical Scrollable (not a text field's own scroller or a chip row).
Finder _mainList(WidgetTester tester) {
  final all = find.byType(Scrollable);
  var best = -1;
  var bestH = -1.0;
  for (var i = 0; i < all.evaluate().length; i++) {
    final w = tester.widget<Scrollable>(all.at(i));
    if (w.axisDirection != AxisDirection.down) continue;
    final h = tester.getSize(all.at(i)).height;
    if (h > bestH) {
      bestH = h;
      best = i;
    }
  }
  return best < 0 ? all.first : all.at(best);
}

Future<void> _scrollAll(WidgetTester tester) async {
  if (find.byType(Scrollable).evaluate().isEmpty) return;
  for (var i = 0; i < 40; i++) {
    await tester.drag(_mainList(tester), const Offset(0, -500), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void _view(WidgetTester tester) {
  AppTheme.use(AppPalette.dark);
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _app(List<ChangeNotifierProvider> providers, double scale, Widget home) => MultiProvider(
      providers: providers,
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true), child: child!),
        home: home,
      ),
    );

FeatureFlagsService _ff() {
  FeatureFlagsService.instance = null;
  return FeatureFlagsService(ApiClient(), autoStart: false)..applyPayload({'flags': {...newScreensOff, ..._flags}, 'updatedAt': 1}, persist: false);
}

const _longName = 'Venkata Subrahmanya Lakshminarasimha'; // the longest names riders type
const _longCity = 'Thiruvananthapuram Kazhakkoottam West';
final _longBio = ('Sunday sunrise runs to the ghats, chai at every dhaba on the way, slow miles and long chats with the crew. '
        'Always back before lunch, mostly. Ask me about the Araku valley loop.')
    .substring(0, 160);

Map<String, Object?> _profileAnswers({required bool fail}) => {
      ...FakeRcApi.defaultAnswers(),
      if (!fail)
        'GET /me/profile': {
          'ok': true,
          'profile': {
            'username': 'Venkata_Rides_2026',
            'name': _longName,
            'memberSince': DateTime.now().millisecondsSinceEpoch - 900 * 86400000,
            'publicStats': true,
            'discoverable': true,
            'publicLeaderboard': true,
            'city': _longCity,
            'bio': _longBio,
            'friendsSee': {'rideStats': true, 'rideList': false, 'garage': true, 'patches': false, 'clubs': true, 'riderScore': false, 'lastRide': true},
            'bioPublic': true,
          },
          'stats': {'trips': 1234, 'totalKm': 123456, 'ridingHours': 4321},
        },
      'GET /friends': {'ok': true, 'friends': [], 'incoming': [], 'outgoing': [], 'blocked': []},
    };

Future<List<ChangeNotifierProvider>> _profileServices({required bool fail}) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.keyUserId: 'rider_1',
    AppConstants.keyUserRole: AppConstants.riderRole,
    AppConstants.keyUserName: _longName,
  });
  FlutterSecureStorage.setMockInitialValues({});
  final api = FakeRcApi(answers: _profileAnswers(fail: fail));
  final ff = _ff();
  final friends = FriendsService(api, autoStart: false);
  final storage = TripStorageService(api);
  await storage.loadSavedTrips();
  try {
    await friends.refreshAll();
  } catch (_) {}
  return [
    ChangeNotifierProvider<ApiClient>.value(value: api),
    ChangeNotifierProvider<FeatureFlagsService>.value(value: ff),
    ChangeNotifierProvider<RoadCredService>.value(value: RoadCredService(api, featureOn: ff.isOn)),
    ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
    ChangeNotifierProvider<MetaService>.value(value: MetaService(api)),
    ChangeNotifierProvider<FriendsService>.value(value: friends),
    ChangeNotifierProvider<TripStorageService>.value(value: storage),
  ];
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SwrCache.shared.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (_) async => null);
  });
  tearDown(() {
    FeatureFlagsService.instance = null;
    NotificationInboxStore.shared.resetForTest();
    AppTheme.use(AppPalette.dark);
    SwrCache.shared.clear();
  });

  for (final scale in const [1.3, 2.0]) {
    group('dark, 360 dp, text x$scale', () {
      testWidgets('Notification centre: 40 rows with the longest titles, scrolled to the end, filters too', (tester) async {
        _view(tester);
        final now = DateTime.now().millisecondsSinceEpoch;
        const types = ['GROUP_SOS', 'TRIP_REMINDER', 'POLL_CREATED', 'SECURITY_NEW_SIGNIN', 'CREW_INVITE', 'FRIEND_ACCEPTED'];
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({
            'notif_inbox_v362_u1': jsonEncode({
              'log': [
                for (var i = 0; i < 40; i++)
                  InboxRecord(
                    id: 'r$i',
                    type: types[i % types.length],
                    title: 'Venkata Subrahmanya from Thiruvananthapuram Kazhakkoottam Riders Club invited you to the Ananthagiri sunrise loop $i',
                    body: 'Meet at the Gachibowli flyover parking at 5:15, bring rain gear, the ghat section is wet after last night $i',
                    at: now - i * 3 * 3600000,
                    payload: {'eventId': 'ev$i', if (i % types.length == 0) 'alertId': 'a$i'},
                  ).toJson(),
              ],
              'read': {'ids': <String>[], 'all': 0},
            }),
          });
          FlutterSecureStorage.setMockInitialValues({});
          NotificationInboxStore.shared.resetForTest();
          await NotificationInboxStore.shared.ensureLoaded('u1');
        });
        final api = ApiClient();
        final errors = await _overflows(tester, () async {
          await tester.pumpWidget(_app([
            ChangeNotifierProvider<ApiClient>.value(value: api),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: _ff()),
            ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
          ], scale, const NotificationCenterScreen()));
          await _settle(tester);
          expect(find.byKey(const Key('notif_center')), findsOneWidget);
          expect(find.textContaining('Venkata Subrahmanya'), findsWidgets, reason: 'the long rows are really drawn');
          await _scrollAll(tester);
          // Each filter chip (horizontal list) at the large text size.
          final chips = find.byType(ChoiceChip);
          for (var i = 0; i < chips.evaluate().length; i++) {
            await tester.ensureVisible(chips.at(i));
            await tester.tap(chips.at(i), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 200));
          }
        });
        expect(errors, isEmpty);
      });

      testWidgets('Notification centre: empty (nothing yet)', (tester) async {
        _view(tester);
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          FlutterSecureStorage.setMockInitialValues({});
          NotificationInboxStore.shared.resetForTest();
          await NotificationInboxStore.shared.ensureLoaded('u1');
        });
        final api = ApiClient();
        final errors = await _overflows(tester, () async {
          await tester.pumpWidget(_app([
            ChangeNotifierProvider<ApiClient>.value(value: api),
            ChangeNotifierProvider<FeatureFlagsService>.value(value: _ff()),
            ChangeNotifierProvider<AuthService>.value(value: AuthService(api)),
          ], scale, const NotificationCenterScreen()));
          await _settle(tester);
          await _scrollAll(tester);
        });
        expect(errors, isEmpty);
      });

      testWidgets('Who sees what: the profile could not be loaded (Retry state)', (tester) async {
        _view(tester);
        final providers = await tester.runAsync(() => _profileServices(fail: true));
        final errors = await _overflows(tester, () async {
          await tester.pumpWidget(_app(providers!, scale, const ProfilePrivacyV362Screen()));
          await _settle(tester);
          expect(find.text(ProfilePrivacyV362Screen.title), findsWidgets);
          final retry = find.byKey(const Key('wsw_retry'), skipOffstage: false);
          for (var i = 0; i < 20 && retry.evaluate().isEmpty; i++) {
            await tester.drag(_mainList(tester), const Offset(0, -300), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 120));
          }
          expect(retry, findsOneWidget, reason: 'the Retry state, not a spinner');
          await _scrollAll(tester);
        });
        expect(errors, isEmpty);
      });

      testWidgets('Who sees what: longest name / city / bio, mixed switches, scrolled to the end', (tester) async {
        _view(tester);
        final providers = await tester.runAsync(() => _profileServices(fail: false));
        final errors = await _overflows(tester, () async {
          await tester.pumpWidget(_app(providers!, scale, const ProfilePrivacyV362Screen()));
          await _settle(tester);
          await _scrollAll(tester);
        });
        expect(errors, isEmpty);
      });

      testWidgets('Edit profile v2: every field at its limit, the field errors showing', (tester) async {
        _view(tester);
        final providers = await tester.runAsync(() => _profileServices(fail: false));
        final errors = await _overflows(tester, () async {
          await tester.pumpWidget(_app(providers!, scale, const MyProfileScreen()));
          await _settle(tester);
          expect(find.byKey(const Key('pf_edit_v362')), findsOneWidget);
          // A bio the gateway's rules refuse (a phone number), and Save tried: the error shows under the field.
          await tester.ensureVisible(find.byKey(const Key('pf_edit_bio')));
          await tester.enterText(find.byKey(const Key('pf_edit_bio')), 'Call me on 98765 43210 for the Sunday ghat ride, chai on me at the top');
          await tester.pump();
          // The header (Cancel / Save) scrolls with the form in a lazy list: back to the top first.
          final save = find.byKey(const Key('pf_edit_save'));
          for (var i = 0; i < 30 && save.evaluate().isEmpty; i++) {
            await tester.drag(_mainList(tester), const Offset(0, 600), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 120));
          }
          await tester.ensureVisible(save);
          await tester.tap(save, warnIfMissed: false);
          await _settle(tester);
          await tester.ensureVisible(find.byKey(const Key('pf_edit_bio')));
          await tester.pump();
          expect(find.textContaining('Leave phone numbers out of your bio'), findsWidgets, reason: 'the field error is on screen');
          await _scrollAll(tester);
        });
        expect(errors, isEmpty);
      });
    });
  }
}
