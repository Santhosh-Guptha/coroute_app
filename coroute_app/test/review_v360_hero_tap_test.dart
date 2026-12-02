import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/services/api_client.dart';
import 'package:coroute_app/data/services/auth_service.dart';
import 'package:coroute_app/presentation/home/home_screen.dart';

/// v3.60.0 review (device QA): a tap on the body of a Home hero card (its title, away from the
/// pill button) opens the card's action. Before, only the pill reacted.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AppTheme.use(AppPalette.dark));

  testWidgets('Home hero card: a tap on the card body opens its action', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 404)), storage: const FlutterSecureStorage());
    final auth = AuthService(api);
    const size = Size(390, 2200);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AuthService>.value(value: auth),
      ],
      child: MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        home: const MediaQuery(data: MediaQueryData(size: size, disableAnimations: true), child: HomeScreen()),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));

    const keys = ['hero_safety_check', 'hero_rides_near_you', 'hero_group_ride', 'hero_last_ride'];
    final shown = keys.where((k) => find.byKey(Key(k)).evaluate().isNotEmpty).toList();
    expect(shown, isNotEmpty, reason: 'Home shows at least one hero card');
    // Every hero card shown: its title (the card body, away from the pill button) sits inside a tappable
    // InkWell that belongs to the card. Before the fix only the pill's own InkWell reacted to taps.
    for (final k in shown) {
      final card = find.byKey(Key(k));
      final title = find.descendant(of: card, matching: find.byType(Text)).first;
      final tappable = find.ancestor(of: title, matching: find.byWidgetPredicate((w) => w is InkWell && w.onTap != null));
      final inCard = tappable.evaluate().where((e) => find.descendant(of: card, matching: find.byWidget(e.widget)).evaluate().isNotEmpty);
      expect(inCard, isNotEmpty, reason: '$k: a tap on the card body does nothing');
    }
  });
}
