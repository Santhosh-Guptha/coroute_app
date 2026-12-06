import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/ui/design_kit.dart';
import '../../../../core/ui/ui_tokens.dart';
import '../../../../data/services/permission_revocation_safety_service.dart';

/// Clear, prominent, high-visibility permission warning banner for the cockpit.
///
/// Designed for motorcycle riders wearing thick gloves:
/// - 48 dp+ minimum touch target for direct action buttons.
/// - High-contrast OLED dark styling with glowing perimeter outline.
/// - Clearly distinguishes Essential permissions (Red/SOS glow) from Optional permissions (Amber glow).
/// - Displays affected feature title, why the permission is required, and a direct button
///   to open Android App Settings (`openAppSettings()`).
/// - Guaranteed trip safety: Active ride is NEVER terminated on permission revocation.
///
/// v3.62 QA (fix_portrait2.png): the full card is big and stayed on screen for the whole ride, and during another
/// rider's SOS it pushed the right-hand control column off the map. It is informational (never a safety action), so it
/// folds to a one-line pill (tap to open again; "Fix it" and X stay on the pill):
/// - [compact]: while a critical alert (my SOS, another rider's SOS / crash) is on screen;
/// - [autoCollapse] (cockpit): an optional permission's full card shows once per app run, for [fullFor], then the pill.
///   Essential ones (location) keep the full card unless a critical alert needs the room.
class CockpitPermissionWarningBanner extends StatefulWidget {
  final PermissionRevocationSafetyService? service;
  final EdgeInsetsGeometry? margin;

  /// v3.62 QA: a critical alert is on screen, show the one-line pill (unless the rider opened it).
  final bool compact;

  /// v3.62 QA: fold an optional warning to the pill after it was shown once (or after [fullFor]).
  final bool autoCollapse;

  /// v3.62 owner QA: a critical alert is open; when one opens, a card the rider had opened folds back to the pill.
  final bool alertOpen;

  const CockpitPermissionWarningBanner({
    super.key,
    this.service,
    this.margin,
    this.compact = false,
    this.autoCollapse = false,
    this.alertOpen = false,
  });

  /// How long an optional warning shows as the full card before it folds to the pill.
  static const Duration fullFor = Duration(minutes: 1);

  /// Optional warnings already shown as the full card in this app run (v3.62 QA: "shown once").
  static final Set<TripPermission> _shownFull = <TripPermission>{};

  /// Tests start from a fresh app run.
  @visibleForTesting
  static void resetShownForTest() => _shownFull.clear();

  @override
  State<CockpitPermissionWarningBanner> createState() => _CockpitPermissionWarningBannerState();
}

class _CockpitPermissionWarningBannerState extends State<CockpitPermissionWarningBanner> {
  /// The rider tapped the pill: the full card until they fold it (or [CockpitPermissionWarningBanner.fullFor]).
  bool _expanded = false;

  /// The permission whose first full showing is running now (it folds when [_timer] fires).
  TripPermission? _fullWindow;
  Timer? _timer;

