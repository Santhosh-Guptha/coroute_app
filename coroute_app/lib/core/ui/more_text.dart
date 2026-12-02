import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'ui_tokens.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "reduce the texts, easy to see and understand"): one short line
/// always shown, the details behind "Learn more" (opened in place, closed with "Show less").
///
/// Use it for explanations on settings and info screens. Never for consent or legal disclosures, safety
/// prompts or anything a rider must read before acting: those stay fully visible.
class DsMoreText extends StatefulWidget {
  const DsMoreText(this.short, {super.key, required this.more, this.style});

  /// The line everybody reads (one or two short sentences).
  final String short;

  /// The full explanation, shown under [short] after "Learn more".
  final String more;

  final TextStyle? style;

  static const String moreLabel = 'Learn more';
  static const String lessLabel = 'Show less';

  @override
  State<DsMoreText> createState() => _DsMoreTextState();
}

class _DsMoreTextState extends State<DsMoreText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? AppText.caption.copyWith(color: AppTheme.text2);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(widget.short, style: style),
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: Alignment.topLeft,
        child: _open
            ? Padding(padding: const EdgeInsets.only(top: Space.s8), child: Text(widget.more, style: style))
            : const SizedBox(width: double.infinity),
      ),
      Semantics(
        button: true,
        expanded: _open,
        child: TextButton(
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4), minimumSize: const Size(48, 40), tapTargetSize: MaterialTapTargetSize.padded),
          onPressed: () => setState(() => _open = !_open),
          child: Text(_open ? DsMoreText.lessLabel : DsMoreText.moreLabel),
        ),
      ),
    ]);
  }
}
