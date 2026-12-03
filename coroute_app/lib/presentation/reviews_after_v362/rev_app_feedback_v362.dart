// v3.62 wave 5 board Rev_AppFeedback: one feedback screen, four kinds. Opened by RateAndFeedback.openFeedback while
// `redesignV362` is on; the old SendFeedbackScreen (and its three kinds) is unchanged.
//
// A safety concern is plain and serious: no playful title, no points, and it points to "Emergency SOS, press and hold"
// for anyone hurt or in danger now (text only: this screen never starts an SOS). "You may reply by e-mail" starts on
// for that kind only. Nothing here earns Road points (the board's "+20 RP" has no reason in the ledger).
//
// Gateway gaps, not drawn: a screenshot attachment, "Send with ride log" (no upload with the first and last 300 m cut),
// a `safety` feedback topic that sorts first (a safety concern goes as topic `ride` with a "Safety concern:" line).
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/diag_log_service.dart';
import '../../data/services/engagement_service.dart';
import '../../data/services/meta_service.dart';
import '../../domain/places/reviews_after_v362.dart';
import '../engagement/rate_and_feedback.dart';
import '../settings/diagnostics_screen.dart';
import 'rev_kit_v362.dart';

class SendFeedbackV362Screen extends StatefulWidget {
  const SendFeedbackV362Screen({super.key, this.initial = FeedbackKindV362.problem, this.initialMessage});
  final FeedbackKindV362 initial;
  final String? initialMessage;

  /// The old screen's kinds, as the new screen opens them.
  static FeedbackKindV362 kindFor(FeedbackCategory c) => switch (c) {
        FeedbackCategory.problem => FeedbackKindV362.problem,
        FeedbackCategory.safetyIdea => FeedbackKindV362.safetyIdea,
        // "Suggest a place" (Explore) and other notes about places.
        FeedbackCategory.other => FeedbackKindV362.placeData,
      };

  @override
  State<SendFeedbackV362Screen> createState() => _SendFeedbackV362ScreenState();
}

