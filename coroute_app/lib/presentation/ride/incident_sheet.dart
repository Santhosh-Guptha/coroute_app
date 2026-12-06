import '../rescue/find_rider_button.dart'; // Round 10 rescue finder
import '../rescue/rescue_beacon_panel.dart'; // Round 10 rescue beacon
import '../offline_link/offline_link_widgets.dart'; // v3.62 "Allow nearby devices" action
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/emergency_nav_constants.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/models/medical_info.dart';
import '../../data/models/network_models.dart';
import '../../data/models/network_wire.dart';
import '../../data/models/outbox_item.dart';
import '../../data/models/rider_model.dart';
import '../../data/models/safety_wire.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/timeline_service.dart';
import '../../domain/notify/relation.dart';
import '../../domain/notify/status_text.dart';
import '../../domain/safety/calm_alert_policy.dart';
import '../../domain/tracking/geo_math.dart';
import '../alerts/alert_tiers.dart';
import '../safety/safety_card_sheet.dart';
import 'emergency_guidance.dart';
import 'incident_banner.dart';
import 'incident_view.dart';
import 'navigate_to.dart';

bool _isIncidentSheetShowing = false;

/// Opens the incident sheet for [subjectUserId] (and [alertId] for an SOS or
/// crash): where they are, my distance and ETA, the nearest member, nearby
/// assistance from other groups, Navigate (in the app), Call, "I'm going" /
/// "I'm with them", who is already helping, medical info while the alert is
/// open, "Open in Google Maps" and "Mark as handled". For my own SOS it
/// offers "Help reached me" / "False alarm"; for an automatic check "I'm OK".
Future<void> showIncidentSheet(
  BuildContext context, {
  required String convoyId,
  required String subjectUserId,
  String? alertId,
}) async {
  if (_isIncidentSheetShowing) return;
  _isIncidentSheetShowing = true;
  try {
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (_) => SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: IncidentSheetBody(convoyId: convoyId, subjectUserId: subjectUserId, alertId: alertId),
      ),
    );
  } finally {
    _isIncidentSheetShowing = false;
  }
}

/// The body of the incident sheet. Follows live changes (responders, the
/// alert closing) through ConvoyService and TimelineService. 3.16: the
/// nearest hospital line with Navigate, the safety card, and for the lead
/// the live emergency link. Texts follow the rider's language.
class IncidentSheetBody extends StatelessWidget {
  final String convoyId;
  final String subjectUserId;
  final String? alertId;

  /// For "x min ago" in tests; defaults to now.
  final int? nowMs;

  const IncidentSheetBody({super.key, required this.convoyId, required this.subjectUserId, this.alertId, this.nowMs});

  static Future<void> _dial(BuildContext context, String phone) => dialNumber(context, phone);

  /// v3.62: the line shown after "Mark as handled" (pure, for tests). Null when nothing needs saying.
  static String? handledNote(CloseSosOutcome outcome, String riderName) {
    final first = _first(riderName);
    return switch (outcome) {
      CloseSosOutcome.vetoStarted => 'Closing in about 10 s unless $first keeps the SOS open.',
      CloseSosOutcome.failed => 'Could not close the SOS. Check your signal and try again.',
      CloseSosOutcome.stillOpen => 'Your OK was counted. The SOS stays open until $first or a second rider confirms.',
      _ => null,
    };
  }

  /// v3.62 part D (item 30): the Lead's note on an SOS from a rider with frequent false alarms (pure, for tests).
  static String falseAlarmNote(String riderName, int count) =>
      'Frequent false alarms: ${_first(riderName)} cancelled $count SOS in the last 24 hours. Treat this one as real until you know they are OK.';

