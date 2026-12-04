// v3.62 QA: Flutter 3.47 keeps a SnackBar with an action on screen until it is closed (`persist` defaults to true
// when `action` is set). Explore's "Use my location" note stayed for minutes over "Show all". Every SnackBar in lib/
// that has an action must say `persist:` (false, or a deliberate true), or go through showAppToast. Source scan.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files another agent is changing at the time of this check (cockpit / intercom). Remove an entry once it sets
/// `persist`; the test fails when an entry is no longer needed, so the list never goes stale.
const _pendingElsewhere = <String>{};

/// The `SnackBar(...)` calls with an action and no `persist:` in [src] (line numbers).
List<int> snackBarsWithoutPersist(String src) {
  final out = <int>[];
  final re = RegExp(r'(?<![A-Za-z0-9_])SnackBar\(');
  for (final m in re.allMatches(src)) {
    var i = m.end, depth = 1;
    while (i < src.length && depth > 0) {
      final c = src[i];
      if (c == '(') depth++;
      if (c == ')') depth--;
      i++;
    }
    final body = src.substring(m.start, i);
    final hasAction = RegExp(r'\baction:(?!\s*null\b)').hasMatch(body);
    if (hasAction && !body.contains('persist:')) out.add('\n'.allMatches(src.substring(0, m.start)).length + 1);
  }
  return out;
}

void main() {
  test('the scanner finds a SnackBar with an action and no persist', () {
    expect(snackBarsWithoutPersist("x(SnackBar(content: Text('a'), action: SnackBarAction(label: 'b', onPressed: f)));"), [1]);
    expect(snackBarsWithoutPersist("x(SnackBar(persist: false, content: Text('a'), action: SnackBarAction(label: 'b', onPressed: f)));"), isEmpty);
    expect(snackBarsWithoutPersist("x(SnackBar(content: Text('a')));"), isEmpty);
    expect(snackBarsWithoutPersist("x(SnackBar(content: Text('a'), action: null));"), isEmpty);
  });

  test('every SnackBar with an action in lib/ goes away by itself', () {
    final bad = <String>[];
    final stillNeeded = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll('\\', '/');
      final lines = snackBarsWithoutPersist(f.readAsStringSync());
      if (lines.isEmpty) continue;
      if (_pendingElsewhere.contains(path)) {
        stillNeeded.add(path);
        continue;
      }
      bad.addAll(lines.map((l) => '$path:$l'));
    }
    expect(bad, isEmpty, reason: 'set persist: false (or use showAppToast) on these SnackBars');
    expect(_pendingElsewhere.difference(stillNeeded), isEmpty, reason: 'fixed since: remove from _pendingElsewhere');
  });
}
