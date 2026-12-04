import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/offline_sync.dart';
import '../../domain/net/offline_policy.dart';

/// v3.57.8 offline sync, everywhere outside the live ride: a small pill at the bottom says "Offline · showing saved
/// data", "2 changes saved on your phone", "Syncing…" or "1 change could not be saved"; a tap opens the list
/// (send again / remove). Hidden during a live ride (the cockpit has its own Offline chip and socket outbox).
class OfflineStatusHost extends StatelessWidget {
  final Widget child;

  /// The app's navigator (this host sits above it, so the sheet opens through it).
  final GlobalKey<NavigatorState> navigatorKey;
  const OfflineStatusHost({super.key, required this.child, required this.navigatorKey});

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<OfflineSync?>();
    final riding = context.select<ConvoyService?, bool>((c) => c?.activeConvoy != null);
    final line = sync?.statusLine ?? '';
    final signedIn = context.select<AuthService?, bool>((a) => a?.isAuthenticated ?? false);
    final show = sync != null && OfflinePolicy.showStatusPill(signedIn: signedIn, riding: riding, line: line);
    return Stack(children: [
      child,
      if (show)
        Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.paddingOf(context).bottom + 84,
          child: Center(child: _Pill(sync: sync, line: line, navigatorKey: navigatorKey)),
        ),
    ]);
  }
}

class _Pill extends StatelessWidget {
  final OfflineSync sync;
  final String line;
  final GlobalKey<NavigatorState> navigatorKey;
  const _Pill({required this.sync, required this.line, required this.navigatorKey});

  @override
  Widget build(BuildContext context) {
    final failed = sync.failed.isNotEmpty;
    final offline = !sync.online;
    final color = failed ? AppTheme.sos : (offline ? AppTheme.text : AppTheme.primary);
    return Material(
      color: AppTheme.card,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        key: const Key('offline_pill'),
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          final ctx = navigatorKey.currentContext;
          if (ctx != null) SyncStatusSheet.show(ctx);
        },
        child: Semantics(
          button: true,
          label: '$line. Show details',
          excludeSemantics: true,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), border: Border.all(color: color.withValues(alpha: 0.5))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(failed ? Icons.error_outline_rounded : (offline ? Icons.cloud_off_rounded : Icons.sync_rounded), size: 18, color: color),
              const SizedBox(width: 8),
              Flexible(child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The list behind the pill: what waits, what was refused (with the gateway's reason), Send again / Remove.
class SyncStatusSheet extends StatelessWidget {
  const SyncStatusSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppTheme.card,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (_) => const SyncStatusSheet(),
      );

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<OfflineSync>();
    final waiting = sync.waiting;
    final failed = sync.failed;
    final when = sync.lastSyncAt > 0 ? DateFormat('h:mm a').format(DateTime.fromMillisecondsSinceEpoch(sync.lastSyncAt)) : '';
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), children: [
          Row(children: [
            Icon(sync.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded, color: sync.online ? AppTheme.success : AppTheme.text2),
            const SizedBox(width: 10),
            Expanded(child: Text(sync.online ? 'Online' : 'No internet', style: AppText.title)),
            TextButton(onPressed: () => sync.checkNow(), child: const Text('Check now')),
          ]),
          const SizedBox(height: 4),
          Text(
            sync.online
                ? (waiting.isEmpty ? 'Everything is saved.${when.isEmpty ? '' : ' Last sync $when.'}' : 'Sending your changes now.')
                : 'Keep using CoRoute: you see what was saved, and your changes go out when the internet is back. SOS and crash alerts use texts and calls, so they never wait.',
            style: AppText.label,
          ),
          if (failed.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Could not be saved', style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: AppTheme.sos)),
            for (final w in failed) _row(context, sync, w),
          ],
          if (waiting.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Waiting to sync (${waiting.length})', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            for (final w in waiting) _row(context, sync, w),
          ],
        ]),
      ),
    );
  }

  Widget _row(BuildContext context, OfflineSync sync, PendingWrite w) {
    final t = DateFormat('d MMM, h:mm a').format(DateTime.fromMillisecondsSinceEpoch(w.createdAt));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DsCard(
        key: ValueKey('pending_${w.id}'),
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(children: [
          Icon(w.failed ? Icons.error_outline_rounded : Icons.schedule_rounded, color: w.failed ? AppTheme.sos : AppTheme.text2, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w.label, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
              Text(w.failed ? w.error : 'Saved $t', style: AppText.caption),
            ]),
          ),
          if (w.failed) TextButton(onPressed: () => sync.retry(w.id), child: const Text('Send again')),
          IconButton(tooltip: 'Remove this change', onPressed: () => sync.discard(w.id), icon: Icon(Icons.close_rounded, color: AppTheme.muted)),
        ]),
      ),
    );
  }
}

/// A screen's own "waiting to sync" note for its changes (paths starting with [prefix]); nothing when none.
class PendingChangesNote extends StatelessWidget {
  final String prefix;
  const PendingChangesNote({super.key, required this.prefix});

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<OfflineSync?>();
    final list = sync?.pendingFor(prefix) ?? const <PendingWrite>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final labels = <String, int>{};
    for (final w in list) {
      labels[w.label] = (labels[w.label] ?? 0) + 1;
    }
    final text = labels.entries.map((e) => e.value == 1 ? e.key : '${e.value} × ${e.key.toLowerCase()}').join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DsCard(
        key: const Key('pending_changes_note'),
        tinted: true,
        onTap: () => SyncStatusSheet.show(context),
        semanticsLabel: 'Saved on your phone, waiting to sync: $text',
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Icon(Icons.schedule_rounded, color: AppTheme.accentText),
          const SizedBox(width: 10),
          Expanded(child: Text('Saved on your phone, syncs when online: $text', style: AppText.label.copyWith(color: AppTheme.text))),
        ]),
      ),
    );
  }
}

/// The words a screen shows after a change that was saved on the phone instead of sent.
const String kSavedOfflineMessage = 'Saved on your phone. It syncs when you are online.';

/// True when a write's answer means "queued on the phone".
bool wasQueued(Object? res) => OfflinePolicy.isQueued(res);
