import 'dart:async';

/// How one permission ask ended (see [PermissionAskGuard]).
enum PermissionAskEnd {
  /// The plugin answered (granted, denied or blocked for good).
  answered,

  /// The app never left the screen: Android showed no dialog (already decided, blocked for good, or suppressed).
  noDialog,

  /// The app left for the dialog or a settings page and came back, but the plugin never answered.
  cameBack,

  /// Nothing happened within the hard cap.
  timedOut,

  /// The plugin threw (e.g. "a request for permissions is already running" after an orphaned ask).
  failed,
}

/// v3.62 permissions QA fix (emulator, Android 15/16: a row stayed on "Asking..." until `pm grant` and a reopen).
///
/// The native permission future can stay open for good: the dialog is suppressed, the activity is recreated while it
/// shows, or another plugin asks for the same permission at the same time and takes the result. The screen used to
/// await that bare future, so its "Asking..." never ended. This guard ends every ask on the FIRST of:
///  * the plugin answers ([PermissionAskEnd.answered]) or throws ([PermissionAskEnd.failed]);
///  * the app never left the screen within [noDialogAfter] ([PermissionAskEnd.noDialog]; null = the ask starts with
///    an in-app page the rider reads first, e.g. the emergency texts disclosure, so no such limit);
///  * the app left (dialog / settings page) and came back, plus [graceAfterReturn] for a late plugin answer
///    ([PermissionAskEnd.cameBack]);
///  * [maxWait] ([PermissionAskEnd.timedOut]).
/// The caller then always reads the real status again; it never trusts the end reason as "granted".
///
/// Pure Dart: the screen forwards its lifecycle with [appLeft] / [appResumed].
class PermissionAskGuard {
  PermissionAskGuard({
    this.noDialogAfter = const Duration(seconds: 3),
    this.graceAfterReturn = const Duration(milliseconds: 1500),
    this.maxWait = const Duration(seconds: 60),
  });

  final Duration? noDialogAfter;
  final Duration graceAfterReturn;
  final Duration maxWait;

  Completer<PermissionAskEnd>? _done;
  Timer? _noDialog;
  Timer? _grace;
  Timer? _cap;
  bool _left = false;

  /// An ask is running and has not ended yet.
  bool get active => _done != null && !_done!.isCompleted;

  /// The app left the screen (a dialog or a settings page showed) during the current / last ask.
  bool get leftApp => _left;

  /// Runs [ask] and resolves on the first end listed on the class. A second call while one runs gets the same end.
  Future<PermissionAskEnd> run(Future<Object?> Function() ask) {
    if (active) return _done!.future;
    final done = _done = Completer<PermissionAskEnd>();
    _left = false;
    final wait = noDialogAfter;
    if (wait != null) {
      _noDialog = Timer(wait, () {
        if (!_left) _finish(PermissionAskEnd.noDialog);
      });
    }
    _cap = Timer(maxWait, () => _finish(PermissionAskEnd.timedOut));
    // A late answer or error after the ask ended is ignored (never an unhandled error).
    Future<Object?>.sync(ask).then((_) => _finish(PermissionAskEnd.answered), onError: (Object _, StackTrace _) => _finish(PermissionAskEnd.failed));
    return done.future;
  }

  /// The app went inactive / hidden / paused (a system dialog or a settings page is in front).
  void appLeft() {
    if (!active) return;
    _left = true;
    _noDialog?.cancel();
    _grace?.cancel();
  }

  /// The app is back in front. Ends the ask after [graceAfterReturn] unless the plugin answers first.
  void appResumed() {
    if (!active || !_left) return;
    _grace?.cancel();
    _grace = Timer(graceAfterReturn, () => _finish(PermissionAskEnd.cameBack));
  }

  /// Ends a running ask now (the screen is closing). Nothing happens when none runs.
  void cancel() => _finish(PermissionAskEnd.timedOut);

  void _finish(PermissionAskEnd end) {
    _noDialog?.cancel();
    _grace?.cancel();
    _cap?.cancel();
    final d = _done;
    if (d != null && !d.isCompleted) d.complete(end);
  }

  /// No dialog showed and the permission is still off: Android will not ask again, so offer the settings page.
  static bool looksBlocked(PermissionAskEnd end, {required bool leftApp, required bool granted}) {
    if (granted) return false;
    return end == PermissionAskEnd.noDialog || (end == PermissionAskEnd.answered && !leftApp) || (end == PermissionAskEnd.failed && !leftApp);
  }
}