  // v3.62 QA6: "Navigate to QA" / "Call QA" / "unless QA keeps the SOS open" for "QA Rookie": the first word only.
  // Now the short safety name ("QA R.", "K. Srinivas" -> "Srinivas", never a surname), "the rider" when empty.
  static String _first(String name) {
    final n = StatusText.safetyName(name);
    return n.isEmpty ? 'the rider' : n;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: L10n.changes,
      builder: (context, _, _) => _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final service = context.watch<ConvoyService>();
    final timeline = context.watch<TimelineService?>();
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final convoy = service.allConvoys[convoyId];
    final myId = service.myUserId ?? '';
    final incidents = convoy == null ? const <IncidentView>[] : incidentsFor(convoy, timeline, myId, now);
    IncidentView? incident;
    for (final i in incidents) {
      final hit = alertId != null ? i.alertId == alertId : i.subjectUserId == subjectUserId;
      if (hit) {
        incident = i;
        break;
      }
    }
    final RiderModel? rider = convoy?.riders[subjectUserId];
    final inc = incident;
    if (inc == null) return _closed(context, rider);

    final me = convoy?.riders[myId];
    final viewer = alertViewerFor(convoy, myId);
    final isLead = viewer?.isLead ?? false;
    final ago = inc.startedAt > 0 ? formatAgo(Duration(milliseconds: (now - inc.startedAt).clamp(0, 1 << 40).toInt())) : null;
    final where = incidentDistanceText(inc, myLat: me?.lat, myLng: me?.lng);
    final phone = rider?.phone.trim() ?? '';
    final contact = rider?.emergencyContact.trim() ?? '';
    final id = inc.alertId;
    final canRespond = inc.isAlert && !inc.isMe && id != null && service.supports(ProtocolFeatures.respond);

    final emergency = inc.isAlert && !inc.isMe;
    final relation = emergency ? incidentRelationText(inc, myLat: me?.lat, myLng: me?.lng, route: convoy?.routeLine ?? const []) : null;
    final updated = (inc.isAlert && inc.positionAt > 0) ? Relation.lastUpdate(inc.positionAt, now) : null;
    final header = emergency
        ? _Header(
            incident: inc,
            title: L10n.t('incident.emergency'),
            // A report already names the reporter in its summary.
            what: [
              inc.summary,
              if (inc.auto && !inc.isReport) L10n.t('incident.automatic'),
              if (!inc.isReport && inc.reportedByName.trim().isNotEmpty) L10n.t('incident.reportedBy', {'name': inc.reporterName}),
            ].join('. '),
            where: relation ?? where,
            updated: updated,
          )
        : _Header(incident: inc, what: ago == null ? inc.what : '${inc.what}, $ago', where: where, updated: updated);
    final hospital = inc.isAlert ? inc.nearestHospital : null;
    // Live link (3.16): an open SOS or crash alert on a 3.16 gateway.
    final linkId = (inc.isAlert && service.supports(ProtocolFeatures.ride316)) ? id : null;

    if (inc.isMe) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: Space.s16),
          if (inc.isAlert) ...[
            NetworkStatusLines(incident: inc, forMe: true),
            if (hospital != null) HospitalLine(place: hospital),
            _Responders(responders: inc.responders, now: now, forMe: true),
            if (linkId != null) ...[const SizedBox(height: Space.s12), LiveLinkControls(alertId: linkId)],
            const SizedBox(height: Space.s16),
            const RescueBeaconPanel(), // Round 10 rescue beacon: status / "Still able to respond?" / start by hand
            _BigButton(
              icon: Icons.check_circle_outline_rounded,
              label: L10n.t('sos.ok'),
              onPressed: () {
                service.cancelMySos(reason: ResolveReason.resolved);
                Navigator.of(context).maybePop();
              },
            ),
            const SizedBox(height: Space.s8),
            _BigButton(
              icon: Icons.do_not_disturb_on_rounded,
              label: L10n.t('sos.false'),
              outlined: true,
              onPressed: () {
                service.cancelMySos(reason: ResolveReason.falseAlarm);
                Navigator.of(context).maybePop();
              },
            ),
          ] else ...[
            Text(
              inc.kind == IncidentKind.noReply
                  ? "Your lead was told you did not answer. Tap I'm OK so they know you are fine."
                  : "You stopped suddenly, so your group was asked to check on you. Tap I'm OK if you are fine.",
              style: AppText.body,
            ),
            const SizedBox(height: Space.s16),
            _BigButton(
              icon: Icons.check_circle_outline_rounded,
              label: L10n.t('incident.imOk'),
              onPressed: () {
                final ok = service.sendCheckIn(CheckInResult.ok);
                if (ok) {
                  Navigator.of(context).maybePop();
                } else if (context.mounted) {
                  ScaffoldMessenger.of(context).clearSnackBars();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Could not tell the group right now. Riding on also closes this alert.')),
                  );
                }
              },
            ),
          ],
        ],
      );
    }

    final respond = canRespond ? _RespondButtons(service: service, alertId: id) : null;
    final responders = inc.isAlert ? _Responders(responders: inc.responders, now: now) : null;
    final medical = inc.isAlert ? inc.medical : null;

    Future<void> openMaps() async {
      final ok = await navigateTo(inc.lat, inc.lng, label: inc.who);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No map app found on this phone.')));
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        // v3.62 part D (item 30): a small note for the Lead only. It never changes how the SOS looks, sounds or works.
        if (emergency && isLead && inc.frequentFalseAlarms > 0) ...[
          const SizedBox(height: Space.s8),
          Text(falseAlarmNote(inc.who, inc.frequentFalseAlarms), key: const Key('incident_false_alarm_note'), style: AppText.caption),
        ],
        const SizedBox(height: Space.s16),
        if (emergency) ...[
          _DistanceEta(incident: inc, myLat: me?.lat, myLng: me?.lng, relation: relation, myUserId: myId),
          NetworkStatusLines(incident: inc, myUserId: myId),
          if (hospital != null) HospitalLine(place: hospital),
          const SizedBox(height: Space.s8),
        ],
        if (inc.hasPosition)
          _BigButton(
            icon: Icons.navigation_outlined,
            label: emergency ? L10n.t('incident.navigateTo', {'name': _first(inc.who)}) : L10n.t('incident.navigate'),
            onPressed: emergency
                ? () => navigateToEmergency(
                      context,
                      NavTarget(kind: NavTargetKind.groupEmergency, ref: id ?? inc.subjectUserId, label: _first(inc.who)),
                      inc.lat,
                      inc.lng,
                    )
                : openMaps,
          ),
        if (emergency && id != null) FindRiderButton(alertId: id), // Round 10 rescue finder
        if (emergency) const AllowNearbyDevicesAction(), // v3.62: asked only on this tap, never on SOS arrival
        if (phone.isNotEmpty) ...[
          const SizedBox(height: Space.s8),
          _BigButton(icon: Icons.call_outlined, label: L10n.t('incident.call', {'name': _first(inc.who)}), outlined: true, onPressed: () => _dial(context, phone)),
        ],
        // The lead sees who is already helping first; everyone else first says if they go.
        if (isLead && responders != null) ...[const SizedBox(height: Space.s24), responders],
        if (respond != null) ...[const SizedBox(height: Space.s24), respond],
        if (!isLead && responders != null) ...[const SizedBox(height: Space.s24), responders],
        if (medical != null) ...[
          const SizedBox(height: Space.s24),
          MedicalCard(info: medical),
          const SizedBox(height: Space.s8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => SafetyCardSheet.show(
              context,
              // v3.62 QA6: the Medical ID card keeps the full name (it is shown to a doctor / paramedic); `who` is
              // now the short safety name used in alert texts.
              name: inc.subjectName.trim().isEmpty ? inc.who : inc.subjectName.trim(),
              medical: medical,
              contactName: rider?.emergencyContactName ?? '',
              contactPhone: contact,
            ),
            icon: const Icon(Icons.medical_information_outlined),
            label: Text(L10n.t('incident.card'), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
        if (inc.isAlert && contact.isNotEmpty) ...[
          const SizedBox(height: Space.s16),
          _BigButton(
            icon: Icons.emergency_outlined,
            label: L10n.t('incident.callContact'),
            outlined: true,
            onPressed: () => _dial(context, contact),
          ),
        ],
        // The lead can share a live link to the rider's position (3.16, item 17).
        if (isLead && linkId != null) ...[const SizedBox(height: Space.s16), LiveLinkControls(alertId: linkId)],
        if (emergency && inc.hasPosition) ...[
          const SizedBox(height: Space.s8),
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppTheme.text),
            onPressed: openMaps,
            icon: const Icon(Icons.map_outlined),
            label: const Text('Open in Google Maps', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
        if (inc.isAlert && id != null) ...[
          const SizedBox(height: Space.s8),
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppTheme.text),
            onPressed: () async {
              final outcome = await service.closeRemoteSos(id);
              if (!context.mounted) return;
              if (outcome == CloseSosOutcome.guardedNeedsPresence) {
                // v3.62 audit: the 403 already set ConvoyService.guardedClosePrompt. The sheet is opened from that
                // prompt through GuardedCloseSheet.show, which opens at most one (the cockpit listener reacts to the
                // same prompt; two sheets used to stack). Opened here too only for when no cockpit is mounted.
                final prompt = service.guardedClosePrompt;
                if (prompt == null || prompt.alertId != id || GuardedCloseSheet.isShowing) return;
                await GuardedCloseSheet.show(
                  context,
                  alertId: prompt.alertId,
                  riderName: prompt.riderName,
                  withThemName: prompt.withThemName,
                );
                if (service.guardedClosePrompt?.alertId == id) service.dismissGuardedClose();
                return;
              }
              // v3.62 QA: say what happened instead of closing the sheet silently (the SOS used to stay open
              // with no word, and "End ride" stayed blocked).
              final note = handledNote(outcome, inc.who);
              if (note != null) {
                final messenger = ScaffoldMessenger.maybeOf(context);
                messenger?.clearSnackBars();
                messenger?.showSnackBar(SnackBar(content: Text(note)));
              }
              if (outcome == CloseSosOutcome.failed) return; // keep the sheet so the rider can try again
              Navigator.of(context).maybePop();
            },
            icon: const Icon(Icons.task_alt_rounded),
            label: Text(L10n.t('incident.handled'), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ],
    );
  }

  Widget _closed(BuildContext context, RiderModel? rider) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppTheme.tint, shape: BoxShape.circle),
            child: Icon(Icons.check_circle_outline_rounded, size: 32, color: AppTheme.accentText),
          ),
          const SizedBox(height: Space.s12),
          Text(L10n.t('incident.closed'), textAlign: TextAlign.center, style: AppText.title.copyWith(fontSize: 18)),
          const SizedBox(height: Space.s4),
          Text(
            rider == null ? 'The rider is no longer in the ride.' : '${StatusText.safetyNameOr(rider.name, 'The rider')} is not in an open alert any more.',
            textAlign: TextAlign.center,
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
          const SizedBox(height: 20),
          DsButton(
            label: 'Close',
            tone: DsButtonTone.outline,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

//// Rule 7 (GuardedClose): shown when a rider >100 m away tries to close someone else's SOS
/// (server answered 403 CLOSE_NEEDS_PRESENCE).
///
/// v3.62 audit: only one is ever on screen. The cockpit listener (on [ConvoyService.guardedClosePrompt]) and the
/// incident sheet's "Mark as handled" both reach it through [show], which does nothing while one is open (two used
/// to stack). "I confirmed it in person" records my "I'm with them" answer on the gateway, then tries the close
/// again ([ConvoyService.confirmInPersonAndClose]); a refusal is said in the sheet, it never closes silently.
class GuardedCloseSheet extends StatefulWidget {
  final String alertId;
  final String riderName;
  final String? withThemName;

  const GuardedCloseSheet({
    super.key,
    required this.alertId,
    required this.riderName,
    this.withThemName,
  });

  // Counted from the sheet's own State (initState / dispose), not from the show() future: if the navigator under
  // the sheet is torn down, that future never completes, and a flag cleared only there would block every later
  // sheet. `_opening` covers the frame between the push and the sheet being built.
  static int _mounted = 0;
  static bool _opening = false;

  /// True while a GuardedClose sheet is open (the cockpit listener checks it before opening one).
  static bool get isShowing => _mounted > 0 || _opening;

  /// Opens the sheet unless one is already open (then completes at once).
  static Future<void> show(
    BuildContext context, {
    required String alertId,
    required String riderName,
    String? withThemName,
  }) async {
    if (isShowing) return;
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppTheme.card,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => GuardedCloseSheet(
          alertId: alertId,
          riderName: riderName,
          withThemName: withThemName,
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  State<GuardedCloseSheet> createState() => _GuardedCloseSheetState();
}

class _GuardedCloseSheetState extends State<GuardedCloseSheet> {
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    GuardedCloseSheet._mounted++;
    GuardedCloseSheet._opening = false;
  }

  @override
  void dispose() {
    GuardedCloseSheet._mounted--;
    super.dispose();
  }

  String get _askName {
    final w = widget.withThemName?.trim() ?? '';
    return IncidentSheetBody._first(w.isNotEmpty ? w : widget.riderName);
  }

  Future<void> _inPerson() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = context.read<ConvoyService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final nav = Navigator.of(context);
    final outcome = await service.confirmInPersonAndClose(widget.alertId);
    if (!mounted) return;
    switch (outcome) {
      case CloseSosOutcome.closed:
      case CloseSosOutcome.vetoStarted:
      case CloseSosOutcome.stillOpen:
        final note = IncidentSheetBody.handledNote(outcome, widget.riderName);
        nav.maybePop();
        if (note != null) {
          messenger?.clearSnackBars();
          messenger?.showSnackBar(SnackBar(content: Text(note)));
        }
      case CloseSosOutcome.guardedNeedsPresence:
      case CloseSosOutcome.failed:
        setState(() {
          _busy = false;
          _error = CalmAlertCopy.guardedCloseInPersonFailed(_askName);
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final withThem = widget.withThemName?.trim() ?? '';
    final askLabel = withThem.isNotEmpty ? CalmAlertCopy.guardedCloseAskRider(withThem) : CalmAlertCopy.guardedCloseAskFallback;
    final riderName = IncidentSheetBody._first(widget.riderName);
    final err = _error;
    // v3.62 audit: labels may wrap (up to three lines; text x2.0 on a 360 dp phone cut "Ask <name>..."); 64 dp is only
    // the minimum height, the buttons grow with the text.
    ButtonStyle outlined() => OutlinedButton.styleFrom(
          foregroundColor: AppTheme.text,
          side: BorderSide(color: AppTheme.border2, width: 1.5),
          minimumSize: const Size.fromHeight(64),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              CalmAlertCopy.guardedCloseTitle(riderName),
              style: TextStyle(color: AppTheme.text, fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              "You're more than 100 m away from $riderName. Ask $riderName or someone with them before closing.",
              style: TextStyle(color: AppTheme.text2, fontSize: 14, height: 1.4),
            ),
            if (err != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  err,
                  key: const Key('calm_close_in_person_error'),
                  style: TextStyle(color: AppTheme.sos, fontSize: 14, fontWeight: FontWeight.w700, height: 1.4),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('calm_close_ask_rider'),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: AppTheme.onPrimary,
                minimumSize: const Size.fromHeight(64),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _busy
                  ? null
                  : () {
                      context.read<ConvoyService>().askOk(widget.alertId);
                      Navigator.of(context).maybePop();
                    },
              icon: const Icon(Icons.question_answer_rounded, size: 20),
              label: Text(
                askLabel,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('calm_close_in_person'),
              style: outlined(),
              onPressed: _busy ? null : _inPerson,
              child: Text(
                _busy ? CalmAlertCopy.guardedCloseInPersonBusy : CalmAlertCopy.guardedCloseInPerson,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('calm_close_keep_open'),
              style: outlined(),
              onPressed: () {
                context.read<ConvoyService>().dismissGuardedClose();
                Navigator.of(context).maybePop();
              },
              child: const Text(
                'Keep alert open',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final IncidentView incident;
  final String what;
  final String? where;
  final String? title;
  final String? updated;

  const _Header({required this.incident, required this.what, this.where, this.title, this.updated});

  @override
  Widget build(BuildContext context) {
    final w = where;
    final u = updated;
    final Color accent = incident.isMe && !incident.isAlert ? AppTheme.warnText : AppTheme.sos;
    final Color accentBg = incident.isMe && !incident.isAlert ? AppTheme.warnTint : AppTheme.sos.withValues(alpha: 0.12);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: accentBg, shape: BoxShape.circle),
            child: Icon(incidentIcon(incident.kind), color: accent, size: 26),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title ?? incident.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.title.copyWith(fontSize: 18)),
                ),
                const SizedBox(height: 2),
                Text(what, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: accent, fontWeight: FontWeight.w700)),
                if (w != null) Text(w, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                if (u != null) Text(u, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                if (incident.placeName.isNotEmpty)
                  Text('Near ${incident.placeName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A 56 dp full-width button (gloves, glance).
class _BigButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool outlined;

  const _BigButton({required this.icon, required this.label, required this.onPressed, this.outlined = false});

  @override
  Widget build(BuildContext context) {
    return DsButton(
      label: label,
      icon: icon,
      tone: outlined ? DsButtonTone.outline : DsButtonTone.brand,
      onPressed: onPressed,
    );
  }
}

/// "I'm going" / "I'm with them": one tap answers, the chosen one shows a
/// tick, "Undo" takes it back. While the phone has no signal the answer
/// waits in the outbox and says "Waiting for signal".
class _RespondButtons extends StatelessWidget {
  final ConvoyService service;
  final String alertId;

  const _RespondButtons({required this.service, required this.alertId});

  void _send(BuildContext context, SosResponseKind kind) {
    final ok = service.respondToSos(alertId, kind);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not send your answer. Try again.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = service.myResponseTo(alertId);
    OutboxItem? pending;
    for (final o in service.outbox) {
      if (o.type == 'SOS_RESPOND' && o.payload['alertId']?.toString() == alertId) pending = o;
    }
    final p = pending;
    final failed = p != null && p.state == OutboxState.failed;

    Widget choice(SosResponseKind kind, IconData icon, String label) {
      final selected = mine == kind;
      final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
      void tap() => _send(context, selected ? SosResponseKind.cancel : kind);
      return Semantics(
        selected: selected,
        child: selected
            ? FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: tap,
                icon: const Icon(Icons.check_rounded),
                label: text,
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: tap,
                icon: Icon(icon),
                label: text,
              ),
      );
    }

    final going = choice(SosResponseKind.going, Icons.directions_run_rounded, L10n.t('incident.going'));
    final withThem = choice(SosResponseKind.withThem, Icons.handshake_rounded, L10n.t('incident.with'));
    final m = mine;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text('Tell the group', style: AppText.overline)),
        const SizedBox(height: Space.s8),
        LayoutBuilder(builder: (context, c) {
          // Side by side only when both labels fit at the rider's text size.
          final wide = c.maxWidth >= 420;
          if (wide) {
            return Row(children: [Expanded(child: going), const SizedBox(width: Space.s8), Expanded(child: withThem)]);
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [going, const SizedBox(height: Space.s8), withThem],
          );
        }),
        if (m != null && m != SosResponseKind.cancel)
          Row(
            children: [
              Expanded(
                child: Text(
                  m == SosResponseKind.going ? 'You said you are on the way.' : 'You said you are with them.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => _send(context, SosResponseKind.cancel),
                child: const Text('Undo'),
              ),
            ],
          ),
        if (p != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.s4),
            child: QueuedLine(failed: failed, sending: service.isOnline),
          ),
      ],
    );
  }
}

/// "Waiting for signal" (or "Not sent") under something that is queued.
class QueuedLine extends StatelessWidget {
  final bool failed;

  /// What is waiting, e.g. "Your stop reason" ("Your stop reason, waiting for signal").
  final String? what;

  /// Connected: the item is on its way (waiting for the server's receipt), so it says "Sending".
  final bool sending;

  const QueuedLine({super.key, this.failed = false, this.what, this.sending = false});

  /// The words shown (pure, for tests).
  static String textFor({bool failed = false, String? what, bool sending = false}) {
    final base = failed ? 'Not sent' : (sending ? 'Sending' : 'Waiting for signal');
    final w = what;
    return w == null || w.isEmpty ? base : '$w, ${base.toLowerCase()}';
  }

  @override
  Widget build(BuildContext context) {
    final Color c = failed ? AppTheme.sos : AppTheme.warnText;
    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(failed ? Icons.error_outline_rounded : Icons.schedule_rounded, size: 16, color: c),
          const SizedBox(width: Space.s4),
          Flexible(
            child: Text(textFor(failed: failed, what: what, sending: sending), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption.copyWith(color: c)),
          ),
        ],
      ),
    );
  }
}

/// Who answered: "Arjun, on the way, 2 min ago".
class _Responders extends StatelessWidget {
  final List<SosResponder> responders;
  final int now;
  final bool forMe;

  const _Responders({required this.responders, required this.now, this.forMe = false});

  @override
  Widget build(BuildContext context) {
    final list = responders.where((r) => r.kind != SosResponseKind.cancel).toList()..sort((a, b) => b.at.compareTo(a.at));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(list.isEmpty ? 'Who is helping' : 'Who is helping (${list.length})', style: AppText.overline),
        ),
        const SizedBox(height: Space.s8),
        if (list.isEmpty)
          Text(forMe ? 'No one has answered yet. Your group can see where you are.' : 'No one has answered yet.', style: AppText.body.copyWith(color: AppTheme.text2))
        else
          for (final r in list)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s4),
              child: Row(
                children: [
                  Icon(r.kind == SosResponseKind.withThem ? Icons.handshake_outlined : Icons.directions_run_rounded, size: 20, color: AppTheme.accentText),
                  const SizedBox(width: Space.s8),
                  Expanded(
                    child: Text(
                      [
                        StatusText.safetyNameOr(r.name, 'A rider'), // v3.62 QA6: short safety name
                        responderWords(r.kind),
                        if (r.at > 0) formatAgo(Duration(milliseconds: (now - r.at).clamp(0, 1 << 40).toInt())),
                      ].join(', '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body,
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// Medical info of the rider in an open SOS or crash alert.
class MedicalCard extends StatelessWidget {
  final MedicalInfo info;
  const MedicalCard({super.key, required this.info});

  /// The lines shown, e.g. "Blood group O+", "Allergies: penicillin".
  static List<String> linesOf(MedicalInfo info) => [
        if (info.bloodGroup.trim().isNotEmpty) 'Blood group ${info.bloodGroup.trim()}',
        if (info.allergies.trim().isNotEmpty) 'Allergies: ${info.allergies.trim()}',
        if (info.notes.trim().isNotEmpty) 'Notes: ${info.notes.trim()}',
        if (info.contactPhone.trim().isNotEmpty)
          'Emergency contact: ${info.contactName.trim().isEmpty ? '' : '${info.contactName.trim()}, '}${info.contactPhone.trim()}',
      ];

  @override
  Widget build(BuildContext context) {
    final lines = linesOf(info);
    if (lines.isEmpty) return const SizedBox.shrink();
    return DsCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.medical_information_outlined, size: 22, color: AppTheme.sos),
              const SizedBox(width: Space.s8),
              Expanded(child: Semantics(header: true, child: Text('Medical info', style: AppText.overline))),
            ],
          ),
          const SizedBox(height: Space.s8),
          for (final l in lines) Text(l, maxLines: 4, overflow: TextOverflow.ellipsis, style: AppText.body),
          const SizedBox(height: Space.s4),
          Text('Shown only while this alert is open.', style: AppText.caption),
        ],
      ),
    );
  }
}

/// "Your distance: 4.8 km behind your location" and "Your ETA: about 9 min"
/// (from the in-app navigation when it leads there, else a rough guess).
class _DistanceEta extends StatelessWidget {
  final IncidentView incident;
  final double? myLat;
  final double? myLng;
  final String? relation;

  /// v3.62 QA5 (item 9): my id, to see whether the server already names me the nearest member with an ETA.
  final String myUserId;

  const _DistanceEta({required this.incident, this.myLat, this.myLng, this.relation, this.myUserId = ''});

  @override
  Widget build(BuildContext context) {
    final guidance = context.watch<EmergencyGuidance?>();
    final la = myLat, ln = myLng;
    final id = incident.alertId;
    Duration? eta;
    // v3.62 QA5 (item 9, B27: "Your ETA: about 11 min" and "You are the nearest member, ETA 14 min"): one ETA per rider.
    // When the server names me the nearest member with an ETA, that line (the same one the banner shows) is the only
    // ETA; this local guess is left out.
    final own = incident.ownNearest;
    final serverEtaForMe = myUserId.isNotEmpty && own != null && own.userId == myUserId && etaWords(own.etaS) != null;
    if (serverEtaForMe) {
      final r0 = relation;
      if (r0 == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.s8),
        child: InfoLine(icon: Icons.social_distance_rounded, text: 'Your distance: $r0'),
      );
    }
    if (guidance != null && id != null && guidance.isTarget(NavTargetKind.groupEmergency, id)) eta = guidance.eta;
    if (eta == null && la != null && ln != null && (la != 0 || ln != 0) && incident.hasPosition) {
      final m = GeoMath.haversine(la, ln, incident.lat, incident.lng);
      if (m.isFinite) {
        eta = Duration(seconds: (m * EmergencyNavConstants.straightDetourFactor / (EmergencyNavConstants.straightSpeedKmh / 3.6)).round());
      }
    }
    final r = relation;
    final e = eta;
    if (r == null && e == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r != null) InfoLine(icon: Icons.social_distance_rounded, text: 'Your distance: $r'),
          if (e != null) InfoLine(icon: Icons.schedule_rounded, text: 'Your ETA: about ${formatDuration(Duration(minutes: e.inSeconds <= 60 ? 1 : (e.inSeconds / 60).round()))}'),
        ],
      ),
    );
  }
}

