import 'dart:io';

import 'package:coroute_app/core/theme/app_palette.dart';
import 'package:coroute_app/core/theme/app_theme.dart';
import 'package:coroute_app/presentation/shell/coroute_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// v3.60.0 review (P3 #11, a11y): `Semantics(button: true, excludeSemantics: true)` hides the child's tap
/// action, so TalkBack (and UI tools) saw buttons that could not be activated. Each such button now has its
/// own `onTap` (SOS buttons keep their "press and hold" `onLongPress`).
void main() {
  testWidgets('nav bar items and the Ride key expose a tap that works', (tester) async {
    AppTheme.use(AppPalette.dark);
    final h = tester.ensureSemantics();
    final taps = <NavSlot>[];
    var plus = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(body: const SizedBox.expand(), bottomNavigationBar: CoRouteNavBar(selected: NavSlot.home, onSelect: taps.add, onPlus: () => plus++)),
    ));
    for (final s in NavSlot.values) {
      final node = tester.getSemantics(find.byKey(Key('nav_${s.name}')));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue, reason: s.name);
      tester.binding.pipelineOwner.semanticsOwner!.performAction(node.id, SemanticsAction.tap);
    }
    expect(taps, NavSlot.values);
    h.dispose();
  });

  test('no button hides its tap from screen readers (source guard)', () {
    final bad = <String>[];
    final sem = RegExp(r'Semantics\(');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in sem.allMatches(s)) {
        final rest = s.substring(m.end, (m.end + 700).clamp(0, s.length));
        final ci = rest.indexOf('child:');
        if (ci < 0) continue;
        final head = rest.substring(0, ci);
        if (!head.contains('button: true') || !head.contains('excludeSemantics: true')) continue;
        if (head.contains('onTap') || head.contains('onLongPress')) continue;
        // The child carries its own tap (an InkWell / GestureDetector / button right under it).
        final child = rest.substring(ci, (ci + 400).clamp(0, rest.length));
        if (RegExp(r'\bonTap:|\bonPressed:').hasMatch(child)) bad.add('${f.path}:${s.substring(0, m.start).split('\n').length}');
      }
    }
    expect(bad, isEmpty, reason: 'add onTap to these Semantics nodes:\n${bad.join('\n')}');
  });
}
