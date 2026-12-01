import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/safety_constants.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/network_models.dart';
import '../../data/models/network_wire.dart';
import '../../data/models/safety_wire.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/safety_native.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../../domain/safety/sos_receipt_note.dart';
import '../../domain/security/lock_screen_cockpit_policy.dart';
import '../ride/incident_banner.dart' show PositiveLine;
import '../ride/incident_sheet.dart' show HospitalLine, LiveLinkControls;
import '../ride/incident_view.dart' show etaWords, networkStateWords;
import 'sheet_coordinator.dart';

/// What the SOS sheet tells the rider about delivery.
enum SosSheetStatus { delivered, sending, waitingForSignal, unknown }

/// The SOS sheet, shown right after the rider pressed SOS.
///
/// * Says honestly whether the convoy has the SOS: delivered (the server echoed it),
///   sending, or waiting for signal (kept on the phone and sent on reconnect).
/// * Calls or texts the rider's emergency contact (with a map link to the position).
/// * Dials 112.
/// * Says whether nearby riders of other groups are being asked or one is coming (3.15).
/// * Shows the nearest hospital with Navigate and lets the rider share a live link (3.16).
/// * "Help reached me" or "False alarm" closes the rider's own SOS from any screen.
class EmergencySosSheet extends StatelessWidget {
  final double lat;
  final double lng;
  final String? alertId;
  final VoidCallback? onResolved;

  const EmergencySosSheet({
    super.key,
    required this.lat,
    required this.lng,
    this.alertId,
    this.onResolved,
  });

  static bool _isShowing = false;

  /// True while the SOS sheet is open (its dialogs and calls work over the locked cockpit).
  static bool get isShowing => _isShowing;