/// One plain line with an icon (status never by colour alone).
class InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? color;
  const InfoLine({super.key, required this.icon, required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.accentText;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c),
          const SizedBox(width: Space.s8),
          Expanded(child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.body)),
        ],
      ),
    );
  }
}

/// The safety network lines of an open group emergency: the nearest member
/// ("Nearest member: Arjun, ETA 9 min"), nearby assistance from another
/// group (green: "Nearby assistance: Arjun, ETA 3 min, En route", never the
/// other group's name), "Asking nearby riders" / "No nearby riders found",
/// and "A nearby rider reported they are at the scene".
class NetworkStatusLines extends StatelessWidget {
  final IncidentView incident;
  final String myUserId;

  /// My own SOS: the lines speak to me ("A nearby rider is responding").
  final bool forMe;

  const NetworkStatusLines({super.key, required this.incident, this.myUserId = '', this.forMe = false});

  static String _clock(BuildContext context, int ms) {
    final t = TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(ms));
    return MaterialLocalizations.of(context).formatTimeOfDay(t, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
  }

  @override
  Widget build(BuildContext context) {
    final net = incident.network;
    final own = incident.ownNearest;
    final lines = <Widget>[];
    if (own != null && !forMe) {
      final eta = etaWords(own.etaS);
      final who = own.userId == myUserId ? 'You' : StatusText.safetyNameOr(own.name, 'A rider'); // v3.62 QA6
      lines.add(InfoLine(
        icon: Icons.groups_rounded,
        text: who == 'You' ? 'You are the nearest member${eta == null ? '' : ', $eta'}' : 'Nearest member: $who${eta == null ? '' : ', $eta'}',
      ));
    }
    if (net != null) {
      final r = net.activeResponder;
      if (r != null) {
        final name = StatusText.safetyNameOr(r.name, 'A nearby rider'); // v3.62 QA6
        if (r.status == ResponderStatus.arrived) {
          final at = r.arrivedAt > 0 ? '. Reached ${_clock(context, r.arrivedAt)}' : '';
          lines.add(PositiveLine(
            text: forMe ? 'A nearby rider has reached you' : 'Nearby rider has reached ${incident.firstName}',
            detail: 'Responder: $name$at',
          ));
        } else {
          final parts = <String>[
            forMe ? 'A nearby rider is responding' : 'Nearby assistance: $name',
            ?etaWords(r.etaS),
            responderStatusWords(r.status),
          ];
          lines.add(PositiveLine(text: parts.join(', '), detail: forMe ? null : '$name from a nearby riding group'));
        }
      } else {
        final words = networkStateWords(net.state);
        if (words != null) lines.add(InfoLine(icon: Icons.person_search_rounded, text: words));
      }
      for (final x in net.responders) {
        if (x.status == ResponderStatus.unableToReach && x.reason == 'NOT_FOUND') {
          final name = StatusText.safetyNameOr(x.name, 'A nearby rider'); // v3.62 QA6
          lines.add(InfoLine(icon: Icons.location_searching_rounded, text: '$name could not find ${forMe ? 'you' : incident.firstName}'));
        }
      }
      if (net.onScene) lines.add(InfoLine(icon: Icons.place_rounded, text: 'A nearby rider reported they are at the scene'));
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: Space.s4), child: l),
        ],
      ),
    );
  }
}