class _SendFeedbackV362ScreenState extends State<SendFeedbackV362Screen> {
  late FeedbackKindV362 _kind = widget.initial;
  late final TextEditingController _text = TextEditingController(text: widget.initialMessage ?? '');
  final TextEditingController _place = TextEditingController();
  final Set<PlaceDataIssue> _issues = {};
  late bool _contact = widget.initial.replyByDefault;
  bool _contactTouched = false;
  bool _attachLog = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _place.dispose();
    super.dispose();
  }

  void _pick(FeedbackKindV362 k) => setState(() {
        _kind = k;
        if (!_contactTouched) _contact = k.replyByDefault;
        _error = null;
      });

  Future<void> _send() async {
    final msg = _text.text.trim();
    if (msg.length < EngagementService.feedbackMin) {
      setState(() => _error = 'Please write at least ${EngagementService.feedbackMin} characters.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final svc = EngagementService.instance;
      if (svc == null) throw const ApiException(0, 'Not available right now. Please try again.');
      final build = MetaService.currentVersion.isEmpty ? '' : '${MetaService.currentVersion}+${MetaService.currentBuild}';
      final body = _kind.messageFor(msg, place: _place.text, issues: _issues);
      await svc.sendFeedback(message: body.length > EngagementService.feedbackMax ? body.substring(0, EngagementService.feedbackMax) : body, topic: _kind.topic, contactOk: _contact, appVersion: build);
      String? logProblem;
      if (_attachLog) logProblem = await DiagLogService.instance.upload(DiagUploadReason.manual);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(logProblem == null ? 'Thanks. The CoRoute team reads every message.' : 'Message sent. The log was not: $logProblem'),
      ));
      Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not send. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final safety = _kind == FeedbackKindV362.safetyConcern;
    return Scaffold(
      key: const Key('rev_feedback_v362'),
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: dsScreenPadding,
              children: [
                DsScreenHeader(title: RateAndFeedback.feedbackTitle, subtitle: revT('v362.rev.feedback.title'), onBack: () => Navigator.maybePop(context)),
                const SizedBox(height: Space.s16),
                Wrap(spacing: Space.s8, runSpacing: Space.s8, children: [
                  for (final k in FeedbackKindV362.values)
                    ChoiceChip(
                      key: ValueKey('feedback_kind:${k.name}'),
                      label: Text(k.label),
                      selected: _kind == k,
                      showCheckmark: false,
                      selectedColor: k == FeedbackKindV362.safetyConcern ? AppTheme.warnTint : AppTheme.primarySoft,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: _sending ? null : (_) => _pick(k),
                    ),
                ]),
                const SizedBox(height: Space.s16),
                if (safety)
                  Container(
                    key: const Key('feedback_safety_card'),
                    padding: const EdgeInsets.all(Space.s12),
                    decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.warnBorder)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Semantics(header: true, child: Text('Safety concern', style: AppText.title.copyWith(fontSize: 17, color: AppTheme.warnText))),
                      const SizedBox(height: Space.s4),
                      Text(FeedbackKindV362.safetyHelpLine, key: const Key('feedback_safety_sos_line'), style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: AppTheme.text)),
                      const SizedBox(height: Space.s4),
                      Text(FeedbackKindV362.safetyBody, style: AppText.body.copyWith(color: AppTheme.text2)),
                    ]),
                  ),
                if (_kind == FeedbackKindV362.placeData) ...[
                  TextField(
                    key: const Key('feedback_place'),
                    controller: _place,
                    enabled: !_sending,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Which place?'),
                  ),
                  Wrap(spacing: Space.s8, runSpacing: Space.s4, children: [
                    for (final i in PlaceDataIssue.values)
                      FilterChip(
                        key: ValueKey('feedback_issue:${i.name}'),
                        label: Text(i.label),
                        selected: _issues.contains(i),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: _sending ? null : (on) => setState(() => on ? _issues.add(i) : _issues.remove(i)),
                      ),
                  ]),
                ],
                const SizedBox(height: Space.s12),
                TextField(
                  key: const ValueKey('feedback_text'),
                  controller: _text,
                  minLines: 4,
                  maxLines: 8,
                  maxLength: EngagementService.feedbackMax,
                  enabled: !_sending,
                  textCapitalization: TextCapitalization.sentences,
                  style: AppText.body,
                  decoration: InputDecoration(labelText: safety ? 'What happened?' : 'Your message', hintText: _kind.hint, counterStyle: AppText.caption),
                ),
                DsSwitchRow(
                  key: const ValueKey('feedback_attach_log'),
                  label: SendFeedbackScreen.attachTitle,
                  subtitle: SendFeedbackScreen.attachSubtitle,
                  value: _attachLog,
                  onChanged: _sending ? null : (v) => setState(() => _attachLog = v),
                ),
                DsSwitchRow(
                  key: const ValueKey('feedback_contact'),
                  label: 'You may reply by e-mail',
                  subtitle: _contact ? 'On: the team may write back' : 'Off: sent without your e-mail',
                  value: _contact,
                  divider: false,
                  onChanged: _sending
                      ? null
                      : (v) => setState(() {
                            _contact = v;
                            _contactTouched = true;
                          }),
                ),
                if (safety) Text(FeedbackKindV362.safetyNoPoints, style: AppText.caption.copyWith(color: AppTheme.text2)),
                if (_error != null)
                  Padding(padding: const EdgeInsets.only(top: Space.s8), child: Text(_error!, style: AppText.label.copyWith(color: AppTheme.danger))),
                const SizedBox(height: Space.s16),
                DsButton(key: const ValueKey('feedback_send'), label: _sending ? 'Sending…' : 'Send', icon: Icons.send_rounded, onPressed: _sending ? null : _send),
                const SizedBox(height: Space.s8),
                TextButton.icon(
                  key: const ValueKey('feedback_diagnostics'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen())),
                  icon: const Icon(Icons.bug_report_outlined, size: 18),
                  label: const Text(SendFeedbackScreen.diagnosticsLink),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
                TextButton.icon(
                  key: const ValueKey('feedback_rate'),
                  onPressed: () => RateAndFeedback.rate(context),
                  icon: const Icon(Icons.star_outline_rounded, size: 18),
                  label: Text(RateAndFeedback.rateTitle),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
