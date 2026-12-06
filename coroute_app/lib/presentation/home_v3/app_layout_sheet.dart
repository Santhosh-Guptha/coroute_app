import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/home_v3_prefs.dart';
import '../../domain/home/home_v3_stories.dart';

/// v3.62 Settings → App → Layout (owner, 5 Dec 2026): Bold (default) or Calm, for the whole app. Home follows it now;
/// other tabs get their Bold / Calm designs later. Saved per rider on this phone. Safety is the same in both: Emergency
/// stays on top and the safety line stays word for word.
class AppLayoutSheet extends StatelessWidget {
  const AppLayoutSheet({super.key});

  static const String rowTitle = 'Layout';

  /// The value line of the Settings row: "Bold · A big coloured top with ...".
  static String summary(AppLayout l) => '${l.label} · ${l.preview}';

  static Future<void> show(BuildContext context) => showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const AppLayoutSheet());

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLayoutStore.shared,
      builder: (context, _) {
        final now = AppLayoutStore.shared.layout;
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const AppSheetHeader(title: 'Layout', subtitle: 'How the app looks. Emergency and the safety line stay the same in both.'),
          for (final l in AppLayout.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                button: true,
                selected: l == now,
                label: '${l.label}${l == now ? ', chosen' : ''}. ${l.preview}',
                excludeSemantics: true,
                onTap: () => _pick(context, l),
                child: InkWell(
                  key: Key('app_layout_${l.name}'),
                  onTap: () => _pick(context, l),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 64),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: l == now ? AppTheme.accentText : AppTheme.border, width: l == now ? 2 : 1),
                      color: l == now ? AppTheme.tint : AppTheme.card,
                    ),
                    child: Row(children: [
                      Icon(l == now ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, color: AppTheme.accentText),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.label + (l == AppLayout.bold ? ' (default)' : ''), style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
                          Text(l.preview, style: AppText.caption),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
        ]);
      },
    );
  }

  Future<void> _pick(BuildContext context, AppLayout l) async {
    await AppLayoutStore.shared.set(l);
    if (context.mounted) Navigator.of(context).maybePop();
  }
}