  static Future<void> show(
    BuildContext context, {
    required double lat,
    required double lng,
    String? alertId,
    VoidCallback? onResolved,
    bool overLockScreen = false,
  }) async {
    if (_isShowing) return;
    _isShowing = true;
    if (overLockScreen) {
      SafetyNative.alarmWindow(true).ignore();
    }
    try {
      // No haptic here: the SOS button already gave one when the hold completed.
      await showAppSheet<void>(
        context,
        routeSettings: const RouteSettings(name: LockScreenCockpitPolicy.routeEmergencySos),
        isScrollControlled: true,
        builder: (ctx) => SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: EmergencySosSheet(
            lat: lat,
            lng: lng,
            alertId: alertId,
            onResolved: onResolved,
          ),
        ),
      );
    } finally {
      _isShowing = false;
      if (overLockScreen) {
        final keepForCrash = SafetyService.hasInstance && SafetyService.instance.alarm != null;
        if (!keepForCrash) SafetyNative.alarmWindow(false).ignore();
      }
    }
  }

  /// Asks before the rider's own SOS is turned off ("Help reached me" or
  /// "False alarm"). True only on [confirmLabel].
  ///
  /// Protected: a tap outside does NOT close it (an accidental tap must
  /// never decide an SOS step); only "Keep SOS Active" or [confirmLabel] do.
  /// Back closes it like any dialog and keeps the SOS on.
  static Future<bool> confirmTurnOff(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final ok = await showProtectedDialog<bool>(
      context,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: AlertDialog(
            backgroundColor: AppTheme.card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () {
                  if (ctx.mounted) Navigator.pop(ctx, false);
                },
                child: const Text('Keep SOS Active'),
              ),
              FilledButton(
                onPressed: () {
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: Text(confirmLabel),
              ),
            ],
          ),
        ),
      ),
    );
    return ok == true;
  }

  /// Delivery state from what the phone knows (pure, for tests).
  static SosSheetStatus statusFor({required bool hasService, required bool pending, required bool online, required bool hasOpenAlert}) {
    if (!hasService) return SosSheetStatus.unknown;
    if (pending) return online ? SosSheetStatus.sending : SosSheetStatus.waitingForSignal;
    return hasOpenAlert ? SosSheetStatus.delivered : SosSheetStatus.unknown;
  }

  /// v3.57.4: who has my open SOS ("Alarm reached 2 of 4 riders", or after 45 s with nobody: call 112).
  /// Null when the gateway does not count receipts, I ride alone, or I have no confirmed SOS.
  static SosReceiptNote? receiptNoteOf(ConvoyService? s, {int? nowMs}) {
    if (s == null || !s.sosReceiptsSupported) return null;
    final c = s.activeConvoy;
    final id = s.myOpenSosAlertId;
    if (c == null || id == null || s.pendingSos != null) return null;
    final me = s.myUserId;
    var raisedAt = 0;
    var responders = 0;
    for (final a in c.activeAlerts) {
      if (a.alertId == id) {
        raisedAt = a.timestamp;
        responders = a.responders.length;
      }
    }
    final since = s.mySosDeliveredAt > 0 ? s.mySosDeliveredAt : raisedAt;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final by = s.sosSeenBy(id);
    return SosReceiptNote.of(
      supported: true,
      others: c.riders.keys.where((u) => u != me).length,
      seen: by?.$1,
      total: by?.$2,
      responders: responders,
      sinceDeliveredMs: since > 0 ? now - since : 0,
    );
  }

  /// [solo]: a solo ride (Community host) has no group, so the words speak of "your SOS" only.
  static (String, String) textFor(SosSheetStatus status, {bool solo = false}) {
    switch (status) {
      case SosSheetStatus.delivered:
        return solo
            ? ('SOS sent', 'CoRoute has your SOS and where you are. You can also call or text your contact.')
            : ('SOS sent to your group', 'Your group can see where you are. You can also call or text your contact.');
      case SosSheetStatus.sending:
        return (solo ? 'Sending your SOS...' : 'Sending your SOS to your group...', 'Keep the app open. You can also call or text your emergency contact below.');
      case SosSheetStatus.waitingForSignal:
        return (
          'No signal. SOS not sent yet',
          'Your SOS will be sent as soon as the phone is back online. Call or text your emergency contact below.',
        );
      case SosSheetStatus.unknown:
        return ('Emergency help', 'Call or text your emergency contact, or dial 112.');
    }
  }

  /// What the safety network does for my open SOS: (text, positive), or (null, false).
  static (String?, bool) networkLineOf(ConvoyService? s) {
    final c = s?.activeConvoy;
    final id = s?.myOpenSosAlertId;
    if (c == null || id == null) return (null, false);
    for (final a in c.activeAlerts) {
      if (a.alertId != id) continue;
      final net = a.network;
      if (net == null) return (null, false);
      final r = net.activeResponder;
      if (r != null) {
        if (r.status == ResponderStatus.arrived) return ('A nearby rider has reached you', true);
        final eta = etaWords(r.etaS);
        return (eta == null ? 'A nearby rider is responding' : 'A nearby rider is responding, $eta', true);
      }
      return (networkStateWords(net.state), false);
    }
    return (null, false);
  }

  /// The nearest hospital the gateway found for my open SOS, or null.
  static NearbyPlace? hospitalOf(ConvoyService? s) {
    final c = s?.activeConvoy;
    final id = s?.myOpenSosAlertId;
    if (c == null || id == null) return null;
    for (final a in c.activeAlerts) {
      if (a.alertId == id) return a.nearestHospital;
    }
    return null;
  }

  void _close(BuildContext context, ConvoyService? convoyService, ResolveReason reason) {
    // Resolves this rider's own open SOS on the server (also when the sheet was
    // opened without an alert id) and drops one that is still waiting to be sent.
    if (convoyService != null) {
      final known = alertId;
      if (known != null && known != convoyService.myOpenSosAlertId) convoyService.resolveSosAlert(known, reason: reason);
      convoyService.cancelMySos(reason: reason);
    }
    // An offline solo ride's SOS lives on the phone only (3.54).
    Provider.of<SafetyService?>(context, listen: false)?.resolveOfflineSoloSos();
    onResolved?.call();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (context.mounted) Navigator.pop(context);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(SnackBar(
      content: Text(reason == ResolveReason.falseAlarm ? 'SOS cancelled. Your group sees it was a false alarm.' : 'SOS closed. Your group sees help reached you.'),
    ));
  }

  /// Indian nationwide emergency numbers supported for offline/zero-signal dialing.
  static const List<String> indianEmergencyNumbers = SafetyConstants.emergencyNumbers;

  /// Generates a standardized Google Maps location pin link.
  static String formatMapsLink(double lat, double lng) => AppConstants.mapsLink(lat, lng);

  /// Constructs a tel: URI for direct phone dialing.
  static Uri buildEmergencyCallUri(String phone) {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    return Uri.parse('tel:$clean');
  }

  /// Constructs a zero-permission sms: URI intent with pre-filled distress location message.
  static Uri buildEmergencySmsUri(String phone, double lat, double lng) {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final mapsLink = formatMapsLink(lat, lng);
    final body = 'Emergency. I need help. My location: $mapsLink';
    return Uri(
      scheme: 'sms',
      path: clean,
      queryParameters: {'body': body},
    );
  }

  Future<void> _makeCall(BuildContext context, String phone) async {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (clean.isEmpty) return;
    final uri = buildEmergencyCallUri(clean);
    if (await canLaunchUrl(uri)) {
      // 3.56 (round 6) lock-screen call rule: this sheet IS the rider's own emergency (it opens over
      // the lock screen as a safety flow), so its calls (112 / 108 / 100 and the rider's own emergency
      // contact) are never held back by the locked cockpit. Other "Call" buttons go through
      // callFromCockpit (LockScreenCockpitPolicy.callNeedsUnlock).
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot initiate phone call to $clean')),
      );
    }
  }

  Future<void> _sendSms(BuildContext context, String phone, double lat, double lng) async {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = buildEmergencySmsUri(clean, lat, lng);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot compose SMS to $clean')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService?>();
    final convoyService = Provider.of<ConvoyService?>(context, listen: false);
    // Rebuilds only when the delivery state changes (not on every position update).
    final (hasService, pending, online, openAlertId) = context.select<ConvoyService?, (bool, bool, bool, String?)>(
      (s) => (s != null, s?.pendingSos != null, s?.isOnline ?? false, s?.myOpenSosAlertId),
    );
    final status = statusFor(hasService: hasService, pending: pending, online: online, hasOpenAlert: openAlertId != null || alertId != null);
    final soloRide = context.select<ConvoyService?, bool>((s) => s?.activeConvoy?.isSoloRide ?? false);
    final (title, subtitle) = textFor(status, solo: soloRide);
    final emergencyPhone = auth?.emergencyContact?.trim() ?? '';
    final emergencyName = auth?.emergencyContactName?.trim() ?? '';
    final hasEmergencyContact = emergencyPhone.isNotEmpty;
    final mapsUrl = formatMapsLink(lat, lng);
    // Emergency texts (opt-in): status line, and "Text the group now" while the SOS is not delivered.
    final smsOn = context.select<SettingsService?, bool>((s) => s?.smsFallback ?? false);
    final (smsStatus, smsAvailable, contactLine) = context.select<SafetyService?, (SmsFallbackStatus?, bool, String)>(
      (s) => (s?.smsStatus, s?.smsAvailable ?? false, s?.contactTextsLine ?? ''),
    );
    // 3.57: the automatic texts to the emergency contacts first, then the group fallback round.
    final smsLine = [contactLine, smsStatus?.text ?? ''].where((t) => t.isNotEmpty).join(' ');
    // 3.54: an offline solo ride's SOS has no group; the button opens the text to the emergency contact.
    final soloSos = context.select<SafetyService?, bool>((s) => s?.offlineSoloSos != null);
    // v3.64 C12: no ride (Home, a planned trip not started yet): one tap texts the emergency contact(s)
    // from this phone (10 s grace, retried until sent). Inside a ride the SOS goes to the group as before.
    final inRide = context.select<ConvoyService?, bool>((s) => s?.activeConvoy != null || s?.pendingSos != null);
    final canSendNoRide = !inRide && !soloSos && hasEmergencyContact;
    final showSmsButton = (smsOn && pending && status != SosSheetStatus.delivered) || soloSos;
    final (netLine, netPositive) = context.select<ConvoyService?, (String?, bool)>(networkLineOf);
    // v3.57.4: how many riders' phones confirmed the alarm (text and urgency only, so it rebuilds when they change).
    final (receiptText, receiptUrgent) = context.select<ConvoyService?, (String?, bool)>((s) {
      final n = receiptNoteOf(s);
      return (n?.text, n?.urgent ?? false);
    });
    // 3.16: the nearest hospital of my open alert, and the live link for it (3.16 gateway only).
    final hospital = context.select<ConvoyService?, NearbyPlace?>(hospitalOf);
    final ride316 = context.select<ConvoyService?, bool>((s) => s?.supports(ProtocolFeatures.ride316) ?? false);
    final linkId = ride316 ? (alertId ?? openAlertId) : null;

    final headerBg = status == SosSheetStatus.delivered
        ? AppTheme.tint
        : status == SosSheetStatus.waitingForSignal
            ? AppTheme.warnTint
            : AppTheme.card;
    final headerBorder = status == SosSheetStatus.delivered
        ? AppTheme.accentText
        : status == SosSheetStatus.waitingForSignal
            ? AppTheme.warnBorder
            : AppTheme.sos;
    final headerIconBg = status == SosSheetStatus.delivered
        ? AppTheme.brand
        : status == SosSheetStatus.waitingForSignal
            ? AppTheme.warnText
            : AppTheme.sos;
    final headerText = status == SosSheetStatus.delivered
        ? AppTheme.accentText
        : status == SosSheetStatus.waitingForSignal
            ? AppTheme.warnText
            : AppTheme.sos;

    ButtonStyle dial({required Color color, double height = 56, double fontSize = 14}) => OutlinedButton.styleFrom(
          foregroundColor: color,
          backgroundColor: AppTheme.card,
          side: BorderSide(color: color.withValues(alpha: 0.7), width: 2),
          minimumSize: Size.fromHeight(height),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: TextStyle(fontFamily: AppTheme.fontFamily, fontWeight: FontWeight.w800, fontSize: fontSize),
        );

    return SingleChildScrollView(
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Banner
            Semantics(
              liveRegion: true,
              container: true,
              child: DsCard(
                color: headerBg,
                borderColor: headerBorder,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: headerIconBg),
                      child: Icon(
                        status == SosSheetStatus.delivered
                            ? Icons.check_rounded
                            : (status == SosSheetStatus.waitingForSignal ? Icons.signal_cellular_off_rounded : Icons.warning_amber_rounded),
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: AppText.title.copyWith(color: headerText),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: AppText.label.copyWith(color: AppTheme.text2),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (receiptText != null && status == SosSheetStatus.delivered) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(receiptUrgent ? Icons.warning_amber_rounded : Icons.notifications_active_outlined,
                        size: 18, color: receiptUrgent ? StatusColors.critical : AppTheme.text2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        receiptText,
                        key: const Key('sos_receipt_note'),
                        style: AppText.label.copyWith(
                          color: receiptUrgent ? StatusColors.critical : AppTheme.text2,
                          fontWeight: receiptUrgent ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (canSendNoRide) ...[
              SizedBox(
                height: 64,
                child: FilledButton.icon(
                  key: const Key('sos_send_contact_no_ride'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.sos,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: TextStyle(fontFamily: AppTheme.fontFamily, fontWeight: FontWeight.w800, fontSize: 17),
                  ),
                  onPressed: () {
                    HapticFeedback.heavyImpact();
                    Provider.of<SafetyService?>(context, listen: false)?.triggerManualSos(fallbackLat: lat, fallbackLng: lng);
                  },
                  icon: const Icon(Icons.sms_rounded),
                  label: Text(emergencyName.isNotEmpty ? 'Send SOS to $emergencyName' : 'Send SOS to my emergency contact',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              const SizedBox(height: 6),
              Text('Texts your location from this phone in 10 seconds. Tap False alarm below to stop it.',
                  style: AppText.label.copyWith(color: AppTheme.text2)),
              const SizedBox(height: Space.s12),
            ],
            if (netLine != null) ...[
              if (netPositive)
                PositiveLine(text: netLine)
              else
                Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(Icons.person_search_outlined, size: 20, color: AppTheme.accentText),
                      const SizedBox(width: Space.s8),
                      Expanded(child: Text(netLine, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body)),
                    ],
                  ),
                ),
              const SizedBox(height: Space.s12),
            ],
            if (hospital != null) ...[
              HospitalLine(place: hospital),
              const SizedBox(height: Space.s8),
            ],

            // Location Box
            Container(
              padding: const EdgeInsets.only(left: Space.s12, right: Space.s4),
              decoration: BoxDecoration(
                color: AppTheme.soft,
                borderRadius: Radii.mdAll,
                border: Border.all(color: AppTheme.border, width: 2),
              ),
              child: Row(
                children: [
                  Icon(Icons.my_location_rounded, color: AppTheme.accentText, size: 20),
                  const SizedBox(width: Space.s8),
                  Expanded(
                    child: Text(
                      'Position: ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(color: AppTheme.text2, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppTheme.accentText),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: mapsUrl));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).clearSnackBars();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Map link copied.')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy link', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (linkId != null) ...[
              LiveLinkControls(alertId: linkId),
              const SizedBox(height: Space.s12),
            ],

            if (smsLine.isNotEmpty) ...[
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.sms_outlined, size: 20, color: AppTheme.accentText),
                    const SizedBox(width: Space.s8),
                    Expanded(
                      child: Text(
                        smsLine,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.label.copyWith(color: AppTheme.text2),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.s12),
            ],
            if (showSmsButton) ...[
              DsButton(
                label: soloSos ? 'Text my emergency contact' : 'Text the group now',
                icon: Icons.sms_outlined,
                tone: DsButtonTone.outline,
                fontSize: 15,
                onPressed: smsAvailable ? () => Provider.of<SafetyService?>(context, listen: false)?.sendSmsNow() : null,
              ),
              const SizedBox(height: 10),
            ],

            // Action 1: Call Emergency Contact
            if (hasEmergencyContact) ...[
              DsButton(
                label: 'Call ${emergencyName.isNotEmpty ? emergencyName : "emergency contact"} ($emergencyPhone)',
                icon: Icons.phone_in_talk_rounded,
                fontSize: 15,
                onPressed: () => _makeCall(context, emergencyPhone),
              ),
              const SizedBox(height: 10),

              // Action 2: Send SMS with Maps link
              DsButton(
                label: 'Text my location to $emergencyPhone',
                icon: Icons.sms_outlined,
                tone: DsButtonTone.outline,
                fontSize: 15,
                onPressed: () => _sendSms(context, emergencyPhone, lat, lng),
              ),
              const SizedBox(height: 10),
            ],

            // Action 3: Dial 112 National Emergency, 108 Ambulance, 100 Police
            DsButton(
              label: 'Dial 112 (emergency services)',
              icon: Icons.local_hospital_outlined,
              tone: DsButtonTone.sos,
              fontSize: 15,
              onPressed: () => _makeCall(context, SafetyConstants.emergencyNumber),
            ),
            const SizedBox(height: 10),
            // v3.63: side by side only when both labels fit; stacked with big text or on narrow phones (FitRow).
            FitRow(
              gap: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _makeCall(context, SafetyConstants.ambulanceNumber),
                  icon: const Icon(Icons.local_hospital_outlined, size: 18),
                  label: const Text('Dial 108 (Ambulance)', maxLines: 2, textAlign: TextAlign.center),
                  style: dial(color: AppTheme.sos, height: 52, fontSize: 14).copyWith(minimumSize: const WidgetStatePropertyAll(Size(0, 52))),
                ),
                OutlinedButton.icon(
                  onPressed: () => _makeCall(context, SafetyConstants.policeNumber),
                  icon: const Icon(Icons.local_police_outlined, size: 18),
                  label: const Text('Dial 100 (Police)', maxLines: 2, textAlign: TextAlign.center),
                  style: dial(color: AppTheme.sos, height: 52, fontSize: 14).copyWith(minimumSize: const WidgetStatePropertyAll(Size(0, 52))),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _makeCall(context, SafetyConstants.highwayHelpline),
              icon: const Icon(Icons.emergency_outlined, size: 18),
              label: const Text('Dial 1033 (NHAI Highway Helpline)', maxLines: 2, textAlign: TextAlign.center),
              style: dial(color: AppTheme.warnText, height: 48, fontSize: 14),
            ),
            const SizedBox(height: 18),

            // Close my SOS: help reached me, or it was a false alarm. Then "Keep it on".
            DsButton(
              label: L10n.t('sos.ok'),
              icon: Icons.verified_user_outlined,
              onPressed: () async {
                final ok = await confirmTurnOff(
                  context,
                  title: 'Cancel SOS?',
                  message: 'Has help reached you? Your SOS will turn off.',
                  confirmLabel: 'Confirm Cancel',
                );
                if (ok && context.mounted) {
                  _close(context, convoyService, ResolveReason.resolved);
                }
              },
            ),
            const SizedBox(height: 10),
            DsButton(
              label: L10n.t('sos.false'),
              icon: Icons.do_not_disturb_on_outlined,
              tone: DsButtonTone.outline,
              onPressed: () async {
                final ok = await confirmTurnOff(
                  context,
                  title: 'Cancel as False Alarm?',
                  message: 'Was this SOS a mistake and you are safe?',
                  confirmLabel: 'Confirm False Alarm',
                );
                if (ok && context.mounted) {
                  _close(context, convoyService, ResolveReason.falseAlarm);
                }
              },
            ),
            const SizedBox(height: Space.s4),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppTheme.accentText),
              onPressed: () {
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Keep it on', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
    );
  }
}
