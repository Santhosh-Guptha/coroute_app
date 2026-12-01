import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'app_motion.dart';
import 'ui_tokens.dart';

/// Scrim behind every pop-up (sheets, dialogs, in-cockpit panels): dims the
/// map enough to show that the screen behind is inactive, and a tap on it
/// closes the pop-up (except the few protected ones).
abstract final class AppScrim {
  /// The dark background token (0xFF15181C) at 45 %: soft, not a black-out.
  static const Color color = Color(0x7315181C);
}

/// The one way to open a bottom sheet: same 36 x 4 handle, 20 dp top corners,
/// 20 dp side padding, safe area, keyboard-aware, 230 ms open/close,
/// the cockpit scrim behind it. A tap on the scrim, the back button and a
/// drag down close it ([isDismissible] / [enableDrag]; keep both on unless an
/// accidental dismissal is dangerous).
///
/// [title] adds an [AppSheetHeader]. The [builder] content is placed in a
/// Flexible, so a ListView inside it scrolls instead of overflowing. Use
/// [isScrollControlled] for tall sheets or sheets with text fields. Do not
/// draw your own drag handle inside [builder].
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  String? title,
  bool isDismissible = true,
  bool enableDrag = true,
  BoxConstraints? constraints,
  RouteSettings? routeSettings,
}) {
  final screenSize = MediaQuery.sizeOf(context);
  final effectiveConstraints = constraints ??
      BoxConstraints(
        maxWidth: 600,
        maxHeight: screenSize.height * 0.88,
      );

  return showModalBottomSheet<T>(
    context: context,
    routeSettings: routeSettings,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: enableDrag,
    useSafeArea: true,
    barrierColor: AppScrim.color,
    constraints: effectiveConstraints,
    backgroundColor: AppTheme.card,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetTop),
    clipBehavior: Clip.antiAlias,
    // Round 7: spring in, ease out; reduce motion / battery saver shorten or remove it.
    sheetAnimationStyle: AppMotion.sheetStyleOf(context),
    builder: (ctx) {
      final t = title;
      final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, enableDrag ? 0.0 : Space.s16, 20, 24 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (t != null) AppSheetHeader(title: t),
              Flexible(child: builder(ctx)),
            ],
          ),
        ),
      );
    },
  );
}

/// Title row for a sheet: title, optional one-line subtitle, optional
/// trailing widget, optional close button.
class AppSheetHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool showClose;

  const AppSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.showClose = false,
  });

  @override
  Widget build(BuildContext context) {
    final sub = subtitle;
    final tr = trailing;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 18)),
                ),
                if (sub != null && sub.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label),
                  ),
              ],
            ),
          ),
          if (tr != null) ...[const SizedBox(width: Space.s8), tr],
          if (showClose)
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              tooltip: 'Close',
              icon: Icon(Icons.close_rounded, color: AppTheme.text2),
            ),
        ],
      ),
    );
  }
}
