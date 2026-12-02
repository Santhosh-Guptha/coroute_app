import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';

/// Soft 2-second highlight pulse used after deep-linking from Find anything or Settings search.
/// Honors reduced-motion accessibility settings by holding a static subtle outline instead of animating.
class HighlightPulse extends StatefulWidget {
  final bool active;
  final Widget child;
  final BorderRadius borderRadius;

  const HighlightPulse({
    super.key,
    required this.active,
    required this.child,
    this.borderRadius = Radii.mdAll,
  });

  @override
  State<HighlightPulse> createState() => _HighlightPulseState();
}

class _HighlightPulseState extends State<HighlightPulse> with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;
  Timer? _settleTimer;
  bool _glowing = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _arm();
  }

  @override
  void didUpdateWidget(covariant HighlightPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _arm();
  }

  void _arm() {
    _settleTimer?.cancel();
    _glowing = true;
    _settleTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      _ctrl?.stop();
      setState(() => _glowing = false);
    });
    _ctrl ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
    _ctrl!.repeat(reverse: true);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_glowing) return widget.child;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced || _ctrl == null) {
      return Container(
        key: const ValueKey('highlight_pulse_active'),
        decoration: BoxDecoration(
          color: AppTheme.tint.withValues(alpha: 0.45),
          borderRadius: widget.borderRadius,
          border: Border.all(color: AppTheme.primary, width: 2),
        ),
        child: widget.child,
      );
    }
    return AnimatedBuilder(
      animation: _ctrl!,
      builder: (context, child) {
        final t = _ctrl!.value;
        return Container(
          key: const ValueKey('highlight_pulse_active'),
          decoration: BoxDecoration(
            color: AppTheme.tint.withValues(alpha: 0.18 + 0.35 * t),
            borderRadius: widget.borderRadius,
            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45 + 0.5 * t), width: 1.8),
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