/// "Nearest hospital: Apollo, 4.2 km" with a Navigate button (3.16, item 18).
/// The gateway looks it up once per emergency; the line never blocks the alert.
class HospitalLine extends StatelessWidget {
  final NearbyPlace place;
  const HospitalLine({super.key, required this.place});

  /// The words shown (pure, for tests).
  static String text(NearbyPlace p) => L10n.t('incident.hospital.line', {'name': p.name, 'km': formatDistance(p.distanceM)});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.local_hospital_outlined, size: 22, color: AppTheme.sos),
          const SizedBox(width: Space.s8),
          Expanded(child: Text(text(place), maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.body)),
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () async {
              final ok = await navigateTo(place.lat, place.lng, label: place.name);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).clearSnackBars();
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No map app found on this phone.')));
              }
            },
            icon: const Icon(Icons.navigation_outlined, size: 18),
            label: Text(L10n.t('incident.navigate'), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// Share a live emergency link (3.16, item 17): "Share live link" creates
/// `https://<origin>/e/<token>` (30 minutes, one per alert) and opens the
/// phone's share sheet; while it is valid the line says until when, with
/// Copy, Share and "Stop sharing". Used in the rider's own SOS sheet and, for
/// another rider's open SOS, by the lead in the incident sheet.
class LiveLinkControls extends StatefulWidget {
  final String alertId;
  const LiveLinkControls({super.key, required this.alertId});

  /// Tests replace the system share sheet.
  static Future<void> Function(String text)? shareOverride;

  /// "Live link active until 3:42 PM" (pure, for tests).
  static String untilText(BuildContext context, int expiresAtMs) {
    final t = TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(expiresAtMs));
    final clock = MaterialLocalizations.of(context).formatTimeOfDay(t, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    return L10n.t('sos.share.until', {'time': clock});
  }

  @override
  State<LiveLinkControls> createState() => _LiveLinkControlsState();
}

class _LiveLinkControlsState extends State<LiveLinkControls> {
  bool _busy = false;

  Future<void> _share(String url) async {
    final text = L10n.t('sos.share.text', {'url': url});
    final override = LiveLinkControls.shareOverride;
    if (override != null) {
      await override(text);
      return;
    }
    await SharePlus.instance.share(ShareParams(text: text));
  }

  Future<void> _create(ConvoyService service) async {
    setState(() => _busy = true);
    final link = await service.createLiveLink(widget.alertId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (link == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(L10n.t('sos.share.failed'))));
      }
      return;
    }
    await _share(link.url);
  }

  Future<void> _revoke(ConvoyService service) async {
    setState(() => _busy = true);
    await service.revokeLiveLink(widget.alertId);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final service = context.watch<ConvoyService>();
    final link = service.liveLinkFor(widget.alertId);
    if (link == null) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: _busy ? null : () => _create(service),
        icon: const Icon(Icons.share_location_outlined),
        label: Text(L10n.t('sos.share'), maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.share_location_outlined, size: 22, color: AppTheme.accentText),
            const SizedBox(width: Space.s8),
            Expanded(
              child: Text(LiveLinkControls.untilText(context, link.expiresAt), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body),
            ),
          ],
        ),
        const SizedBox(height: Space.s4),
        Wrap(
          spacing: Space.s8,
          runSpacing: Space.s4,
          children: [
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link.url));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).clearSnackBars();
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(L10n.t('sos.share.copied'))));
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy link', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => _share(link.url),
              icon: const Icon(Icons.share_rounded, size: 18),
              label: Text(L10n.t('sos.share'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AppTheme.sos),
              onPressed: _busy ? null : () => _revoke(service),
              icon: const Icon(Icons.link_off_rounded, size: 18),
              label: Text(L10n.t('sos.share.revoke'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ],
    );
  }
}
