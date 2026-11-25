import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/report/replay_board.dart';
import 'package:coroute_app/presentation/report/replay_widgets.dart';

// v3.57.5 replay: the live leaderboard by speed re-orders with a slide; leader and arrows show.
BoardRow row(String id, int rank, {int kmh = 50, RiderReplayState state = RiderReplayState.riding, int move = 0}) => BoardRow(
      rider: RiderNow(userId: id, name: id.toUpperCase(), state: state, kmh: kmh, km: 10),
      rank: rank,
      leader: rank == 1,
      move: move,
    );

Widget host(List<BoardRow> rows) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: ReplayLeaderboard(rows: rows, colors: const {'a': Colors.red, 'b': Colors.blue, 'c': Colors.green}))),
    );

void main() {
  testWidgets('rows sit by rank and slide when the order changes', (tester) async {
    await tester.pumpWidget(host([row('a', 1, kmh: 80), row('b', 2, kmh: 60), row('c', 3, state: RiderReplayState.stopped)]));
    double top(String id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy;
    expect(top('a'), lessThan(top('b')));
    expect(top('b'), lessThan(top('c')));
    expect(find.textContaining('80', findRichText: true), findsOneWidget);
    expect(find.textContaining('stopped'), findsOneWidget);

    await tester.pumpWidget(host([row('b', 1, kmh: 90, move: 1), row('a', 2, kmh: 70, move: -1), row('c', 3, state: RiderReplayState.stopped)]));
    await tester.pump(const Duration(milliseconds: 100));
    // Mid-slide: B has started moving up but has not arrived.
    await tester.pumpAndSettle();
    expect(top('b'), lessThan(top('a')));
    expect(find.byIcon(Icons.arrow_drop_up_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_drop_down_rounded), findsOneWidget);
  });

  testWidgets('phase chip and toast banner render', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          ReplayPhaseChip(phase: DayPhase.sunrise),
          ReplayToastBanner(toast: ReplayToast(from: 0, to: 1, title: 'Stop at Kadthal', subtitle: '27 min · 2 riders', kind: 'stop')),
        ]),
      ),
    ));
    expect(find.text('Sunrise'), findsOneWidget);
    expect(find.text('Stop at Kadthal'), findsOneWidget);
  });
}
