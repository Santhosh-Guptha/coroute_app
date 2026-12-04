// v3.62 permissions QA fix (emulator, Android 15/16: a row stayed on "Asking..." after the dialog was answered or
// never showed). Every ask ends: on the answer, when no dialog showed, after the app came back, at the cap, or on an
// error. Pure Dart (short real durations).
import 'dart:async';

import 'package:coroute_app/domain/permissions/permission_ask_guard.dart';
import 'package:flutter_test/flutter_test.dart';

PermissionAskGuard _guard({Duration? noDialog = const Duration(milliseconds: 40)}) => PermissionAskGuard(
      noDialogAfter: noDialog,
      graceAfterReturn: const Duration(milliseconds: 30),
      maxWait: const Duration(milliseconds: 400),
    );

void main() {
  test('the plugin answers: answered', () async {
    final g = _guard();
    expect(await g.run(() async => true), PermissionAskEnd.answered);
    expect(g.active, isFalse);
  });

  test('the plugin never answers and no dialog shows: noDialog', () async {
    final g = _guard();
    final end = await g.run(() => Completer<bool>().future);
    expect(end, PermissionAskEnd.noDialog);
    expect(g.leftApp, isFalse);
  });

  test('a dialog showed (app left), was answered (app back), plugin never answers: cameBack', () async {
    final g = _guard();
    final f = g.run(() => Completer<bool>().future);
    g.appLeft();
    await Future<void>.delayed(const Duration(milliseconds: 80)); // past the no-dialog limit: it must not fire
    expect(g.active, isTrue, reason: 'the rider is still in the dialog');
    g.appResumed();
    expect(await f, PermissionAskEnd.cameBack);
    expect(g.leftApp, isTrue);
  });

  test('a late answer within the grace after coming back wins', () async {
    final g = _guard();
    final c = Completer<bool>();
    final f = g.run(() => c.future);
    g.appLeft();
    g.appResumed();
    c.complete(true);
    expect(await f, PermissionAskEnd.answered);
  });

  test('the rider stays away (settings page): the hard cap ends it', () async {
    final g = _guard();
    final f = g.run(() => Completer<bool>().future);
    g.appLeft();
    expect(await f, PermissionAskEnd.timedOut);
  });

  test('an in-app page first (no no-dialog limit) still ends at the cap', () async {
    final g = _guard(noDialog: null);
    final sw = Stopwatch()..start();
    expect(await g.run(() => Completer<bool>().future), PermissionAskEnd.timedOut);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(350));
  });

  test('"a request is already running" (orphaned ask) is failed, never an unhandled error', () async {
    final g = _guard();
    expect(await g.run(() => Future<bool>.error(StateError('A request for permissions is already running'))), PermissionAskEnd.failed);
    expect(await _guard().run(() => throw StateError('sync throw')), PermissionAskEnd.failed);
  });

  test('a late answer or error after the end is ignored', () async {
    final g = _guard();
    final c = Completer<bool>();
    expect(await g.run(() => c.future), PermissionAskEnd.noDialog);
    c.completeError(StateError('late'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // A new ask on the same guard works.
    expect(await g.run(() async => false), PermissionAskEnd.answered);
  });

  test('cancel ends a running ask (screen closed)', () async {
    final g = _guard(noDialog: null);
    final f = g.run(() => Completer<bool>().future);
    g.cancel();
    expect(await f, PermissionAskEnd.timedOut);
    g.cancel(); // nothing running: no error
  });

  test('looksBlocked: no dialog (or an instant no) and still off means Android will not ask again', () {
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.noDialog, leftApp: false, granted: false), isTrue);
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.answered, leftApp: false, granted: false), isTrue);
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.failed, leftApp: false, granted: false), isTrue);
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.answered, leftApp: true, granted: false), isFalse, reason: 'the rider said no in the dialog');
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.cameBack, leftApp: true, granted: false), isFalse);
    expect(PermissionAskGuard.looksBlocked(PermissionAskEnd.noDialog, leftApp: false, granted: true), isFalse);
  });
}
