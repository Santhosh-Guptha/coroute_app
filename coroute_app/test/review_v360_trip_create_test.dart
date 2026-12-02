import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/presentation/trip_planner/trip_planner_screen.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "enhance trip creation"): "Start right away" needs no typed name.
void main() {
  test('default ride name is short, dated and long enough for the name rule (>= 2 chars)', () {
    expect(TripPlannerScreen.defaultRideName(DateTime(2026, 12, 2)), 'Ride, 2 Dec');
    expect(TripPlannerScreen.defaultRideName(DateTime(2027, 1, 31)), 'Ride, 31 Jan');
    for (var m = 1; m <= 12; m++) {
      expect(TripPlannerScreen.defaultRideName(DateTime(2026, m, 1)).length, inInclusiveRange(2, 40));
    }
  });
}
