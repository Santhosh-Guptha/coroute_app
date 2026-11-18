import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/ride/ride_end_guard.dart';

void main() {
  test('no alerts: the ride may end', () => expect(RideEndGuard.blockMessage(const []), isNull));
  test('only closed alerts: the ride may end', () => expect(RideEndGuard.blockMessage(const [('Kiran Rao', false)]), isNull));
  test('an open SOS blocks, naming the rider', () {
    expect(RideEndGuard.blockMessage(const [('Kiran Rao', true)]), "Kiran's SOS is still open. Make sure Kiran is safe and close the SOS before ending the ride.");
  });
  test('no name: a neutral message', () => expect(RideEndGuard.blockMessage(const [('  ', true)]), contains("A rider's SOS")));
  test('the first open alert is named', () => expect(RideEndGuard.blockMessage(const [('Asha', false), ('Ravi K', true)]), startsWith("Ravi's")));
}
