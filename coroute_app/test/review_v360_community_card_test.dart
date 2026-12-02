import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/presentation/social/club_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// v3.60.0 review (device QA): the "Join with code" button label is shown whole on the community card.
void main() {
  for (final p in [AppPalette.dark, AppPalette.light]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('Join with code fits (${p.isLight ? 'light' : 'dark'} x$scale)', (tester) async {
        AppTheme.use(p);
        addTearDown(() => AppTheme.use(AppPalette.dark));
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.themeFor(p),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: SizedBox(
                      height: CommunityCard.height(context),
                      child: CommunityCard(title: 'Join a club', meta: 'Have a club link or code?', icon: Icons.qr_code_2_rounded, action: 'Join with code', outlined: true, onAction: () {}),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
        final label = tester.widget<Text>(find.text('Join with code'));
        expect(label.overflow, isNot(TextOverflow.ellipsis));
        final btn = tester.getRect(find.byType(OutlinedButton));
        final txt = tester.getRect(find.text('Join with code'));
        expect(btn.contains(txt.topLeft) && btn.contains(txt.bottomRight - const Offset(0.1, 0.1)), isTrue);
      });
    }
  }
}