  @override
  void didUpdateWidget(CockpitPermissionWarningBanner old) {
    super.didUpdateWidget(old);
    // v3.62 QA: a new critical alert folds the card again even if the rider had opened it.
    if (_expanded && ((widget.compact && !old.compact) || (widget.alertOpen && !old.alertOpen))) _expanded = false;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _foldLater() {
    _timer?.cancel();
    _timer = Timer(CockpitPermissionWarningBanner.fullFor, () {
      if (!mounted) return;
      setState(() {
        _fullWindow = null;
        _expanded = false;
      });
    });
  }

  void _expand() {
    setState(() => _expanded = true);
    if (widget.autoCollapse) _foldLater();
  }

  void _fold() {
    _timer?.cancel();
    setState(() {
      _expanded = false;
      _fullWindow = null;
    });
  }

  /// Pill or full card for [perm] now.
  bool _compactFor(TripPermission perm, bool isEssential) {
    if (_expanded) return false;
    if (widget.compact) return true;
    if (!widget.autoCollapse || isEssential) return false;
    if (_fullWindow == perm) return false;
    if (CockpitPermissionWarningBanner._shownFull.contains(perm)) return true;
    // First time in this app run: the full card, folding after [fullFor].
    CockpitPermissionWarningBanner._shownFull.add(perm);
    _fullWindow = perm;
    _foldLater();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    PermissionRevocationSafetyService? safety = widget.service;
    if (safety == null) {
      try {
        safety = Provider.of<PermissionRevocationSafetyService?>(context);
      } catch (_) {
        safety = null;
      }
    }

    if (safety == null) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: safety,
      builder: (context, _) {
        if (!safety!.hasActiveWarning) {
          return const SizedBox.shrink();
        }

        final perm = safety.primaryRevokedPermission;
        if (perm == null) {
          return const SizedBox.shrink();
        }

        final isEssential = PermissionRevocationSafetyService.isEssential(perm);
        final feature = PermissionRevocationSafetyService.affectedFeature(perm);
        final reason = PermissionRevocationSafetyService.reasonRequired(perm);

        // Styling based on essential vs optional distinction
        final borderColor = isEssential ? AppTheme.sos : AppTheme.hyperAmber;
        final badgeBg = isEssential
            ? AppTheme.sos.withValues(alpha: 0.20)
            : AppTheme.hyperAmber.withValues(alpha: 0.18);
        final badgeTextColor = isEssential ? AppTheme.sos : AppTheme.hyperAmber;

        // v3.60.0 review: plain words a rider can act on (was 'GPS REVOKED', 'OPTIONAL PERMISSION').
        final badgeText = isEssential
            ? (perm == TripPermission.locationService
                ? 'Location is off · turn it on'
                : 'No location access · allow it')
            : 'Some features off · allow access';

        final iconData = _getPermissionIcon(perm);

        final semanticLabel =
            'Permission Warning: $badgeText. Affected Feature: $feature. Reason: $reason';

        if (_compactFor(perm, isEssential)) {
          return _pill(safety, perm, isEssential: isEssential, feature: feature, badgeText: badgeText, icon: iconData, color: borderColor);
        }

        return Semantics(
          container: true,
          label: semanticLabel,
          child: Container(
            margin: widget.margin ?? const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s4),
            decoration: BoxDecoration(
              color: AppTheme.card.withValues(alpha: 0.98),
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: borderColor, width: 2.0),
              boxShadow: dsFloatingShadow(),
            ),
            child: Padding(
              padding: const EdgeInsets.all(Space.s12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header Row: Status Badge + Optional Dismiss
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Flexible: a long badge ellipsizes instead of overflowing on 360 dp phones.
                      Flexible(
                        child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: Space.s8, vertical: Space.s4),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(Radii.sm),
                          border: Border.all(color: borderColor.withValues(alpha: 0.6), width: 1.0),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(iconData, size: 14, color: badgeTextColor),
                            const SizedBox(width: Space.s4),
                            Flexible(
                              child: Text(
                                badgeText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.caption.copyWith(
                                  color: badgeTextColor,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                        ),
                      ),
                      // v3.62 QA: the rider opened the pill; one tap folds it back.
                      if (_expanded)
                        Semantics(
                          button: true,
                          label: 'Show less',
                          child: InkWell(
                            key: const Key('cockpit_permission_fold_button'),
                            onTap: _fold,
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(Icons.expand_less_rounded, size: 20, color: AppTheme.muted),
                            ),
                          ),
                        ),
                      if (!isEssential)
                        Semantics(
                          button: true,
                          label: 'Dismiss optional warning',
                          child: InkWell(
                            key: const Key('cockpit_permission_dismiss_button'),
                            onTap: () => safety!.dismissOptionalWarning(perm),
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: AppTheme.muted,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.s8),

                  // Feature Title
                  Text(
                    feature,
                    style: AppText.title.copyWith(
                      color: AppTheme.accentText,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.1,
                    ),
                  ),
                  const SizedBox(height: Space.s4),

                  // Explanation Reason Text
                  Text(
                    reason,
                    style: AppText.caption.copyWith(
                      color: AppTheme.muted,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),

                  // Safety Assurance Note
                  const SizedBox(height: Space.s4),
                  Row(
                    children: [
                      Icon(Icons.shield_rounded, size: 13, color: AppTheme.neonCyan),
                      const SizedBox(width: Space.s4),
                      Expanded(
                        child: Text(
                          'Trip remains active · Unaffected local safety features operational',
                          style: AppText.caption.copyWith(
                            color: AppTheme.neonCyan,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.s12),

                  // Action Buttons Row (Min 48dp height for thick gloves)
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton.icon(
                            key: const Key('cockpit_permission_settings_button'),
                            onPressed: () async {
                              final s = safety;
                              if (s != null) {
                                await s.openSettings();
                                // Never assume granted just because settings was opened;
                                // immediately re-check actual OS permission state.
                                await s.recheckPermissions();
                              }
                            },
                            icon: const Icon(Icons.settings_rounded, size: 18),
                            label: const Text(
                              'Fix it',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isEssential ? AppTheme.sos : AppTheme.hyperAmber,
                              foregroundColor: AppTheme.card,
                              elevation: 2,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(Radii.sm),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: Space.s12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.s8),
                      SizedBox(
                        height: 48,
                        child: OutlinedButton(
                          key: const Key('cockpit_permission_retry_button'),
                          onPressed: () async {
                            await safety!.recheckPermissions();
                          },
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: AppTheme.border, width: 1.5),
                            foregroundColor: AppTheme.accentText,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Radii.sm),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: Space.s16),
                          ),
                          child: const Text(
                            'RECHECK',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// v3.62 QA: the one-line pill: icon, "`<feature>` · Some features off" (tap to open the card), Fix it, and X for an
  /// optional permission. 48 dp tall for gloves.
  Widget _pill(PermissionRevocationSafetyService safety, TripPermission perm,
      {required bool isEssential, required String feature, required String badgeText, required IconData icon, required Color color}) {
    // v3.62 QA6: short words that fit ("Intercom mic off"); the long feature name stays in the card and for TalkBack.
    final line = isEssential ? badgeText : PermissionRevocationSafetyService.pillLabel(perm);
    return Semantics(
      container: true,
      label: 'Permission Warning: $line. $feature. Tap for details',
      child: Container(
        key: const Key('cockpit_permission_compact'),
        margin: widget.margin ?? const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s4),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: AppTheme.card.withValues(alpha: 0.98),
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: color, width: 2.0),
          boxShadow: dsFloatingShadow(),
        ),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                key: const Key('cockpit_permission_expand'),
                onTap: _expand,
                borderRadius: BorderRadius.circular(Radii.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  // v3.62 owner QA: on a small phone in landscape at x1.3 the pill keeps clear of SOS and the column, so
                  // the tap area can be narrow; then the chevron goes and the line shortens instead of overflowing.
                  child: LayoutBuilder(builder: (context, box) {
                    final narrow = box.maxWidth < 96;
                    return Padding(
                      padding: EdgeInsets.only(left: narrow ? Space.s8 : Space.s12, right: Space.s4),
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: color),
                          SizedBox(width: narrow ? Space.s4 : Space.s8),
                          Expanded(
                            child: Text(
                              line,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.caption.copyWith(color: AppTheme.text, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (!narrow) Icon(Icons.expand_more_rounded, size: 18, color: AppTheme.muted),
                        ],
                      ),
                    );
                  }),
                ),
              ),
            ),
            TextButton(
              key: const Key('cockpit_permission_settings_button'),
              onPressed: () async {
                await safety.openSettings();
                // Never assume granted just because settings was opened; re-check the real state.
                await safety.recheckPermissions();
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor: color,
                foregroundColor: AppTheme.card,
                padding: const EdgeInsets.symmetric(horizontal: Space.s12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
              ),
              child: const Text('Fix it', maxLines: 1, style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (!isEssential)
              IconButton(
                key: const Key('cockpit_permission_dismiss_button'),
                tooltip: 'Dismiss optional warning',
                onPressed: () => safety.dismissOptionalWarning(perm),
                icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.muted),
              )
            else
              const SizedBox(width: Space.s4),
          ],
        ),
      ),
    );
  }

  IconData _getPermissionIcon(TripPermission perm) {
    switch (perm) {
      case TripPermission.location:
        return Icons.location_off_rounded;
      case TripPermission.locationService:
        return Icons.gps_off_rounded;
      case TripPermission.locationAlways:
        return Icons.location_disabled_rounded;
      case TripPermission.microphone:
        return Icons.mic_off_rounded;
      case TripPermission.bluetooth:
        return Icons.bluetooth_disabled_rounded;
      case TripPermission.notification:
        return Icons.notifications_off_rounded;
    }
  }
}
