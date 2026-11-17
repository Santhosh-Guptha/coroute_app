// v3.64 pre-ride checklist scenarios (pure).
import 'package:flutter_test/flutter_test.dart';
import 'package:coroute_app/domain/expenses/pre_ride_checklist.dart';

void main() {
  const now = 1800000000000;
  group('v3.64 pre-ride checklist', () {
    test('K1 a new rider sees the default list grouped (documents first)', () {
      final c = PreRideChecklist();
      expect(c.total, defaultChecklist.length);
      expect(c.visible.first.group, 'Documents');
    });
    test('K2 "All good" ticks everything in one tap', () {
      final c = PreRideChecklist()..allGood();
      expect(c.allDone, isTrue);
    });
    test('K3 tick and untick one item', () {
      final c = PreRideChecklist()..toggle('tyres');
      expect(c.doneCount, 1);
      c.toggle('tyres');
      expect(c.doneCount, 0);
    });
    test('K4 own item added; duplicates (any case) and empty refused', () {
      final c = PreRideChecklist();
      expect(c.addCustom('Rain jacket'), isTrue);
      expect(c.addCustom('rain JACKET'), isFalse);
      expect(c.addCustom('   '), isFalse);
      expect(c.addCustom('x' * 51), isFalse);
    });
    test('K5 removing a default hides it; restore brings it back', () {
      final c = PreRideChecklist()..remove('puc');
      expect(c.visible.any((i) => i.id == 'puc'), isFalse);
      c.restoreDefaults();
      expect(c.visible.any((i) => i.id == 'puc'), isTrue);
    });
    test('K6 removing an own item deletes it', () {
      final c = PreRideChecklist()..addCustom('Gloves');
      final id = c.items.last.id;
      c.remove(id);
      expect(c.items.any((i) => i.id == id), isFalse);
    });
    test('K7 ticks from yesterday start fresh; own items stay', () {
      final c = PreRideChecklist()..addCustom('Gloves')..allGood();
      final back = PreRideChecklist.fromJson(c.toJson(now - 20 * 3600000), nowMs: now);
      expect(back.doneCount, 0);
      expect(back.items.any((i) => i.label == 'Gloves'), isTrue);
    });
    test('K8 ticks within the same ride day are kept (app restarted)', () {
      final c = PreRideChecklist()..toggle('fuel');
      final back = PreRideChecklist.fromJson(c.toJson(now - 3600000), nowMs: now);
      expect(back.done, contains('fuel'));
    });
    test('K9 a corrupted saved list falls back to the defaults', () {
      expect(PreRideChecklist.fromJson('garbage', nowMs: now).total, defaultChecklist.length);
      expect(PreRideChecklist.fromJson({'custom': [1, null, {'id': 5}]}, nowMs: now).total, defaultChecklist.length);
    });
    test('K10 control characters in an own item are removed', () {
      final c = PreRideChecklist();
      expect(c.addCustom('Spare\u0000 key\n'), isTrue);
      expect(c.items.last.label.contains('\u0000'), isFalse);
    });
    test('K11 every item hidden: "all done" is never true for an empty list', () {
      final c = PreRideChecklist();
      for (final i in defaultChecklist) {
        c.remove(i.id);
      }
      expect(c.allDone, isFalse);
    });
  });
}
