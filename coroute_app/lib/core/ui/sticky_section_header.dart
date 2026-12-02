import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'ui_tokens.dart';

/// Sticky section header delegate for long scrollable lists and grouped Settings.
/// Computes pinned height from the active text scale factor so large accessibility fonts never overflow.
class StickySectionDelegate extends SliverPersistentHeaderDelegate {
  final String title;
  final double textScale;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  const StickySectionDelegate({
    required this.title,
    required this.textScale,
    this.actionLabel,
    this.onAction,
    this.actionKey,
  });

  double get _height => 28.0 + 18.0 * textScale.clamp(1.0, 2.2);

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      height: _height,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: AppTheme.bg,
        border: overlapsContent ? Border(bottom: BorderSide(color: AppTheme.border)) : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.overline.copyWith(
                  color: AppTheme.accentText,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              key: actionKey,
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(actionLabel!, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant StickySectionDelegate oldDelegate) =>
      oldDelegate.title != title ||
      oldDelegate.textScale != textScale ||
      oldDelegate.actionLabel != actionLabel ||
      oldDelegate.onAction != onAction;
}
