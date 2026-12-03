// The switches are ON by default since 3 Dec 2026 (owner). Home with the default switches (no switch service, so every
// switch reads its default) must fit a 320 dp phone at text x1.3 in both themes. The "Next steps" row overflowed by
// 7 px there before its buttons stacked on narrow cards.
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
import 'package:coroute_app/data/services/feature_flags_service.dart';
import 'package:coroute_app/presentation/home/home_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AppTheme.use(AppPalette.dark));

  for (final p in [AppPalette.dark, AppPalette.light]) {
    testWidgets('Home, switches at their defaults, 320 dp x1.3 (${p.isLight ? 'light' : 'dark'}): no overflow', (tester) async {
      FeatureFlagsService.instance = null;
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final api = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 404)), storage: const FlutterSecureStorage());
      final auth = AuthService(api);
      AppTheme.use(p);
      const size = Size(320, 2200);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AuthService>.value(value: auth),
        ],
        child: MaterialApp(
          theme: AppTheme.themeFor(p),
          home: MediaQuery(
            data: MediaQueryData(size: size, textScaler: TextScaler.linear(1.3), disableAnimations: true),
            child: const HomeScreen(),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(FeatureFlagsService.on(FeatureFlagsService.redesignV362Flag), isTrue);
      expect(FeatureFlagsService.on('homeNextSteps'), isTrue);
    });
  }
}
