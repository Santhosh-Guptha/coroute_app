// v3.62 club-hosted rides: the card (Bold and Calm) renders in light and dark at text scale 1.3 on a small phone
// without overflow and reads as one TalkBack link; the budget card never shows a currency sign and says nothing is
// collected; the ask sheet waits for the ticks the ride asks for and refuses a note that asks for money.
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/core/ui/design_kit.dart' show DsButton, DsSwitchRow;
import 'package:coroute_app/domain/club_rides/club_ride_models.dart';
import 'package:coroute_app/domain/club_rides/club_ride_rules.dart';
import 'package:coroute_app/presentation/club_rides/club_ride_page.dart';
import 'package:coroute_app/presentation/club_rides/club_ride_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _ride = ClubRideCardData(
  rideId: 'crd_0123456789abcdef',
  crewId: 'cr_1',
  title: 'Sunrise to Srisailam, the long ghat road way',
  clubName: 'Deccan Riders',
  startAt: DateTime(2026, 12, 14, 5, 30),
  audience: ClubRideAudience.public,
  meetArea: 'Gachibowli area',
  destName: 'Srisailam',
  seats: 20,
  taken: 14,
  budgetTotal: 2850,
  goingCount: 14,
  goingNames: const ['Meena'],
  myStatus: 'WAITLIST',
);

Future<void> _pump(WidgetTester tester, Widget child, {bool dark = false}) async {
  final palette = dark ? AppPalette.dark : AppPalette.light;
  AppTheme.use(palette);
  tester.view.physicalSize = const Size(360 * 3, 740 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.themeFor(palette),
    home: MediaQuery(
      data: const MediaQueryData(size: Size(360, 740), textScaler: TextScaler.linear(1.3)),
      child: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
    ),
  ));
  await tester.pump();
}

void main() {
  for (final dark in [false, true]) {
    for (final bold in [true, false]) {
      testWidgets('card ${bold ? 'Bold' : 'Calm'} ${dark ? 'dark' : 'light'}: no overflow, one link, plain amounts', (tester) async {
        var taps = 0;
        await _pump(tester, ClubRideCard(ride: _ride, bold: bold, now: DateTime(2026, 12, 5), onTap: () => taps++), dark: dark);
        expect(tester.takeException(), isNull);
        final label = tester.getSemantics(find.byKey(const Key('club_ride_card_crd_0123456789abcdef'))).label;
        expect(label, contains('6 of 20 spots left'));
        expect(label, contains('About 2,850 per rider, host estimate'));
        expect(label, contains('On the waitlist'));
        expect(find.textContaining('₹'), findsNothing);
        await tester.tap(find.byKey(const Key('club_ride_card_crd_0123456789abcdef')));
        expect(taps, 1);
      });
    }
  }

  testWidgets('budget card: lines, the total per rider and the footnote', (tester) async {
    await _pump(tester, const ClubRideBudgetCard(lines: [BudgetLine(BudgetKind.fuel, 1300), BudgetLine(BudgetKind.stay, 1200), BudgetLine(BudgetKind.food, 350)]));
    expect(find.text('About 2,850 per rider'), findsOneWidget);
    expect(find.textContaining('Nothing is collected in CoRoute'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seat dots and condition rows read plainly', (tester) async {
    await _pump(
      tester,
      Column(children: [
        const ClubRideSeatDots(seats: 20, taken: 14, asking: 3),
        ClubRideConditionRow(row: const ConditionRow('minKm', ConditionKind.verified, false, need: 1000, have: 640)),
        ClubRideConditionRow(row: const ConditionRow('gearTick', ConditionKind.tick, false, need: true)),
      ]),
    );
    expect(find.bySemanticsLabel('6 of 20 spots left. 3 riders asking'), findsOneWidget);
    expect(find.text('Needs: you have 640 km'), findsOneWidget);
    expect(find.text('You confirm'), findsOneWidget);
  });

  testWidgets('ask sheet: Send waits for the ticks; a money note is refused', (tester) async {
    final page = ClubRidePageData(
      card: _ride,
      state: ClubRideState.open,
      conditions: const ClubRideConditions(gearTick: true),
      check: ConditionCheck.of(const ClubRideConditions(gearTick: true), const RiderFacts()),
    );
    await _pump(tester, SizedBox(height: 600, child: ClubRideAskSheet(data: page)));
    DsButton send() => tester.widget<DsButton>(find.byKey(const Key('cr_ask_send')));
    expect(send().onPressed, isNull);
    await tester.tap(find.descendant(of: find.byType(DsSwitchRow), matching: find.byType(Switch)).first);
    await tester.pump();
    expect(send().onPressed, isNotNull);
    await tester.enterText(find.byKey(const Key('cr_ask_note')), 'I will pay the advance by UPI');
    await tester.pump();
    expect(find.textContaining('No asking for money'), findsOneWidget);
    expect(send().onPressed, isNull);
  });
}
