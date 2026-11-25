import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/domain/ride/arrival_board.dart';
import 'package:coroute_app/presentation/rider/widgets/arrival_board_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AppTheme.use(AppPalette.dark));

  Widget host(Widget child) => MaterialApp(
        theme: AppTheme.themeFor(AppPalette.dark),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
      );

  testWidgets('ArrivalBoardCard renders summary, expands on tap, and fires onStart', (tester) async {
    var started = false;
    final rows = [
      const ArrivalRow(userId: 'u1', name: 'Prudhvi', state: ArrivalState.arrived, isMe: false, arrivedAtMs: 1795400000000),
      const ArrivalRow(userId: 'me', name: 'You', state: ArrivalState.riding, isMe: true, etaMin: 12, distanceM: 5200),
      const ArrivalRow(userId: 'u2', name: 'Kiran', state: ArrivalState.notStarted, isMe: false),
    ];

    await tester.pumpWidget(host(ArrivalBoardCard(
      title: 'Toll Plaza Meetup',
      badge: 'MEET-UP',
      rows: rows,
      canStart: true,
      onStart: () => started = true,
    )));

    // Collapsed header
    expect(find.byKey(const Key('arrival_board')), findsOneWidget);
    expect(find.text('Toll Plaza Meetup'), findsOneWidget);
    expect(find.text('MEET-UP'), findsOneWidget);
    expect(find.textContaining('1 arrived · 1 riding · 1 not started'), findsOneWidget);

    // Can start button is visible
    expect(find.byKey(const Key('arrival_board_start')), findsOneWidget);
    await tester.tap(find.byKey(const Key('arrival_board_start')));
    await tester.pump();
    expect(started, isTrue);

    // Expand to show all rows
    await tester.tap(find.text('Toll Plaza Meetup'));
    await tester.pumpAndSettle();

    expect(find.text('Prudhvi'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Kiran'), findsOneWidget);
    expect(find.text("Hasn't started yet"), findsOneWidget);
  });
}
