import 'package:coroute_app/domain/engagement/ride_end_prompt_gate.dart';
import 'package:flutter_test/flutter_test.dart';

/// v3.60.0 review (device QA): one prompt per ride end (rating, road data, store review never stack).
void main() {
  setUp(RideEndPromptGate.reset);
  tearDown(RideEndPromptGate.reset);

  test('the first prompt wins the ride end; the others wait', () {
    final t0 = DateTime(2026, 12, 2, 18);
    expect(RideEndPromptGate.tryClaim('wrapup', now: t0), isTrue);
    expect(RideEndPromptGate.tryClaim('roadData', now: t0.add(const Duration(seconds: 4))), isFalse);
    expect(RideEndPromptGate.tryClaim('storeReview', now: t0.add(const Duration(seconds: 30))), isFalse);
    expect(RideEndPromptGate.claimedBy, 'wrapup');
  });

  test('the same prompt may continue, and a later ride end is free again', () {
    final t0 = DateTime(2026, 12, 2, 18);
    expect(RideEndPromptGate.tryClaim('wrapup', now: t0), isTrue);
    expect(RideEndPromptGate.tryClaim('wrapup', now: t0.add(const Duration(minutes: 1))), isTrue);
    expect(RideEndPromptGate.tryClaim('roadData', now: t0.add(const Duration(minutes: 12))), isTrue);
  });

  test('the road-data question goes first when there is nothing to rate', () {
    final t0 = DateTime(2026, 12, 2, 18);
    expect(RideEndPromptGate.tryClaim('roadData', now: t0), isTrue);
    expect(RideEndPromptGate.tryClaim('storeReview', now: t0.add(const Duration(seconds: 5))), isFalse);
  });
}
