import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/trips/legacy_plan.dart';

void main() {
  test('a restored PLANNING room stays out of the cockpit unless it was already open', () {
    expect(LegacyPlanRules.keepOutOfCockpit('PLANNING'), isTrue);
    expect(LegacyPlanRules.keepOutOfCockpit('PLANNING', alreadyActive: true), isFalse);
    expect(LegacyPlanRules.keepOutOfCockpit('STARTED'), isFalse);
    expect(LegacyPlanRules.keepOutOfCockpit('PAUSED'), isFalse);
    expect(LegacyPlanRules.keepOutOfCockpit(null), isFalse);
  });

  test('host gets Start / Cancel, a rider Open / Leave', () {
    expect(LegacyPlanRules.actions(mine: true), ('Start ride', 'Cancel plan'));
    expect(LegacyPlanRules.actions(mine: false), ('Open ride', 'Leave'));
  });

  test('subtitle with and without a planned time', () {
    final at = DateTime(2026, 11, 22, 6, 0).millisecondsSinceEpoch;
    expect(LegacyPlanRules.subtitle(mine: true, scheduledAtMs: at), 'Sun 22 Nov · 6:00 AM · Planned with the earlier app version');
    expect(LegacyPlanRules.subtitle(mine: false), 'You joined this plan');
  });
}
