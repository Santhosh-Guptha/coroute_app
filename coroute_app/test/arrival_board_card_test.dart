import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/data/models/pending_sos.dart';
import 'package:coroute_app/domain/ride/arrival_board.dart';
import 'package:coroute_app/presentation/rider/widgets/arrival_board_card.dart';
import 'package:coroute_app/presentation/rider/widgets/gathering_card.dart';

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

  testWidgets('ArrivalBoardCard fires onNudge for non-arrived other riders', (tester) async {
    String? nudgedId;
    final rows = [
      const ArrivalRow(userId: 'u1', name: 'Prudhvi', state: ArrivalState.arrived, isMe: false, arrivedAtMs: 1795400000000),
      const ArrivalRow(userId: 'me', name: 'You', state: ArrivalState.riding, isMe: true, etaMin: 5, distanceM: 2000),
      const ArrivalRow(userId: 'u2', name: 'Kiran', state: ArrivalState.notStarted, isMe: false),
    ];

    await tester.pumpWidget(host(ArrivalBoardCard(
      title: 'Movie Night',
      badge: 'DESTINATION',
      rows: rows,
      onNudge: (r) async => nudgedId = r.userId,
    )));

    await tester.tap(find.text('Movie Night'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('arrival_nudge_u1')), findsNothing);
    expect(find.byKey(const Key('arrival_nudge_me')), findsNothing);
    expect(find.byKey(const Key('arrival_nudge_u2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('arrival_nudge_u2')));
    await tester.pump();
    expect(nudgedId, 'u2');
    expect(find.text('Nudged'), findsOneWidget);
  });

  test('PendingSos preserves positionAtMs across encode/decode', () {
    final p = PendingSos(
      clientId: 'u1-100',
      groupId: 'GRP-1',
      lat: 17.4,
      lng: 78.4,
      type: 'SOS',
      createdAt: 1795400000000,
      positionAtMs: 1795399500000,
    );
    final decoded = PendingSos.decode(p.encode());
    expect(decoded, isNotNull);
    expect(decoded!.positionAtMs, 1795399500000);
  });

  testWidgets('ArrivalBoardCard renders +15m delay, delay label, and parked-here action', (tester) async {
    var parkedTapped = false;
    int? delayedBy;
    final rows = [
      const ArrivalRow(userId: 'me', name: 'You', state: ArrivalState.arrived, isMe: true, arrivedAtMs: 1795400000000, parkingNote: 'Basement B1'),
      const ArrivalRow(userId: 'u2', name: 'Kiran', state: ArrivalState.riding, isMe: false, etaMin: 7, distanceM: 3200),
    ];

    await tester.pumpWidget(host(ArrivalBoardCard(
      title: 'Toll Plaza Meetup',
      badge: 'MEET UP',
      rows: rows,
      canStart: true,
      delayMin: 15,
      onStart: () {},
      onDelayGathering: (m) async => delayedBy = m,
      onParkHere: () async => parkedTapped = true,
    )));

    expect(find.text('Start shifted +15 min by host'), findsOneWidget);
    expect(find.byKey(const Key('arrival_board_park_here')), findsOneWidget);
    expect(find.text('Update spot: Basement B1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('arrival_board_park_here')));
    await tester.pump();
    expect(parkedTapped, isTrue);

    expect(find.byKey(const Key('arrival_board_delay')), findsOneWidget);
    await tester.tap(find.byKey(const Key('arrival_board_delay')));
    await tester.pump();
    expect(delayedBy, 15);
  });

  testWidgets('GatheringCard renders +15m delay action and shifted banner for solo waiting host', (tester) async {
    int? delayedBy;
    await tester.pumpWidget(host(GatheringCard(
      placeName: 'Toll Plaza',
      arrived: 1,
      total: 1,
      myDistanceM: 40,
      canStart: true,
      delayMin: 15,
      onStart: () {},
      onDelayGathering: (m) async => delayedBy = m,
    )));

    expect(find.text('Start shifted +15 min by host'), findsOneWidget);
    expect(find.byKey(const Key('gathering_delay')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gathering_delay')));
    await tester.pump();
    expect(delayedBy, 15);
  });
}
