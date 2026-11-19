// v3.64 C22 safety drill: practise the crash alarm and SOS on this phone. NOTHING is sent: no SOS,
// no texts, no calls, no server. Clearly marked as a drill on every step.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/safety_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/sms_sender.dart';
import '../../data/services/voice_service.dart';
import '../../domain/safety/safety_drill.dart';

class SafetyDrillStore {
  SafetyDrillStore._();
  static const String key = 'coroute_safety_drill_last_v364';

  static Future<int?> lastAt() async {
    try {
      return (await SharedPreferences.getInstance()).getInt(key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> markDone(int atMs) async {
    try {
      await (await SharedPreferences.getInstance()).setInt(key, atMs);
    } catch (_) {}
  }
}

/// The entry row ("Practise a crash alarm", last drill, due reminder).
class SafetyDrillTile extends StatefulWidget {
  const SafetyDrillTile({super.key});
  @override
  State<SafetyDrillTile> createState() => _SafetyDrillTileState();
}

class _SafetyDrillTileState extends State<SafetyDrillTile> {
  int? _last;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await SafetyDrillStore.lastAt();
    if (mounted) setState(() => _last = v);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final due = SafetyDrill.due(_last, now);
    return ListTile(
      key: const Key('safety_drill_tile'),
      contentPadding: EdgeInsets.zero,
      minVerticalPadding: 12,
      leading: Icon(Icons.health_and_safety_outlined, color: due ? AppTheme.warnText : null),
      title: const Text('Safety drill'),
      subtitle: Text('${SafetyDrill.lastLine(_last, now)}${due ? '. Practise once a month.' : ''}'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SafetyDrillScreen()));
        _load();
      },
    );
  }
}

enum _Step { intro, countdown, cancelled, ranOut }

class SafetyDrillScreen extends StatefulWidget {
  const SafetyDrillScreen({super.key, this.smsSender});
  final SmsSender? smsSender;
  @override
  State<SafetyDrillScreen> createState() => _SafetyDrillScreenState();
}

class _SafetyDrillScreenState extends State<SafetyDrillScreen> {
  _Step _step = _Step.intro;
  int _left = SafetyDrill.countdown.inSeconds;
  Timer? _timer;
  bool _textsAllowed = false;

  @override
  void initState() {
    super.initState();
    (widget.smsSender ?? NativeSmsSender()).capability().then((c) {
      if (mounted) setState(() => _textsAllowed = c.hasTelephony && c.permission);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  DrillInputs _inputs(BuildContext context) {
    final auth = context.read<AuthService>();
    final safety = context.read<SafetyService?>();
    final settings = context.read<SettingsService?>();
    final convoys = context.read<ConvoyService?>();
    final contact = (auth.emergencyContact ?? '').trim().isNotEmpty;
    return DrillInputs(
      hasEmergencyContact: contact,
      contactCount: contact ? 1 : 0,
      sensorAvailable: !(safety?.isSensorUnavailable ?? false),
      crashDetectionOn: settings?.crashDetection ?? true,
      hasMedicalId: auth.bloodGroup.trim().isNotEmpty,
      textsAllowed: _textsAllowed,
      inGroupRide: convoys?.activeConvoy != null,
    );
  }

  void _start() {
    setState(() {
      _step = _Step.countdown;
      _left = SafetyDrill.countdown.inSeconds;
    });
    HapticFeedback.heavyImpact();
    context.read<VoiceService?>()?.speakHazard('Safety drill. Possible crash. Tap I am OK to cancel.', dedupeKey: 'DRILL_START');
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_left <= 1) {
        t.cancel();
        _finish(_Step.ranOut);
        return;
      }
      HapticFeedback.mediumImpact();
      setState(() => _left--);
    });
  }

  void _finish(_Step s) {
    _timer?.cancel();
    setState(() => _step = s);
    SafetyDrillStore.markDone(DateTime.now().millisecondsSinceEpoch);
    if (s == _Step.ranOut) {
      context.read<VoiceService?>()?.speakHazard('Drill ended. In a real crash your SOS would go out now.', dedupeKey: 'DRILL_END');
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _inputs(context);
    final issues = SafetyDrill.issues(i);
    return PopScope(
      canPop: _step != _Step.countdown,
      child: Scaffold(
        appBar: AppBar(title: const Text('Safety drill')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(12)),
                child: Text('This is a practice. Nothing is sent: no SOS, no texts, no calls.',
                    style: TextStyle(color: AppTheme.warnText, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 16),
              if (_step == _Step.intro) ...[
                const Text('Feel what happens after a crash: the alarm counts down and you cancel it if you are fine.'),
                const SizedBox(height: 12),
                if (issues.isNotEmpty) ...[
                  const Text('Fix these first', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  for (final d in issues)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.error_outline_rounded, size: 20, color: AppTheme.warnText),
                        const SizedBox(width: 8),
                        Expanded(child: Text(SafetyDrill.issueText(d))),
                      ]),
                    ),
                  const SizedBox(height: 12),
                ],
                FilledButton(
                  key: const Key('drill_start'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: _start,
                  child: const Text('Start the practice alarm'),
                ),
              ],
              if (_step == _Step.countdown) ...[
                Semantics(
                  liveRegion: true,
                  child: Text('DRILL: Possible crash. SOS in $_left s',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppTheme.sos)),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 96,
                  child: FilledButton(
                    key: const Key('drill_ok'),
                    style: FilledButton.styleFrom(backgroundColor: AppTheme.brand),
                    onPressed: () => _finish(_Step.cancelled),
                    child: const Text("I'm OK", style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Leave it to run out to see what a real alarm would do.', textAlign: TextAlign.center),
              ],
              if (_step == _Step.cancelled) ...[
                const Text('Well done. You cancelled the alarm in time.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                const Text('In a real crash, the same big button stops the alarm. Riding away also cancels it.'),
              ],
              if (_step == _Step.ranOut) ...[
                const Text('In a real crash, this would happen now:', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final w in SafetyDrill.whatWouldHappen(i))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.check_rounded, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text(w)),
                    ]),
                  ),
                const SizedBox(height: 8),
                const Text('Nothing was sent. This was a drill.'),
              ],
              if (_step == _Step.cancelled || _step == _Step.ranOut) ...[
                const SizedBox(height: 16),
                OutlinedButton(onPressed: () => setState(() => _step = _Step.intro), child: const Text('Practise again')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
