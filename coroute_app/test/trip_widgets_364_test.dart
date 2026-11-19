import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/domain/trips/trip_plan.dart';
import 'package:coroute_app/presentation/trips/trip_widgets.dart';

/// v3.64 planned trips: the trip card and the RSVP row render and react (no services needed).
void main() {
  tearDown(() => AppTheme.use(AppPalette.dark));

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)));

  testWidgets('trip card shows name, chip and who hosts; tap works', (tester) async {
    var tapped = false;
    final t = TripSummary(
      tripId: 'TRP-1',
      name: 'Weekend Ananthagiri ride',
      scheduledAt: DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch,
      myRole: TripRole.host,
      myRsvp: TripRsvp.going,
      counts: const TripCounts(going: 3, invited: 2),
      distanceKm: 164,
      roundTrip: true,
    );
    await tester.pumpWidget(host(TripCard(trip: t, onTap: () => tapped = true)));
    expect(find.text('Weekend Ananthagiri ride'), findsOneWidget);
    expect(find.textContaining('You host'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trip_card_TRP-1')));
    expect(tapped, isTrue);
  });

  testWidgets('an invitation card says who invited me', (tester) async {
    final t = TripSummary(tripId: 'TRP-2', name: 'Nallamala loop', hostFirstName: 'Kiran', myRole: TripRole.invited, myRsvp: TripRsvp.invited, scheduledAt: DateTime.now().add(const Duration(days: 11)).millisecondsSinceEpoch);
    await tester.pumpWidget(host(TripCard(trip: t, onTap: () {})));
    expect(find.textContaining('Kiran invited you'), findsOneWidget);
  });

  testWidgets('rsvp row picks an answer', (tester) async {
    TripRsvp? picked;
    await tester.pumpWidget(host(TripRsvpRow(current: TripRsvp.invited, onPick: (r) => picked = r)));
    await tester.tap(find.text('Maybe'));
    expect(picked, TripRsvp.maybe);
  });
}
